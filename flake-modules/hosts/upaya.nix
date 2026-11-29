{ self, inputs, ... }:
let
  shared = import ../../lib/shared.nix { inherit inputs; };
in
{
  flake.nixosConfigurations.upaya = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = shared.specialArgs;
    modules = shared.baseModules "upaya"
    ++ [ shared.homeManagerConfig ]
    ++ shared.nixvimModule {
      enable = true;
      enable-ai = true;
      enable-startify-cowsay = true;
    }
    ++ (with self.nixosModules; [
      desktop
      pipewire
      fonts
      chromium-based-apps
      tailscale
      mullvad
      kdeconnect
      wireless
      wifi-qos
      captive-portal
      exclusive-lan
      gfx-nvidia gfx-intel laptop udev-rules
      appimage
      android
      totp
      dell-dcc
      waydroid
      nfs-mounts
      virtual-machines macchanger printers-scanners
      flatpak
      flox
      switchyard
      spacenavd
      connection-sharing
      kiosk
    ])
    ++ [
      inputs.secrets.nixosModules.upaya
      inputs.nixcfg-niri.nixosModules.default
      inputs.nix-flatpak.nixosModules.nix-flatpak
      inputs.nixos-hardware.nixosModules.dell-xps-15-9560
    ];
  };
}
