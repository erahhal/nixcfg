{ config, ... }:
let
  userParams = config.hostParams.user;
in
{
  home-manager.users.${userParams.username} = {
    programs.niri.settings.window-rules = [
      { matches = [{ app-id = "org.chromium.Chromium$"; }]; open-on-workspace = "one"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "chromium-browser"; }]; open-on-workspace = "one"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "kitty$"; }]; open-on-workspace = "two"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "foot$"; }]; open-on-workspace = "two"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "Slack$"; }]; open-on-workspace = "three"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "slack$"; }]; open-on-workspace = "three"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "spotify$"; }]; open-on-workspace = "four"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "Spotify$"; }]; open-on-workspace = "four"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "brave-browser$"; }]; open-on-workspace = "four"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "firefox$"; }]; open-on-workspace = "five"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "signal$"; }]; open-on-workspace = "six"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "Signal$"; }]; open-on-workspace = "six"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "org.telegram.desktop$"; }]; open-on-workspace = "six"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "wechat$"; }]; open-on-workspace = "six"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "io.github.tobagin.karere$"; }]; open-on-workspace = "six"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "discord$"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "vesktop$"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "Element$"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "element$"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "element-desktop$"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "^electron$"; title = "^Element"; }]; open-on-workspace = "seven"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "zoom$"; }]; open-on-workspace = "eight"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "@joplin/app-desktop$"; }]; open-on-workspace = "nine"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "Joplin$"; }]; open-on-workspace = "nine"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "joplin$"; }]; open-on-workspace = "nine"; default-column-width = { proportion = 1.0; }; }
      { matches = [{ app-id = "joplin-app-desktop$"; }]; open-on-workspace = "nine"; default-column-width = { proportion = 1.0; }; }
      # Unreal Engine 3 Linux ports (Antichamber...) never ask for fullscreen: their "Fullscreen"
      # is a fixed-size window of the saved ResX x ResY, so niri tiled it below the bar, and the
      # game then saved the tiled size as its resolution. Made fullscreen, it takes the output
      # size.
      { matches = [{ app-id = "^UDKGame-Linux$"; }]; open-fullscreen = true; }
      # Cogs starts windowed and has no fullscreen setting, but follows the size niri gives it.
      { matches = [{ app-id = "^Cogs\\.x86_64$"; }]; open-fullscreen = true; }
      # SteamVR's little status window and its pop-up messages. Tiled, a pop-up was stretched over
      # the whole screen and took focus, hiding the game's fullscreen view on the desktop.
      { matches = [{ app-id = "^vrmonitor$"; }]; open-floating = true; }
      { matches = [{ app-id = "^vrmonitor$"; title = "^(vrmonitor|SteamVR Status)$"; }]; open-focused = false; }
      {
        matches = [
          { app-id = "steam"; }
          { app-id = "com.valvesoftware.Steam"; }
        ];
        excludes = [{ app-id = "^steam_proton$"; }];
        open-maximized = true;
        open-focused = true;
        open-on-workspace = "ten";
        default-column-width = { proportion = 1.0; };
      }
      # What Steam runs to set up a Windows game (redistributables, EA app...): a stream of mostly
      # 1x1 windows that come and go in a second. Tiled, each one scrolled the view away from Steam.
      # Floating and unfocused they stay behind Big Picture.
      {
        matches = [{ app-id = "^steam_proton$"; }];
        open-floating = true;
        open-focused = false;
        open-on-workspace = "ten";
      }
    ];
  };
}
