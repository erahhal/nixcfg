# Acer Veriton GN100, one of two. See flake-modules/hosts/veriton.nix.
{ pkgs, hostName, ... }:
let
  # Same key as modules/base-user.
  sshKeys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDNvmGn1/uFnfgnv5qsec0GC04LeVB1Qy/G7WivvvUZVBBDzp8goe1DsE8M8iqnBSin56gQZDWsd50co2MbFAWuqH2HxY7OGay7P/V2q+SziTYFva85WGl84qWvYMmdB+alAFBT3L4eH5cegC5NhNp+OGsQuq32RdojgXXQt6vyZnaOypuz90k3rqV6Rt+iBTLz6VziasCLcYydwOvi9f1q6YQwGPLKaupDrV6gxvoX9bXLdopqwnXPSE/Eqczxgwc3PefvAJPSd6TOqIXvbtpv/B3Evt5SPe2gq+qASc5K0tzgra8KAe813kkpq4FuKJzHbT+EmO70wiJjru7zMEhd erahhal@nfml-erahhalQFL"
  ];
in
{
  imports = [
    ./disk-config.nix
    ./networking.nix
    ./genai.nix
    ./terminal.nix
  ];

  system.stateVersion = "26.11";
  networking.hostName = hostName;
  time.timeZone = "America/Los_Angeles";

  hardware.dgx-spark = {
    enable = true;
    # Uncapped (3003 MHz), some GB10 machines cut their own power during long
    # prompt reads. Owners report this stops it for little speed.
    gpuClockCap = 2200;
  };
  # llama.cpp needs /run/opengl-driver, which no display server turns on here.
  hardware.graphics.enable = true;

  boot.loader = {
    systemd-boot = {
      enable = true;
      configurationLimit = 5;
    };
    efi.canTouchEfiVariables = true;
  };
  boot.initrd.availableKernelModules = [ "nvme" "usb_storage" "usbhid" "uas" ];

  # The weights fill most of memory, so swap is a cushion and not capacity.
  boot.kernel.sysctl."vm.swappiness" = 1;

  users.users.erahhal = {
    isNormalUser = true;
    uid = 1000;
    shell = pkgs.zsh;
    extraGroups = [ "wheel" "video" "render" "podman" "genai" ];
    openssh.authorizedKeys.keys = sshKeys;
  };
  # Deploys log in as root, by key (nix run .#switch-node).
  users.users.root.openssh.authorizedKeys.keys = sshKeys;

  programs.zsh.enable = true;
  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
  };

  nix = {
    settings = {
      experimental-features = [ "nix-command" "flakes" ];
      trusted-users = [ "@wheel" ];
      # 20 cores, 128GB. Several CUDA engines at once can exhaust the memory.
      max-jobs = 3;
      cores = 8;
      extra-substituters = [
        "https://graham33.cachix.org"
        "https://nix-community.cachix.org"
      ];
      extra-trusted-public-keys = [
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
    };
    gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 14d";
    };
  };

  environment.systemPackages = with pkgs; [
    btop
    git
    jq
    nvme-cli
    pciutils
    ripgrep
    tmux
    vim
  ];
}
