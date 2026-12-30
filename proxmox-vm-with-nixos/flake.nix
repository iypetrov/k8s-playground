{
  description = "Plain NixOS base VM image (qcow2) for Proxmox, built via nixos-generators";

  inputs = {
    # Pinned to exact commits (nixos-25.05 branch snapshot) so the image's
    # package set is frozen without a flake.lock. Bump by editing these SHAs.
    nixpkgs.url = "github:NixOS/nixpkgs/ac62194c3917d5f474c1a844b6fd6da2db95077d";
    nixos-generators = {
      url = "github:nix-community/nixos-generators/8946737ff703382fda7623b9fab071d037e897d5";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { nixpkgs, nixos-generators, ... }:
    let
      system = "x86_64-linux";
    in
    {
      # Build with: nix build .#qcow  ->  ./result/nixos.qcow2
      #
      # The `qcow` format produces a plain qcow2 disk (SeaBIOS/legacy), which is
      # what the bpg/proxmox provider imports via `disk.import_from`. Do NOT use
      # the `proxmox` format: it emits a .vma.zst backup for `qmrestore`, which is
      # a whole-VM restore outside Terraform and cannot be used with import_from.
      packages.${system}.qcow = nixos-generators.nixosGenerate {
        inherit system;
        format = "qcow";
        modules = [
          (
            { pkgs, ... }:
            {
              # Plain NixOS base VM for Proxmox. Everything is baked in declaratively:
              # there is no cloud-init, because cloud-init config gets clobbered by
              # `nixos-rebuild` and networking/users are exactly what NixOS owns. The
              # Terraform side therefore attaches no cloud-init drive.

              networking.hostName = "nixos-vm";
              networking.useDHCP = true;

              # SSH with password login (throwaway test box: user/pass = nixos/nixos).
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
                # `mkpasswd -m sha-512 nixos` — plaintext password is "nixos".
                hashedPassword = "$6$bsIJkqtH1pFPxyfs$iPVKjGXw8ZUoWmhU.eA9CeJBQXS5ofBoJNFwUbQKdbzquAbeLQiptnIXx3rw.0ScK5Tc3lT97PoPWKBPx6iPE0";
              };
              security.sudo.wheelNeedsPassword = false;

              environment.systemPackages = with pkgs; [
                go
                git
                vim
                tmux
                jq
                curl
                wget
              ];

              # QEMU guest agent so Proxmox shows the DHCP-assigned IP and can shut
              # the VM down gracefully. The VM resource must also set agent.enabled = true.
              services.qemuGuest.enable = true;

              # The qcow image is small; grow the root partition/filesystem to fill
              # the (larger) Proxmox disk on first boot. NixOS does not auto-grow.
              boot.growPartition = true;

              nix.settings.experimental-features = [
                "nix-command"
                "flakes"
              ];

              system.stateVersion = "25.05";
            }
          )
        ];
      };
    };
}
