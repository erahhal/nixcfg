{ self, inputs, ... }:
let
  shared = import ../../lib/shared.nix { inherit inputs; };
in
{
  flake.nixosConfigurations.msi-linux = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    specialArgs = shared.specialArgs;
    modules = shared.baseModules "msi-linux"
    ++ [ shared.homeManagerConfig ]
    ++ shared.nixvimModule {}
    ++ (with self.nixosModules; [
      desktop hyprland
      pipewire
      fonts
      chromium-based-apps
      mullvad
      kdeconnect
      gfx-nvidia gfx-intel laptop udev-rules
      openrgb
      keyboard-debounce
      nfs-mounts
      android
      flatpak
      flox
      switchyard
      spacenavd
      connection-sharing
    ])
    ++ [
      inputs.nixcfg-niri.nixosModules.default
      inputs.disko.nixosModules.disko
      inputs.lanzaboote.nixosModules.lanzaboote
      # CachyOS-signed EAC kernel + signed systemd-boot (see cachyos-eac in configuration.nix).
      # overlays.pinned takes the kernel and matching NVIDIA userspace from the flake's own
      # nixpkgs; overlays.default would look for that NVIDIA version in ours and fail to evaluate.
      inputs.nix-cachyos-kernel.nixosModules.cachyos-eac
      inputs.nix-cachyos-kernel.nixosModules.epic-eac
      { nixpkgs.overlays = [ inputs.nix-cachyos-kernel.overlays.pinned ]; }
      inputs.secrets.nixosModules.msi-linux
      inputs.nix-flatpak.nixosModules.nix-flatpak
      # inputs.steam-loader.nixosModules.default
      # {
      #   programs.steam-loader.enable = true;
      # }
    ];
  };
}
