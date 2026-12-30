# The part of the theme a terminal shows, shared with the headless veriton nodes
# (modules/hosts/veriton/terminal.nix).
{ ... }:
{
  # --- lsd colors (custom theme for light mode readability) ---
  xdg.configFile."lsd/config.yaml".text = ''
    color:
      theme: custom
  '';

  xdg.configFile."lsd/colors.yaml".text = ''
    user: 30
    group: 91
    permission:
      read: dark_green
      write: dark_yellow
      exec: dark_red
      exec-sticky: 5
      no-access: 245
      octal: 6
      acl: dark_cyan
      context: cyan
    date:
      hour-old: 40
      day-old: 42
      older: 36
    size:
      none: 245
      small: 59
      medium: 89
      large: 125
    inode:
      valid: 13
      invalid: 245
    links:
      valid: 43
      invalid: 85
    tree-edge: 245
    git-status:
      default: 245
      unmodified: 245
      ignored: 245
      new-in-index: dark_green
      new-in-workdir: dark_green
      typechange: dark_yellow
      deleted: dark_red
      renamed: dark_green
      modified: dark_yellow
      conflicted: dark_red
  '';

  # --- Powerlevel10k (not Stylix-managed) ---
  programs.zsh.plugins = [
    {
      name = "powerlevel10k-config";
      src = ./zsh-p10k-config;
      file = "p10k.zsh";
    }
  ];
}
