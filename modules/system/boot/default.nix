# Boot and kernel base configuration
{ config, lib, ... }:
{
  time.timeZone = config.hostParams.system.timeZone;

  # bootvine (nixpkgs services.bootvine): a live tree of pending systemd units
  # on tty12 instead of scrolling boot/shutdown lines. Starts in the (systemd)
  # initrd, so it also covers LUKS/ZFS passphrase prompts and hibernate resume,
  # and hands the console back once the display manager takes its VT or the
  # default target is reached. A failure here never blocks boot (it is only
  # wanted by sysinit.target). Set to false in a host's configuration to opt out.
  services.bootvine.enable = lib.mkDefault true;

  boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 1048576;
    "fs.inotify.max_user_instances" = 1024;
  };

  i18n.defaultLocale = "en_US.UTF-8";
}
