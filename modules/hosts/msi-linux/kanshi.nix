{ config, inputs, pkgs, lib, ... }:
let
  userParams = config.hostParams.user;
  hyprctl="${pkgs.hyprland}/bin/hyprctl";
  # No mode on tv outputs: a bare "3840x2160" jumps straight to 4K@120 on hotplug, and that
  # first HDMI FRL link can fail to train (black screen). niri.nix links up at 60, then steps up.
  tv = "LG Electronics LG TV SSCR2 0x01010101";
  yamaha = "Yamaha Corporation * *";
in
{
  home-manager.users.${userParams.username} = {
    # Override home-manager's Restart=always to prevent blocking graphical-session.target stop
    systemd.user.services.kanshi.Service.Restart = lib.mkForce "on-failure";

    # Not under niri: niri.nix already sets these outputs up, and applying a profile makes niri drop
    # its settings for every output the profile doesn't name. That lost the rules that keep the Valve
    # Index from becoming a desktop screen, so after sleep the workspaces moved to it.
    systemd.user.services.kanshi.Unit.ConditionEnvironment = lib.mkForce [ "WAYLAND_DISPLAY" "!XDG_CURRENT_DESKTOP=niri" ];

    services.kanshi = {
      enable = true;
      systemdTarget = "graphical-session.target";
      settings = [
        {
          profile = {
            name = "tv";
            outputs = [
              {
                criteria = tv;
                status = "enable";
                position = "0,0";
                scale = 2.666667;
              }
            ];
            exec = [
              "${hyprctl} dispatch dpms on | true"
            ];
          };
        }
        {
          profile = {
            name = "yamaha";
            outputs = [
              {
                criteria = yamaha;
                status = "enable";
                mode = "3840x2160";
                position = "0,0";
                scale = 2.666667;
              }
            ];
            exec = [
              "${hyprctl} dispatch dpms on | true"
            ];
          };
        }
        # No profiles for VR headsets (Index, Quarto): niri offers non-desktop connectors for DRM
        # leasing, and a kanshi "disable" becomes `off` in niri's runtime output config, which
        # withdraws the lease (SteamVR then fails with error 496). With a headset plugged in, no
        # profile matches and kanshi does nothing. The TV's scale also comes from niri's own config.
      ];
    };
  };
}
