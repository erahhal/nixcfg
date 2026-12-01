{ lib, osConfig, userParams, ... }:
{
  programs.foot = {
    enable = true;
    settings = {
      main = {
        shell = userParams.shell;
        term = "xterm-256color";
        dpi-aware = "no";
        # Font handled by Stylix
        # line-height = hostParams.ttyLineHeight;
        # font-bold = "";
        # font-italic = "";
        # font-bold-italic = "";
        # font-size-adjustment = 0.5;
        # letter-spacing = 0;
        # horizontal-letter-offset = 0;
        # vertical-letter-offset = 0;

        ## Attept to get rid of flickering next to waybar in hyprland
        ## BUT DOES NOT WORK
        resize-by-cells = "no";
      };

      mouse = {
        hide-when-typing = "yes";
      };

      colors-dark = {
        alpha = 1.0;
      };

      # Agent notifications. Claude Code's notification hook sends OSC 99
      # (claude-notify, modules/programs/ai-coding), passed out of tmux by
      # allow-passthrough. foot drops a notification while its window has
      # focus by default, but the agent that finished is usually in another
      # tmux window of the focused foot, so show them regardless.
      desktop-notifications = {
        inhibit-when-focused = "no";
      };

      # A BEL from any pane (tmux forwards them, bell-action any) flags the
      # window to the compositor when it's unfocused, for tools that
      # notify by bell (e.g. Codex with notification_method = "bel").
      bell = {
        urgent = "yes";
      };
    };
  };
}
