{ self, inputs, ... }:
let
  shared = import ../../lib/shared.nix { inherit inputs; };
in
{
  flake.nixosConfigurations.antikythera = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = shared.specialArgs;
    modules = shared.baseModules "antikythera"
    ++ [ shared.homeManagerConfig ]
    ++ shared.nixvimModule {
      enable = true;
      enable-ai = true;
      enable-startify-cowsay = true;
      disable-notifications = true;
    }
    ++ (with self.nixosModules; [
      desktop
      hyprland
      pipewire
      fonts
      chromium-based-apps
      tailscale
      netbird
      mullvad
      astrill
      kdeconnect
      wireless
      wifi-qos
      homefree
      captive-portal
      exclusive-lan
      gfx-amd
      laptop
      udev-rules
      ryzenadj
      dmemcg
      thinkpad-dock-udev
      power-clamp-notify
      appimage
      android
      totp
      waydroid
      mediaserver-sender
      nfs-mounts
      virtual-machines macchanger printers-scanners
      flatpak
      flox
      switchyard
      whisper-dictation
      nerd-dictation
      xteink-unlocker
      spacenavd
      connection-sharing
      peertube-import
    ])
    ++ [
      inputs.nixcfg-niri.nixosModules.default
      inputs.disko.nixosModules.disko
      inputs.lanzaboote.nixosModules.lanzaboote
      inputs.secrets.nixosModules.antikythera
      inputs.nixos-hardware.nixosModules.lenovo-thinkpad-p14s-amd-gen5
      inputs.nix-flatpak.nixosModules.nix-flatpak
      inputs.projection-mapping.nixosModules.default
      inputs.leap-motion.nixosModules.default
    ];
  };
}
