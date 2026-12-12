{ broken, config, lib, pkgs, inputs, ... }:

let
  userParams = config.hostParams.user;
  env_vars = {
    EDITOR = "vim";
    PATH = "$HOME/Scripts:$HOME/.local/bin:$PATH:/snap/bin:$HOME/.local/share/JetBrains/Toolbox/scripts";
    SSH_ASKPASS = "";
  };
  ia = pkgs.callPackage ../../pkgs/ia {};
in
{
  users.users."${userParams.username}" = {
    isNormalUser = true;
    description = userParams.fullName;
    extraGroups = [
      "dialout" # needed for usb console cable to switch
      "docker"
      "input"
      "lp"
      "nac"
      "networkmanager"
      "podman"
       "render"
      "scanner"
      "sudo"
      "video"
      "wheel"
    ];
    uid = config.hostParams.system.uid;
    shell = if userParams.shell == "zsh" then pkgs.zsh else pkgs.bash;
    openssh.authorizedKeys.keys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDNvmGn1/uFnfgnv5qsec0GC04LeVB1Qy/G7WivvvUZVBBDzp8goe1DsE8M8iqnBSin56gQZDWsd50co2MbFAWuqH2HxY7OGay7P/V2q+SziTYFva85WGl84qWvYMmdB+alAFBT3L4eH5cegC5NhNp+OGsQuq32RdojgXXQt6vyZnaOypuz90k3rqV6Rt+iBTLz6VziasCLcYydwOvi9f1q6YQwGPLKaupDrV6gxvoX9bXLdopqwnXPSE/Eqczxgwc3PefvAJPSd6TOqIXvbtpv/B3Evt5SPe2gq+qASc5K0tzgra8KAe813kkpq4FuKJzHbT+EmO70wiJjru7zMEhd erahhal@nfml-erahhalQFL"
    ];
  };

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQDNvmGn1/uFnfgnv5qsec0GC04LeVB1Qy/G7WivvvUZVBBDzp8goe1DsE8M8iqnBSin56gQZDWsd50co2MbFAWuqH2HxY7OGay7P/V2q+SziTYFva85WGl84qWvYMmdB+alAFBT3L4eH5cegC5NhNp+OGsQuq32RdojgXXQt6vyZnaOypuz90k3rqV6Rt+iBTLz6VziasCLcYydwOvi9f1q6YQwGPLKaupDrV6gxvoX9bXLdopqwnXPSE/Eqczxgwc3PefvAJPSd6TOqIXvbtpv/B3Evt5SPe2gq+qASc5K0tzgra8KAe813kkpq4FuKJzHbT+EmO70wiJjru7zMEhd erahhal@nfml-erahhalQFL"
  ];

  # Note: ranger-image-preview and weechat overlays moved to profiles/common.nix
  # (nixpkgs.overlays not allowed in home-manager when useGlobalPkgs is true)

  home-manager.users.${userParams.username} = {config, ...}: {
    _module.args.inputs = inputs;
    _module.args.userParams = userParams;

    imports = [
      ../desktop/theme
      ../desktop/tmux
      ../desktop/btop
      ../programs/git-ssh-config
      ../programs/vifm
      ../programs/whipper
      ../programs/zellij
    ];

    # ---------------------------------------------------------------------------
    # Nix-specific
    # ---------------------------------------------------------------------------

    programs.home-manager.enable = true;
    programs.direnv = {
      enable = true;
      enableBashIntegration = true; # see note on other shells below
      nix-direnv.enable = true;
    };

    # ---------------------------------------------------------------------------
    # General
    # ---------------------------------------------------------------------------

    xdg.enable = true;

    home.username = userParams.username;
    home.homeDirectory = "/home/${userParams.username}";
    home.file."Scripts".source = ../../scripts;

    home.sessionVariables = env_vars;
    programs.bash.sessionVariables = env_vars;
    programs.zsh.sessionVariables = env_vars;
    systemd.user.sessionVariables = env_vars;

    home.file.".yarnrc.yml".text = ''
      # Matches default location
      cacheFolder: "./.yarn/cache"
    '';

    home.file.".ideavimrc".source = ./ideavim/ideavimrc;

    # Some apps require ~/.local/bin to exist
    home.file.".local/bin/.keep".text = "";

    # ---------------------------------------------------------------------------
    # Selected packages for all hosts
    # ---------------------------------------------------------------------------

    home = {
      extraOutputsToInstall = [ "man" ]; # Additionally installs the manpages for each pkg

      packages = with pkgs; [
        ## system
        brightnessctl
        dconf
        docker-compose
        man-pages
        speedtest-cli
        stress
        stress-ng

        ## color temperature
        gammastep
        wlsunset

        ## terminal tools
        bintools-unwrapped
        cryptsetup
        ia
        jq
        killall
        lsd
        ncdu
        pdftk # for removing password from PDFs
        ripgrep
        unzip

        ## needed by zsh plugins
        acpi
        autojump
        fortune
        fzf
        wol

        ## terminal apps
        joplin
        llmfit
        pandoc
        ranger
        samtools # DNA file processing
        spotify-player
        # unstable.youtube-dl
        trunk.yt-dlp
        weechat

        ## dev
        claude-code
        # nixos-unstable 2026-11-07 codex fails in aws-lc-sys's build script;
        # master since links system aws-lc. Back to plain codex once the
        # channel moves past f4a03c0.
        trunk.codex
        devbox
        difftastic
        git-secrets
        go
        cargo
        cmake
        ## Unused, and pulls in rusty-v8 (all of V8 from source, ~1hr) whenever
        ## the locked nixpkgs rev isn't fully built on Hydra yet
        # deno
        maven
        netlify-cli
        nodejs
        tokei
        uv
        yarn

        ## genai
        litellm
        ## I'm not using this and it takes forever to build
        # (llama-cpp.override { cudaSupport = true; })
        python3Packages.huggingface-hub

        ## python
        pyright
        s-tui
        # (python3.withPackages(python-packages: with python-packages; [
        #   docker
        #   docker-compose
        #   lxml
        #   pandas
        #   pip
        #   pyyaml
        #   requests
        #   virtualenv
        # ]))

        ## Unfree apps
        obsidian
      ];
    };

    # ---------------------------------------------------------------------------
    # Program configuration
    # ---------------------------------------------------------------------------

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

        ''
          # Use ctrl-p in addition to the default up-arrow for activating atuin
          bindkey '^p' _atuin_search_widget

          tree () {
            ${pkgs.tree}/bin/tree -C $1 | less
          }
        ''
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

    programs.git = {
      enable = true;
      signing.format = "openpgp";
      settings = {
        user = {
          name = userParams.fullName;
          email = userParams.email;
        };
        alias = {
          undo = "reset HEAD~1 --mixed";
          date = "for-each-ref --sort=committerdate refs/heads/";
        };
        checkout = {
          defaultRemote = "origin";
        };
        color = {
          ui = "auto";
        };
        core = {
          # Can't specify "${pkgs.neovim}/bin/nvim" because programs.neovim
          # wraps neovim-unwrapped in a special way to load plugins, so must
          # expect nvim to be in $PATH here
          editor = "nvim";
          excludesfile = "~/.gitignore_global";
        };
        # diff = {
        #   colorMoved = "default";
        #   tool = "vimdiff";
        #   mnemonicprefix = true;
        # };
        # difftool = {
        #   prompt = false;
        #   vimdiff = {
        #     trustExitCode = true;
        #   };
        # };
        filter = {
          lfs = {
            clean = "${pkgs.git-lfs}/bin/git-lfs clean -- %f";
            smudge = "${pkgs.git-lfs}/bin/git-lfs smudge --skip -- %f";
            process = "${pkgs.git-lfs}/bin/git-lfs filter-process --skip";
            required = true;
          };
        };
        push = {
          default = "simple";
        };
        rerere = {
          enabled = true;
        };
        include = {
          path = "~/.gitconfig.local";
        };

        #==========================
        # Diff settings
        #==========================

        pager = {
          difftool = true;
        };

        #-------------------
        ## nvim
        # - text-based
        #------------------
        # diff = {
        #   tool = "nvimdiff";
        # };
        # difftool = {
        #   prompt = true;
        # };
        # merge = {
        #   tool = "nvimdiff";
        #   trustExitCode = false;
        # };
        # mergetool = {
        #   trustExitCode = false;
        # };

        #-------------------
        ## meld
        # - gui
        #------------------
        # diff = {
        #   tool = "meld";
        # };
        # difftool = {
        #   prompt = true;
        # };
        # merge = {
        #   tool = "meld";
        #   trustExitCode = true;
        # };

        #-------------------
        ## kdiff3
        # - gui
        #------------------
        diff = {
          tool = "kdiff3";
        };
        difftool = {
          prompt = false;
          keepBackup = false;
          trustExitCode = false;
        };
        "difftool \"kdiff3\"" = {
          cmd = ''${pkgs.kdiff3}/bin/kdiff3'';
        };
        merge = {
          tool = "kdiff3";
          trustExitCode = false;
        };
        mergetool = {
          prompt = false;
          keepBackup = false;
          keepTemporaries = false;
          trustExitCode = false;
        };
        "mergetool \"kdiff3\"" = {
          cmd = ''${pkgs.kdiff3}/bin/kdiff3 -o "$MERGED" "$BASE" "$LOCAL" "$REMOTE"'';
        };

        #-------------------
        ## p4merge
        # - gui
        # - NO WAYLAND
        #------------------

        #-------------------
        ## bcompare
        # - gui-based
        # - commercial
        #------------------
        # merge = {
        #   tool = "bc";
        #   trustExitCode = true;
        # };
        # mergetool = {
        #   bc = {
        #     trustExitCode = true;
        #   };
        # };

        #-------------------
        ## difftastic
        # - uses treesitter to compare at code level
        # - home-manager has first-class setting for this
        # - doesn't seem to support merge
        #------------------
        # diff = {
        #   tool = "difftastic";
        #   external = "${pkgs.difftastic}/bin/difft";
        # };
        # difftool = {
        #   prompt = false;
        # };
        # "difftool \"difftastic\"" = {
        #   cmd = ''${pkgs.difftastic}/bin/difft "$LOCAL" "$REMOTE"'';
        # };
        # merge = {
        #   tool = "difftastic";
        #   trustExitCode = true;
        # };

        #-------------------
        ## diff-so-fancy
        # - text based
        # - home-manager default
        # - home-manager has first-class setting for this.
        #------------------

        # opendiff
        # kdiff3
        # tkdiff
        # xxdiff
        # meld
        # tortoisemerge
        # gvimdiff
        # diffuse
        # diffmerge
        # ecmerge
        # p4merge
        # araxis
        # bc
        # codecompare
        # smerge
        # vimdiff
        # nvimdiff
        # emerge
      };

      # difftastic = {
      #   enable = true;
      #   background = "dark";
      # };

      # diff-so-fancy = {
      #   enable = true;
      # };
    };

    programs.jujutsu = {
      enable = true;
      settings = {
        user = {
          name = userParams.fullName;
          email = userParams.email;
        };
        ui = {
          default-command = "log";
          editor = "nvim";
          pager = "delta";
          diff-formatter = ":git";
        };
      };
    };

    programs.go.enable = true;

    programs.java = {
      enable = true;
      # package = pkgs.zulu17;
    };

    # This value determines the Home Manager release that your
    # configuration is compatible with. This helps avoid breakage
    # when a new Home Manager release introduces backwards
    # incompatible changes.
    #
    # You can update Home Manager without changing this value. See
    # the Home Manager release notes for a list of state version
    # changes in each release.
    home.stateVersion = "22.11";
  };
}
