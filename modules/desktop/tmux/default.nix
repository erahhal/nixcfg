{ pkgs, lib, config, userParams, ... }:
let
  colors = config.lib.stylixScheme or config.lib.stylix.colors or {};
  hasColors = colors != {};

  # Powerline rounded glyphs for tmux pill-shaped tabs
  plRoundLeft = builtins.fromJSON ''"\\uE0B6"'';   #
  plRoundRight = builtins.fromJSON ''"\\uE0B4"'';   #
  windowIcon = builtins.fromJSON ''"\\uF2D0"'';     # Nerd Font window icon

  # gpakosz tmux theme colors driven by Stylix base16 palette
  theme-colors = lib.optionalString hasColors ''
    tmux_conf_theme_colour_1="#${colors.base00}"
    tmux_conf_theme_colour_2="#${colors.base02}"
    tmux_conf_theme_colour_3="#${colors.base03}"
    tmux_conf_theme_colour_4="#${colors.base0D}"
    tmux_conf_theme_colour_5="#${colors.base0A}"
    tmux_conf_theme_colour_6="#${colors.base01}"
    tmux_conf_theme_colour_7="#${colors.base05}"
    tmux_conf_theme_colour_8="#${colors.base00}"
    tmux_conf_theme_colour_9="#${colors.base0A}"
    tmux_conf_theme_colour_10="#${colors.base0E}"
    tmux_conf_theme_colour_11="#${colors.base0B}"
    tmux_conf_theme_colour_12="#${colors.base03}"
    tmux_conf_theme_colour_13="#${colors.base05}"
    tmux_conf_theme_colour_14="#${colors.base00}"
    tmux_conf_theme_colour_15="#${colors.base00}"
    tmux_conf_theme_colour_16="#${colors.base08}"
    tmux_conf_theme_colour_17="#${colors.base06}"
  '';
  # gpakosz theme variables — gpakosz _apply_theme() reads these shell variables and
  # generates tmux settings. Direct `set -g` commands get OVERRIDDEN by gpakosz.
  # The window pill shape works because: left_separator_main is empty (default),
  # and window_status_current_format contains the full format with  and  chars.
  theme-status = lib.optionalString hasColors ''
    # Message
    tmux_conf_theme_message_fg="#${colors.base0A}"
    tmux_conf_theme_message_bg="#${colors.base00}"
    tmux_conf_theme_message_attr="bold"
    tmux_conf_theme_message_command_fg="#${colors.base0A}"
    tmux_conf_theme_message_command_bg="#${colors.base00}"
    tmux_conf_theme_message_command_attr="bold"

    # Pane borders — use gpakosz defaults (colour_2 for inactive, colour_4/cyan for active)
    # No override needed; colour_2=base01, colour_4=base0D (teal)

    # Status bar
    tmux_conf_theme_status_fg="#${colors.base05}"
    tmux_conf_theme_status_bg="#${colors.base00}"

    # Status left: icon, session name, session-attached pill
    tmux_conf_theme_status_left="#[fg=#${colors.base00},bg=#${colors.base00}] #[fg=#${colors.base0D},bg=#${colors.base00}] ${windowIcon} #[fg=#${colors.base03},bg=#${colors.base00}] #S #[fg=#${colors.base0B},bg=#${colors.base00}]${plRoundLeft}#[fg=#${colors.base00},bg=#${colors.base0B},bold]#{session_attached}#[fg=#${colors.base0B},bg=#${colors.base00}]${plRoundRight} "
    tmux_conf_theme_status_left_length="100"

    # Status right: battery, time, date, username pill, hostname pill
    tmux_conf_theme_status_right_fg="#${colors.base05}"
    tmux_conf_theme_status_right_bg="#${colors.base00}"
    tmux_conf_theme_status_right=" #{prefix}#{mouse}#{pairing}#{synchronized}#{?battery_status,#{battery_status},}#{?battery_bar, #{battery_bar},}#{?battery_percentage, #{battery_percentage},} , %R , %d %b | #[fg=#${colors.base00},bg=#${colors.base0B},bold] #{username} #[bg=#${colors.base08}]#{root}#[fg=#${colors.base00},bg=#${colors.base0D},bold] #{hostname} "

    # Window status — current window as rounded pill using  (U+E0B6) and  (U+E0B4)
    tmux_conf_theme_window_status_fg="#${colors.base04}"
    tmux_conf_theme_window_status_bg="#${colors.base00}"
    tmux_conf_theme_window_status_current_fg="#${colors.base00}"
    tmux_conf_theme_window_status_current_bg="#${colors.base0D}"
    tmux_conf_theme_window_status_current_attr="bold"
    tmux_conf_theme_window_status_current_format="#[fg=#${colors.base0D},bg=#${colors.base00}]${plRoundLeft}#[fg=#${colors.base00},bg=#${colors.base0D},bold]#I:#W#[fg=#${colors.base0D},bg=#${colors.base01}]${plRoundRight}"
  '';
  # <prefix> a " / <prefix> a %: fork the Claude Code session in this pane
  # into a new split (see claude-fork.sh).
  claudeForkInputs = with pkgs; [ coreutils gawk gnused jq procps tmux ];
  tmux-claude-fork = pkgs.writeShellApplication {
    name = "tmux-claude-fork";
    runtimeInputs = claudeForkInputs;
    # The PATH prefix writeShellApplication adds, so the script can keep it
    # out of the pane it creates.
    text = ''
      fork_path_prefix="${lib.makeBinPath claudeForkInputs}"
    '' + builtins.readFile ./claude-fork.sh;
  };
  claudeFork = "${tmux-claude-fork}/bin/tmux-claude-fork";

  tmux-conf = pkgs.callPackage ../../../pkgs/tmux-conf {};
  tmuxConfBase = builtins.readFile "${tmux-conf}/.tmux.conf";
  tmuxConfLocal = builtins.readFile "${tmux-conf}/.tmux.conf.local";
  term = if userParams.tty == "kitty" then "xterm-kitty" else "xterm-256color";
  xclip = "${pkgs.xclip}/bin/xclip";
  wl-copy = "${pkgs.wl-clipboard}/bin/wl-copy";

  ## Tmux config is stitched together as follows:
  ## * tmux.conf from the gpakosz repo is bound to ~/.tmux.conf
  ## * tmux.conf.local is bound to ~/.tmux.conf.local and loaded by tmux.conf
  ## * tmux.conf.local is stitched together from tmux.conf.local from the gpakosz repo and personal config
  ##   * Order of config in tmux config matters
  ##   * Some theme changes are patched in tmux.conf.local
  ##   * them tmux.conf.local is stitched together with personal config, then further theming
  ##   * personal config goes INSIDE the template, just above its `# EOF`
  ##     marker, not appended at the end. gpakosz also runs this file as a
  ##     shell script (`cut -c3- | sh`): line 1 to `# EOF` is a quoted
  ##     here-document the shell skips, and the custom-variable functions
  ##     after it end at `# "$@"`. Anything below that line runs as shell
  ##     commands each time gpakosz probes the file.
  tmuxConfLocalThemed = builtins.replaceStrings ["[THEME_COLORS_TOKEN]"] [theme-colors] tmuxConfLocal;
  tmuxConfEllis = ''
    # -- Ellis' Settings -----------------------------------------------------------

    ## set options (alias for set-option)
    #    -g set globally for all windows and sessions that don't have a local setting for that option
    #    -w current window
    #    -p current pane
    #    -s server
    #    -u unset option
    #    -U unset option on panes of a window as well
    #    -o prevents setting an option that is already set
    #    -q suppresses errors
    #    -a append to string option

    ## Large scrollback buffer
    set-option -g history-limit 100000

    ## Disable the alternate screen so full-screen program output stays in scrollback
    set -g alternate-screen off

    ## Latency tolerance for remote sessions (eternal terminal / ssh)
    ##
    ## With extended-keys + csi-u (set below), C-h/j/k/l arrive as the 8-byte
    ## sequence "ESC [ 104 ; 5 u" rather than a single control byte. Locally the
    ## terminal writes that in one go, but over a network link it can straddle a
    ## packet boundary. gpakosz's escape-time of 10ms is then too short to
    ## reassemble it, and tmux emits the partial sequence into the pane as
    ## literal text.
    set -sg escape-time 100

    ## Likewise, tmux's paste heuristic treats input arriving <1ms apart as a
    ## paste and skips key-binding lookup entirely. A remote link delivers a
    ## whole packet of keystrokes at once, so real keypresses get misclassified
    ## and passed through raw. 0 disables the heuristic; bracketed paste (which
    ## foot supports) handles genuine pastes correctly on its own.
    set -g assume-paste-time 0

    ## Enable mouse interactions
    # set -g mouse on

    ### TODO:
    ### Get rid of manual modification in tmux.conf of
    ### spacer_activity to a space and spacer_current to an empty string

    #-----------------------------------------------
    # Plugins
    #-----------------------------------------------

    ## "sensible" defaults
    run-shell ${pkgs.tmuxPlugins.sensible}/share/tmux-plugins/sensible/sensible.tmux

    ## CPU/GPU display
    # run-shell ${pkgs.tmuxPlugins.cpu}/share/tmux-plugins/cpu/cpu.tmux

    ## Open links
    ## o        open
    ## ctrl-o   open with editor
    ## shift-s  search
    run-shell ${pkgs.tmuxPlugins.open}/share/tmux-plugins/open/open.tmux

    ## Resurrect - save and restore sessions
    set -g @resurrect-strategy-vim 'session'
    set -g @resurrect-strategy-nvim 'session'
    # set -g @resurrect-capture-pane-contents 'on'
    # set -g @resurrect-save-bash-history 'on'
    run-shell ${pkgs.tmuxPlugins.resurrect}/share/tmux-plugins/resurrect/resurrect.tmux

    ## Continuum - automatically save and restore using Resurrect
    set -g @continuum-restore 'on'
    set -g @continuum-save-interval '5' # minutes
    run-shell ${pkgs.tmuxPlugins.continuum}/share/tmux-plugins/continuum/continuum.tmux
    ## Continuum autosaves from a #() job it puts in status-right, which
    ## gpakosz's theme then overwrites. gpakosz re-applies `#!important` lines
    ## after theming, so this puts the job back. Continuum sets the timestamp
    ## only if this was the sole tmux server at startup; testing it keeps a second
    ## server from saving over this one's sessions.
    set -ga status-right '#{?@continuum-save-last-timestamp,#(${pkgs.tmuxPlugins.continuum}/share/tmux-plugins/continuum/scripts/continuum_save.sh),}' #!important

    ## Set terminal colors to support RGB truecolor
    set -as terminal-features ',${term}:RGB'

    ## Set default shell
    set -g default-shell /etc/profiles/per-user/${userParams.username}/bin/zsh

    ## Move status bar to the top
    set -g status-position top

    ## Enable clipboard
    set -g set-clipboard on

    # For sharing clipboard with vim
    # set -g focus-events on

    ## bind options (alias for bind-key)
    #    -N note
    #    -T key-table
    #         prefix table is default (C-a <key>)
    #         root table is keys pressed without prefix
    #    -n alias for -T root

    ## prefix2 allows a second prefix key
    ## Unsetting it here, and setting C-a as prefix key
    set -gu prefix2
    unbind C-a
    unbind C-b
    set -g prefix C-a
    bind C-a send-prefix

    ## Turns on vi-mode for buffer navigation
    # <space> to start selection
    # <enter> to copy text
    set -g mode-keys vi

    set -s copy-command '${wl-copy}'

    # Enable vim-like ctrl-v block selection
    bind -T copy-mode-vi 'C-v' send -X begin-selection \; send -X rectangle-toggle

    # Clipboard copy: override gpakosz copy-selection with copy-pipe to use copy-command
    bind -T copy-mode-vi y send-keys -X copy-pipe-and-cancel
    bind -T copy-mode y send-keys -X copy-pipe-and-cancel

    # Copy and paste in place (replaces tmux-yank Y binding)
    bind -T copy-mode-vi Y send-keys -X copy-pipe-and-cancel \; paste-buffer -p
    bind -T copy-mode Y send-keys -X copy-pipe-and-cancel \; paste-buffer -p

    # Copy without trailing newline (replaces tmux-yank ! binding)
    bind -T copy-mode-vi ! send-keys -X copy-pipe-and-cancel "tr -d '\\n' | ${wl-copy}"
    bind -T copy-mode ! send-keys -X copy-pipe-and-cancel "tr -d '\\n' | ${wl-copy}"

    ## "send-keys" -X sends a command into copy mode
    ## @TODO: remove this once confirmed. Seems to only be needed for tmux 3.1 and older
    # bind -T copy-mode-vi Enter send-keys -X copy-pipe-and-cancel "${xclip} -i -f -selection primary | ${xclip} -i -selection clipboard"
    # bind -T copy-mode-vi MouseDragEnd1Pane send-keys -X copy-pipe-and-cancel "${xclip} -i -f -selection primary | ${xclip} -i -selection clipboard"
    # bind -T copy-mode-vi C-j send-keys -X copy-pipe-and-cancel "${xclip} -i -f -selection primary | ${xclip} -i -selection clipboard"

    # smart pane switching with awareness of vim splits
    # - Local vim: vim-tmux-navigator handles edge fallthrough
    # - Remote vim (SSH/et): title contains edge markers (~L, ~R, ~T, ~B) - fallthrough if at edge
    #
    # Rule: send the key to the pane if its command matches /vim/i, or if its
    # title is nvim's (nixvim-config sets 'titlestring' to "nvim <file> <edge
    # markers>") without this direction's edge marker; otherwise move to the
    # neighbouring pane. The title test is anchored: matching /vim/i anywhere
    # in the title also caught Claude Code sessions named after nixvim and
    # shells whose title shows a path like ~/Code/nixvim-config, and swallowed
    # C-h/j/k/l there. Evaluated with tmux formats (if -F), so a
    # keypress forks nothing. The previous run-shell version spawned sh, two
    # `tmux display-message` clients, grep and a third tmux client per press
    # (~20 ms at full clock, ~60 ms with the CPU capped), and pasted the pane
    # title unquoted into a shell command.
    bind -n C-h if -F '#{||:#{m/ri:vim,#{pane_current_command}},#{&&:#{m/r:^nvim ,#{pane_title}},#{!:#{m/r:~L,#{pane_title}}}}}' { send-keys C-h } { select-pane -L }
    bind -n C-j if -F '#{||:#{m/ri:vim,#{pane_current_command}},#{&&:#{m/r:^nvim ,#{pane_title}},#{!:#{m/r:~B,#{pane_title}}}}}' { send-keys C-j } { select-pane -D }
    bind -n C-k if -F '#{||:#{m/ri:vim,#{pane_current_command}},#{&&:#{m/r:^nvim ,#{pane_title}},#{!:#{m/r:~T,#{pane_title}}}}}' { send-keys C-k } { select-pane -U }
    bind -n C-l if -F '#{||:#{m/ri:vim,#{pane_current_command}},#{&&:#{m/r:^nvim ,#{pane_title}},#{!:#{m/r:~R,#{pane_title}}}}}' { send-keys C-l } { select-pane -R }
    # C-\ switches to last pane (vim panes get the key instead)
    bind -n 'C-\' if -F '#{||:#{m/ri:vim,#{pane_current_command}},#{m/r:^nvim ,#{pane_title}}}' { send-keys 'C-\' } { select-pane -l }

    set -g extended-keys on
    set -g extended-keys-format csi-u

    ## Let programs send escape sequences straight to the terminal, wrapped
    ## in tmux's DCS passthrough. Claude Code's terminal docs ask for it, and
    ## it carries desktop notifications, clipboard writes from tools that
    ## wrap their own (opencode) and inline images. `all`, not `on`: `on`
    ## only passes them from a visible pane, and the notification that
    ## matters comes from an agent in a window you're not looking at.
    set -g allow-passthrough all

    ## Fork the Claude Code session running in this pane into a new split,
    ## same flags and environment, via `claude --resume <id> --fork-session`.
    ## <prefix> a "  stacked, like <prefix> "
    ## <prefix> a %  side by side, like <prefix> %
    ## Shows a message instead when the pane isn't running Claude Code.
    bind a switch-client -T claude-fork
    bind -T claude-fork '"' run-shell "${claudeFork} split '#{pane_id}' -v"
    bind -T claude-fork '%' run-shell "${claudeFork} split '#{pane_id}' -h"
 '';

  eofMarker = "# # /!\\ do not remove the following line\n# EOF\n";
  tmuxConf =
    assert lib.assertMsg (lib.hasInfix eofMarker tmuxConfLocalThemed)
      "tmux: gpakosz's .tmux.conf.local lost its '# EOF' marker; re-check where personal config is spliced in";
    builtins.replaceStrings [ eofMarker ] [ (tmuxConfEllis + theme-status + "\n" + eofMarker) ] tmuxConfLocalThemed;
in
{
  home.packages = with pkgs; [
    tmux
    tmuxPlugins.continuum
    tmuxPlugins.cpu
    tmuxPlugins.open
    tmuxPlugins.resurrect
    tmuxPlugins.sensible
  ];
  ## Claude Code's agent view (`claude agents`, `claude attach`) always
  ## draws fullscreen on the alternate screen, whatever `tui` says, and the
  ## config above turns tmux's alternate-screen off, so it would paint over
  ## the pane's normal screen and leave its frames behind. Switch the
  ## alternate screen on for that pane while one runs.
  programs.zsh.initContent = ''
    claude() {
      if [[ -n $TMUX_PANE && ( $1 == agents || $1 == attach ) ]]; then
        tmux set-option -p -t "$TMUX_PANE" alternate-screen on
        command claude "$@"
        local rc=$?
        tmux set-option -p -u -t "$TMUX_PANE" alternate-screen
        return $rc
      fi
      command claude "$@"
    }
  '';

  home.file.".tmux.conf".text = tmuxConfBase;
  home.file.".tmux.conf.local".text = tmuxConf;
}
