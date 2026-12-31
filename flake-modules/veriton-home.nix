# The terminal on the two Acer Veriton GN100s. The machines themselves are not
# here: HomeFree manages them (GenAI app, Machines page), and this only sets up
# the user's home on them.
#
#   nix run .#home-node -- 10.0.0.72
{ self, inputs, ... }:
let
  logistikon = self.nixosConfigurations.logistikon.config;
  inherit (logistikon.hostParams) user;
in
{
  # Not in homeConfigurations: the entry already there does not evaluate, and
  # takes any beside it down with it.
  flake.veritonHome = inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = import inputs.nixpkgs {
      system = "aarch64-linux";
      config.allowUnfree = true;
      overlays = [
        # modules/desktop/tmux reads these files while evaluating, and it is
        # logistikon that evaluates. They are plain text, the same anywhere.
        (_: _: {
          tmux-conf = inputs.nixpkgs.legacyPackages.x86_64-linux.callPackage ../pkgs/tmux-conf { };
        })
      ];
    };
    # Name, email and terminal colours are logistikon's, so they live once.
    extraSpecialArgs = {
      inherit inputs;
      userParams = user;
      terminalUser = user;
      terminalColors = logistikon.lib.stylix.colors;
    };
    modules = [
      ../modules/home/veriton.nix
      {
        home = {
          inherit (user) username;
          homeDirectory = "/home/${user.username}";
        };
      }
    ];
  };
}
