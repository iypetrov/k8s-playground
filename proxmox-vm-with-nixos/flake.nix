{
  description = "Plain NixOS base VM image (qcow2) for Proxmox, built via nixos-generators";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/ac62194c3917d5f474c1a844b6fd6da2db95077d"; # nixos-25.05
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
      packages.${system}.qcow = nixos-generators.nixosGenerate {
        inherit system;
        format = "qcow";
        modules = [
          (
            { pkgs, ... }:
            {
              networking.hostName = "nixos-vm";
              networking.useDHCP = true;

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
              # the VM down gracefully. The Proxmox VM resource must also set i
              # agent.enabled = true.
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
