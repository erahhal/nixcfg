# erahhal's terminal on the nodes: the same shell, prompt, tmux and Neovim as
# the desktops, without the desktop. Nothing here runs unless someone is logged
# in, apart from etserver, so the memory stays with the models.
{ inputs, pkgs, terminalUser, terminalColors, ... }:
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
    extraSpecialArgs = {
      inherit inputs terminalUser terminalColors;
      userParams = terminalUser;
    };

    users.erahhal = ./home.nix;
  };
}
