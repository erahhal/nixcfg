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
      ./shell.nix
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
