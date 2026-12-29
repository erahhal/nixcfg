{ config, lib, pkgs, ... }:
let
  # Keychron keyboards and receivers have an unused joystick interface. Games take it for a
  # controller (One Finger Death Punch), so nobody gets to open it. Keyboard and mouse are separate
  # nodes. Numbered to run after the uaccess tag is set (60-openrgb) and before it is used
  # (73-seat-late), which extraRules (99) would be too late for.
  keychron-no-joystick = pkgs.writeTextDir "lib/udev/rules.d/72-keychron-no-joystick.rules" ''
    SUBSYSTEM=="input", KERNEL=="event*|js*", ATTRS{idVendor}=="3434", ENV{ID_INPUT_JOYSTICK}=="1", ENV{ID_INPUT_JOYSTICK}="", TAG-="uaccess", GROUP="root", MODE="0000"
  '';
  cfg = config.nixcfg.hardware.udev-rules;
in {
  options.nixcfg.hardware.udev-rules = {
    enable = lib.mkEnableOption "custom udev rules (Teensy, SSK SSD, Keychron)";
  };
  config = lib.mkIf cfg.enable {
    services.udev = {
      packages = [ keychron-no-joystick ];
      extraRules = ''
        # teensy
        ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789]?", ENV{ID_MM_DEVICE_IGNORE}="1"
        ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789]?", ENV{MTP_NO_PROBE}="1"
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789]?", MODE:="0666"
        KERNEL=="ttyACM*", ATTRS{idVendor}=="16c0", ATTRS{idProduct}=="04[789]?", MODE:="0666"
        # SSK SSD usb drive
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="152d", ATTRS{idProduct}=="0583", TAG+="uaccess"
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="152d", ATTRS{idProduct}=="0583", MODE:="0666"
      '';
    };
  };
}
