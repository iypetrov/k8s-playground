{
  description = "NixOS kubeadm-ready Kubernetes node image (qcow2) for Proxmox, built via nixos-generators";

  inputs = {
    # nixos-25.11 ships Kubernetes 1.34.3 (closest stable release to the
    # 1.35.6 pinned by the ip812/infra Ansible playbook). cri-tools 1.34.0
    # and containerd 2.2.1 come from the same channel.
    nixpkgs.url = "github:NixOS/nixpkgs/b6018f87da91d19d0ab4cf979885689b469cdd41"; # nixos-25.11
    nixos-generators = {
      url = "github:nix-community/nixos-generators/8946737ff703382fda7623b9fab071d037e897d5";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, nixos-generators, ... }:
    let
      system = "x86_64-linux";
      # Kubernetes Node name = the node hostname. Change this per build (each
      # node in a cluster needs a distinct name), e.g. "cp-0", "worker-1".
      hostName = "nixos-k8s";
    in
    {
      packages.${system}.qcow = nixos-generators.nixosGenerate {
        inherit system;
        format = "qcow";
        modules = [
          (
            { config, pkgs, lib, ... }:
            {
              networking.useDHCP = true;
              networking.hostName = hostName;

              # ---- access / ssh -------------------------------------------------
              services.openssh = {
                enable = true;
                settings = {
                  PasswordAuthentication = true;
                  PermitRootLogin = "prohibit-password";
                };
              };

              users.users.nixos = {
                isNormalUser = true;
                extraGroups = [ "wheel" ];
                # mkpasswd -m sha-512 nixos
                hashedPassword = "$6$bsIJkqtH1pFPxyfs$iPVKjGXw8ZUoWmhU.eA9CeJBQXS5ofBoJNFwUbQKdbzquAbeLQiptnIXx3rw.0ScK5Tc3lT97PoPWKBPx6iPE0";
              };
              security.sudo.wheelNeedsPassword = false;

              # ---- Kubernetes node prerequisites (kubeadm) ----------------------
              # Maps the ip812/infra Ansible node-prep tasks to declarative NixOS:
              #   common.yml, node-sysctl.yml, cri-containerd.yml, crictl.yml,
              #   kubeadm-install.yml, helm.yml, etcd-tools.yml, aws-cli.yml.
              # Cluster bootstrap (kubeadm init/join, Cilium, local-path CSI,
              # FluxCD) is NOT baked in: run it after first boot.

              # kubeadm refuses to run with swap on (cri-containerd.yml swapoff).
              swapDevices = lib.mkForce [ ];
              zramSwap.enable = false;

              # node-sysctl.yml: kernel modules for overlayfs + bridged traffic.
              boot.kernelModules = [
                "overlay"
                "br_netfilter"
              ];

              # node-sysctl.yml: sysctl for k8s networking.
              boot.kernel.sysctl = {
                "net.bridge.bridge-nf-call-iptables" = 1;
                "net.bridge.bridge-nf-call-ip6tables" = 1;
                "net.ipv4.ip_forward" = 1;
              };

              # cri-containerd.yml: containerd as the CRI runtime with the systemd
              # cgroup driver (== SystemdCgroup = true in the generated
              # config.toml). Kept as inline Nix settings rather than an external
              # containerd-config.toml so the whole node is one file.
              virtualisation.containerd = {
                enable = true;
                settings = {
                  plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options.SystemdCgroup = true;
                };
              };

              # kubeadm-install.yml + the kubeadm kubelet contract (from the talk).
              # The unit starts at boot and crash-loops until `kubeadm init`/`join`
              # writes /var/lib/kubelet/config.yaml and /var/lib/kubelet/kubeadm-flags.env
              # — identical behaviour to the upstream deb/rpm kubelet unit.
              systemd.services.kubelet = {
                enable = true;
                description = "kubelet: The Kubernetes Node Agent";
                documentation = [ "https://kubernetes.io/docs/" ];
                wantedBy = [ "network-online.target" ];
                wants = [ "network-online.target" ];
                after = [ "network-online.target" ];
                path = with pkgs; [
                  kubernetes
                  containerd
                  util-linux
                  iproute2
                  ethtool
                  socat
                  iptables
                  ebtables
                  conntrack-tools
                ];
                serviceConfig = {
                  ExecStart = "${pkgs.kubernetes}/bin/kubelet $KUBELET_KUBECONFIG_ARGS $KUBELET_CONFIG_ARGS $KUBELET_KUBEADM_ARGS $KUBELET_EXTRA_ARGS";
                  Environment = [
                    "KUBELET_KUBECONFIG_ARGS=--bootstrap-kubeconfig=/etc/kubernetes/bootstrap-kubelet.conf --kubeconfig=/etc/kubernetes/kubelet.conf"
                    "KUBELET_CONFIG_ARGS=--config=/var/lib/kubelet/config.yaml"
                  ];
                  # kubeadm drops these in at init/join time; the leading `-`
                  # means "don't fail if the file is absent" (first boot).
                  EnvironmentFile = [
                    "-/var/lib/kubelet/kubeadm-flags.env"
                    "-/etc/default/kubelet"
                  ];
                  Restart = "always";
                  RestartSec = "10";
                };
                # don't rate-limit restarts while kubelet crash-loops pre-kubeadm
                unitConfig.StartLimitIntervalSec = 0;
              };

              # crictl.yml: point the CRI debug client at the containerd socket.
              environment.etc."crictl.yaml".text = ''
                runtime-endpoint: unix:///run/containerd/containerd.sock
                image-endpoint: unix:///run/containerd/containerd.sock
                timeout: 10
              '';

              environment.variables.EDITOR = "vim";

              environment.systemPackages = with pkgs; [
                # common.yml
                curl
                wget
                unzip
                gnumake
                git
                vim
                tmux
                jq
                yq-go
                gnupg
                strace

                # kubeadm-install.yml: kubeadm + kubelet + kubectl
                kubernetes

                # cri-containerd.yml / crictl.yml
                containerd
                cri-tools

                # kubelet runtime helpers (talk)
                ebtables
                ethtool
                socat
                iptables
                conntrack-tools

                # helm.yml
                kubernetes-helm

                # etcd-tools.yml: etcdctl + etcdutl
                etcd

                # aws-cli.yml
                awscli2

                # carried over from the base image
                go
              ];

              # QEMU guest agent so Proxmox shows the DHCP-assigned IP and can
              # shut the VM down gracefully. The Proxmox VM resource must also set
              # agent.enabled = true.
              services.qemuGuest.enable = true;

              # The qcow image is small; grow the root partition/filesystem to
              # fill the (larger) Proxmox disk on first boot.
              boot.growPartition = true;

              nix.settings.experimental-features = [
                "nix-command"
                "flakes"
              ];

              system.stateVersion = "25.11";
            }
          )
        ];
      };
    };
}
