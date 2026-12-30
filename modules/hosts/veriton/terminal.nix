# erahhal's terminal on the nodes: the same shell, prompt, tmux and Neovim as
# the desktops, without the desktop. Nothing here runs unless someone is logged
# in, apart from etserver, so the memory stays with the models.
{ inputs, lib, pkgs, terminalUser, terminalColors, ... }:
{
  # modules/desktop/tmux reads these files while evaluating, and it is
  # logistikon that evaluates. They are plain text, the same on any machine.
  nixpkgs.overlays = [
    (_: _: {
      tmux-conf = inputs.nixpkgs.legacyPackages.x86_64-linux.callPackage ../../../pkgs/tmux-conf { };
    })
  ];

  # Remote shells that survive a dropped WiFi connection.
  services.eternal-terminal.enable = true;
  networking.firewall.allowedTCPPorts = [ 2022 ];
  environment.variables.ET_NO_TELEMETRY = "1";

  environment.systemPackages = with pkgs; [
    cowsay # the greeting in modules/base-user/shell.nix
    dmidecode
    file
    htop
    iperf3
    iw
    lsof
  ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs.userParams = terminalUser;

    users.erahhal = {
      imports = [
        ../../base-user/shell.nix
        ../../desktop/theme/terminal.nix
        ../../desktop/tmux
        ../../desktop/btop
        ../../programs/vifm
        inputs.nixvim-config.homeManagerModules.default
      ];

      # What tmux reads its palette from. Stylix itself stays on the desktops.
      lib.stylix.colors = terminalColors;

      nixvim-config = {
        enable = true;
        enable-ai = false;
        enable-startify-cowsay = true;
        disable-indent-blankline = true;
        colorscheme = "tokyonight-storm";
      };

      # `docker` here is Podman, whose version oh-my-zsh's docker plugin takes for
      # an old Docker, so each shell copies the plugin's completion file into the
      # cache. The first copy arrives read-only, like everything in the Nix store,
      # and every later one failed with "Permission denied".
      programs.zsh.initContent = lib.mkOrder 798 ''
        () {
          [[ -e $1 && ! -w $1 ]] && chmod u+w $1
        } "''${XDG_CACHE_HOME:-$HOME/.cache}/oh-my-zsh/completions/_docker"
      '';

      programs.git = {
        enable = true;
        settings = {
          user = {
            name = terminalUser.fullName;
            inherit (terminalUser) email;
          };
          alias = {
            undo = "reset HEAD~1 --mixed";
            date = "for-each-ref --sort=committerdate refs/heads/";
          };
          core.editor = "nvim";
          push.default = "simple";
          rerere.enabled = true;
        };
      };

      home = {
        sessionVariables.EDITOR = "vim";
        packages = with pkgs; [
          acpi
          difftastic
          fortune
          fzf
          killall
          lsd
          ncdu
          ranger
          unzip
          vifm
        ];
        stateVersion = "26.11";
      };
    };
  };
}
