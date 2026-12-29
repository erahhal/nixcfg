# A tray for X11 and Wine apps.
#
# DMS only shows StatusNotifierItem icons. With nothing owning the older X11 tray, Wine opens a
# window of its own to hold the icon. Under Proton that window has the game's app-id, so niri made it
# fullscreen like a game: launching Mass Effect ended on a blank white screen with the EA app's icon
# in the corner, and the game was one column over. xembsni owns the tray and passes the icons to DMS.
{ config, pkgs, ... }:
let
  userParams = config.hostParams.user;
  xembsni = pkgs.callPackage ../../../pkgs/xembsni { };
in
{
  home-manager.users.${userParams.username} = {
    systemd.user.services.xembsni = {
      Unit = {
        Description = "Tray for X11 and Wine apps";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" ];
        # It stops whenever Xwayland does, so never give up restarting it.
        StartLimitIntervalSec = 0;
      };
      Install.WantedBy = [ "graphical-session.target" ];
      Service = {
        ExecStart = "${xembsni}/bin/xembsni";
        Restart = "always";
        RestartSec = 2;
      };
    };
  };
}
