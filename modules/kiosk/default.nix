## Kiosk mode (hostParams.kiosk): the machine boots straight into the
## HomeFree Home Display instead of the desktop login. The kiosk itself is
## HomeFree's module (modules/display-kiosk.nix in the homefree repo: cage +
## Chromium on tty1 as an unprivileged user, no login, never sleeps), which
## flake.nixosModules.kiosk imports next to this file. With
## hostParams.kiosk.enable = false nothing here applies and the host's
## desktop is exactly as its own config says.
##
## Pair a new kiosk once: it shows a code; approve it on the HomeFree box in
## Admin > Displays.
{ config, lib, options, ... }:
let
  cfg = config.hostParams.kiosk;
  ## Only switch off what this host has: not every host imports every module.
  off = path: lib.optionalAttrs (lib.hasAttrByPath path options)
    (lib.setAttrByPath path (lib.mkForce false));
in
{
  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      homefree-display-kiosk = {
        enable = true;
        inherit (cfg) url;
        ## cage has no output scaling, so a HiDPI panel is scaled in Chromium.
        extraFlags = lib.optional (cfg.scale != 1)
          "--force-device-scale-factor=${toString cfg.scale}";
      };
    }
    ## DMS puts its login screen (greetd) on tty1, where cage runs the
    ## display. The rest of the desktop (niri, the theme) stays installed and
    ## idle: nobody logs in to start it, and switching it off cascades into
    ## home-manager options the user's config sets either way.
    (off [ "nixcfg" "desktop" "dms" "enable" ])
    ## display.<domain> is a LAN-only site: through Mullvad's DNS it
    ## resolves to the box's public address, which does not serve it.
    (off [ "nixcfg" "networking" "mullvad" "enable" ])
  ]);
}
