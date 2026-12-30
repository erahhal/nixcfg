# The shell: zsh with its plugins, prompt and history. A home-manager module with
# nothing graphical in it, shared with the headless veriton nodes
# (modules/hosts/veriton/terminal.nix).
{ config, lib, pkgs, userParams, ... }:
{
  programs.direnv = {
    enable = true;
    enableBashIntegration = true; # see note on other shells below
    nix-direnv.enable = true;
  };

  programs.bash = {
    enable = true;
    bashrcExtra = ''
      TERM=xterm-256color
    '';
  };

  ## zsh doesn't source .profile by default.
  ## but this is handled without this symlink by programs.zsh.sessionVariables above;
  # home.file.".zprofile".source = config.lib.file.mkOutOfStoreSymlink "/home/${userParams.username}/.profile";

  programs.atuin = {
    enable = true;
    enableZshIntegration = true;

    # Run the atuin daemon: the shell hooks (history start/end) talk to a
    # single long-lived daemon over $XDG_RUNTIME_DIR/atuin.sock instead of
    # each shell doing its own synchronous SQLite write. Without the daemon,
    # concurrent shells contend on the DB and the backgrounded `history end`
    # (errors suppressed) intermittently fails to persist, leaving rows stuck
    # at duration=-1 ("in progress"). atuin HIDES in-progress rows from the
    # interactive ctrl-r/up-arrow picker (it filters `duration >= 0`), so
    # those commands look "not saved" even though they are in the DB.
    # home-manager sets settings.daemon.enabled + systemd_socket and creates
    # the atuin-daemon.{socket,service} user units. (Requires atuin >= 18.2.0.)
    daemon.enable = true;

    settings = {
      # Show only history for current terminal. ctrl-r to toggle through modes
      filter_mode = "session";

      # Enter runs command instead of just pasting it to command line
      enter_accept = "true";

      # Don't use full terminal height
      inline_height = "25";

      # Don't check for  updates
      update_check = "false";

      # Show command preview at bottom, for long commands
      show_preview = "true";

      # no borders
      # style = "compact";
    };
  };

  programs.zsh = {
    enable = if userParams.shell == "zsh" then true else false;

    # Use XDG config directory (new default in 26.05+)
    dotDir = "${config.xdg.configHome}/zsh";

    enableCompletion = false;

    shellAliases = {
      something = "${pkgs.ffmpeg}/bin/ffmpeg --someoption";
      n = "nix-shell -p";
      ns = "nix search nixpkgs";
      # r = "nix repl ${inputs.flake-utils-plus.lib.repl}";
      # ssh = "env TERM=xterm-256color ssh";
      ls = "lsd";
      cheat = "function cheat_fn() { curl cht.sh/$1; }; cheat_fn";
    };

    ## Now using atuin

    # history = {
    #   size = 10000;
    #   path = "${config.xdg.dataHome}/zsh/history";
    # };

    plugins = [
      {
        name = "powerlevel10k";
        src = pkgs.zsh-powerlevel10k;
        file = "share/zsh-powerlevel10k/powerlevel10k.zsh-theme";
      }
      # Was loaded through zplug, which was dropped: its only job was this
      # one plugin, cloned at runtime into ~/.zplug, and every `zplug load`
      # deletes and recreates ~/.zplug/log/load_success.log. When tmux
      # restores a dozen panes at once after a reboot, one shell deletes
      # the file while another is locking it, and that pane prints a screen
      # of "failed to open ... load_success.log" and "Can't acquire lock".
      {
        name = "zsh-nix-shell";
        src = pkgs.zsh-nix-shell;
        file = "share/zsh-nix-shell/nix-shell.plugin.zsh";
      }
      ## Now using atuin
      # erahhal/zsh-directory-history
    ];

    initContent = lib.mkMerge [
      # Print the quote first so it shows immediately, rather than after
      # plugins/oh-my-zsh/compinit/etc. finish loading.
      (lib.mkOrder 100 ''
        random_quote_cow() {
          local quotes_file="$1"
          local cow_file="$2"

          if [[ -z "$quotes_file" ]]; then
            echo "Usage: random_quote_cow /path/to/quotes.txt [cow_name]"
            return 1
          fi

          if [[ ! -f "$quotes_file" ]]; then
            echo "Error: Quotes file '$quotes_file' not found"
            return 1
          fi

          if [[ -z "$cow_file" ]]; then
            # No cow specified, use a random cow
            PERL_UNICODE=SA cowsay "$(shuf -n 1 "$quotes_file")"
          else
            # Use the specified cow
            PERL_UNICODE=SA cowsay -f "$cow_file" "$(shuf -n 1 "$quotes_file")"
          fi
          echo ""
        }

        random_quote_cow "${./cowsay/buddha.txt}" "$1"
      '')

      # Load oh-my-zsh (order 800) one shell at a time. When several shells
      # start together, e.g. tmux-continuum restoring panes after a reboot,
      # each finds the completion dump stale, rebuilds it and appends its
      # "#omz fpath:" line with `tee -a`. That line is over 8 KiB, so tee
      # writes it in two pieces and another shell's append can land in
      # between, leaving a bare path fragment that every later shell runs:
      #   .zcompdump-<host>-<ver>:2794: no such file or directory: lib/flatpak/...
      # Waits up to 10 s, then loads anyway.
      (lib.mkOrder 799 ''
        zmodload zsh/system
        _omz_load_lock="''${XDG_RUNTIME_DIR:-''${ZDOTDIR:-$HOME}}/zsh-omz-load.lock"
        : >>| "$_omz_load_lock"
        zsystem flock -t 10 -i 0.05 -f _omz_load_lock_fd "$_omz_load_lock" 2>/dev/null \
          || unset _omz_load_lock_fd
        unset _omz_load_lock
      '')
      (lib.mkOrder 801 ''
        if (( ''${+_omz_load_lock_fd} )); then
          zsystem flock -u $_omz_load_lock_fd
          unset _omz_load_lock_fd
        fi
      '')

      # After the snippets other modules add at the default order.
      (lib.mkOrder 1001 ''
        # Use ctrl-p in addition to the default up-arrow for activating atuin
        bindkey '^p' _atuin_search_widget

        tree () {
          ${pkgs.tree}/bin/tree -C $1 | less
        }
      '')
    ];

    oh-my-zsh = {
      enable = true;

      extraConfig = ''
        # case-sensitive tab completion
        CASE_SENSITIVE="true"

        # ambiguous completion
        setopt MENU_COMPLETE
        # setopt AUTO_MENU

        # Autocomplete for make
        zstyle ':completion::complete:make:*:targets' call-command true
      '';

      ## See: https://github.com/ohmyzsh/ohmyzsh/wiki/Plugins
      plugins = [
        #-----------------------------------
        # History
        # - All disabled, now using Atuin
        #-----------------------------------

        # "history-substring-search"

        ## Not great as it requires manual toggling between local and global history
        ## use ctrl-g to toggle to global
        # "per-directory-history"

        ## Aliases
        ## e.g. h, hs, hsi
        # "history"

        #-----------------------------------
        # New shell functionality
        #-----------------------------------

        ## Doesn't seem to find or generate sqlite db - doesn't work with flakes
        ##  https://github.com/NixOS/nixpkgs/issues/171054
        ##  https://discourse.nixos.org/t/why-isnt-there-an-official-built-in-way-to-find-what-package-provides-a-specific-executable/22937
        # "command-not-found"
        ## ctrl-o to copy command line
        "copybuffer"
        "copypath"
        "emoji"
        ## Switch back and forth between vim and terminal using ctrl-z
        "fancy-ctrl-z"
        "fzf"
        ## Expands globs. Makes command line slow and messy sometimes, especially with a lot of matches
        # "globalias"

        "percol"
        "safe-paste"
        ## hit ESC twice to prefix previous command with sudo
        "sudo"
        ## See: https://github.com/ohmyzsh/ohmyzsh/tree/master/plugins/vi-mode
        "vi-mode"
        ## works with fzf
        # "zsh-interactive-cd"
        "zsh-navigation-tools"

        #-----------------------------------
        # Display
        #-----------------------------------

        ## requires pkgs.acpi
        "battery"
        ## requires pkgs.python39Packages.pygments
        "colorize"
        "colored-man-pages"
        "git-prompt"
        "grc"
        "kube-ps1"
        "screen"
        "virtualenv"

        #-----------------------------------
        # Aliases
        #-----------------------------------

        ## e.g. alias-finder "git pull"
        "alias-finder"
        ## e.g. acs, acs status
        "aliases"
        ## See: https://github.com/ohmyzsh/ohmyzsh/tree/master/plugins/common-aliases
        "common-aliases"
        ## List recent files with v, o, and j
        "fasd"
        ## See: https://github.com/ohmyzsh/ohmyzsh/tree/master/plugins/nmap
        "nmap"
        "python"
        ## e.g. rsync-copy, rsync-move, rsync-update, rsync-synchronize
        "rsync"
        ## See: https://github.com/ohmyzsh/ohmyzsh/tree/master/plugins/systemd
        "systemd"

        #-----------------------------------
        # New commands
        #-----------------------------------

        ## e.g. j foo, jc bar, jo music, jco images
        ## requires pkgs.autojump
        # "autojump"
        "copyfile"
        "emoji-clock"
        "extract"
        "jira"
        ## e.g. pp_json, is_json, urlencode_json, urldecode_json
        "jsontools"
        ## jump <mark-name>, mark [mark-name], unmark [mark-name], marks
        "jump"
        ## e.g. node-docs fs
        "node"
        ## Set PROJECT_PATHS=(~/src ~/work ~/"dir with spaces")
        ## Then jump with pj <project name>
        "pj"
        "scd"
        ## e.g. urlencode, urldecode
        "urltools"
        ## e.g. wake <tab>, wake <device name>
        ## needs: pkgs.wol
        "wakeonlan"
        ## e.g. z <substring of recent directory>
        "z"

        #-----------------------------------
        # Completion plugins
        #-----------------------------------

        # "adb" ## No longer exists?
        "ant"
        "autopep8"
        "aws"
        "bazel"
        "cabal"
        "docker"
        "docker-compose"
        "gem"
        "gitfast"
        "gradle"
        "grails"
        "kops"
        "kubectl"
        "lxd"
        "microk8s"
        "minikube"
        "mvn"
        "mosh"
        "npm"
        "pass"
        "pep8"
        "pip"
        "pylint"
        "redis-cli"
        # "ripgrep" ## No longer exists?
        "rust"
        "stack"
        "yarn"

        #-----------------------------------
        # Mac plugins
        # @TODO: only include these on macs
        #-----------------------------------

        "brew"
        "iterm2"
        "macos"
      ];

      ## See: https://github.com/ohmyzsh/ohmyzsh/wiki/Themes
      theme = "fino-time";
      # theme = "robbyrussell";
      # theme = "half-life";
      # theme = "jonathan";
      # theme = "lambda";
      # theme = "mortalscumbag";
    };
  };

  programs.autojump = {
    enable = true;
  };

  programs.starship = {
    enable = true;
    enableBashIntegration = true;
    settings = {
      username = {
        format = "user: [$user]($style) ";
        show_always = true;
      };
      shlvl = {
        disabled = false;
        format = "$shlvl ▼ ";
        threshold = 4;
      };
      command_timeout = 1000;
    };
  };
}
