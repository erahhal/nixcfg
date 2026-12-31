# The two Acer Veriton GN100s (NVIDIA GB10: 20 ARM cores and a Blackwell GPU
# sharing 128GB), cabled together over ConnectX-7. Headless genai-server nodes
# behind the HomeFree controller, beside logistikon.
#
# Not built from shared.baseModules: that is this repo's desktop, with x86-only
# packages in it. modules/hosts/veriton is the whole system.
{ self, inputs, ... }:
let
  # nixos-dgx-spark's own nixpkgs; see the input in flake.nix.
  inherit (inputs.nixos-dgx-spark.inputs) nixpkgs;

  logistikon = self.nixosConfigurations.logistikon.config;

  mkNode = { hostName, linkAddress }: nixpkgs.lib.nixosSystem {
    specialArgs = {
      inherit hostName inputs linkAddress;
      # Name, email and terminal colours are logistikon's, so they live once.
      terminalUser = logistikon.hostParams.user;
      terminalColors = logistikon.lib.stylix.colors;
    };
    modules = [
      { nixpkgs.hostPlatform = "aarch64-linux"; }
      { nixpkgs.overlays = [ inputs.nixos-dgx-spark.overlays.fixes ]; }
      inputs.nixos-dgx-spark.nixosModules.dgx-spark
      inputs.disko.nixosModules.disko
      inputs.genai-server.nixosModules.default
      inputs.home-manager.nixosModules.home-manager
      ../../modules/hosts/veriton
      # Who the controller's proxy may speak for, which is the same answer on
      # every node. Read from logistikon rather than repeated, because the
      # address in it comes from the private secrets repo.
      {
        services.genai-server.identity = {
          inherit (logistikon.services.genai-server.identity)
            mode userHeader trustedProxies owner admins;
        };
      }
    ];
  };
in
{
  flake.nixosConfigurations = {
    veriton-1 = mkNode { hostName = "veriton-1"; linkAddress = 1; };
    veriton-2 = mkNode { hostName = "veriton-2"; linkAddress = 2; };
  };

  # The same terminal without the machine around it, for when HomeFree manages
  # the Veritons (nix run .#home-node). Not in homeConfigurations: the entry
  # already there does not evaluate, and takes any beside it down with it.
  flake.veritonHome = inputs.home-manager.lib.homeManagerConfiguration {
    pkgs = import nixpkgs {
      system = "aarch64-linux";
      config.allowUnfree = true;
      # See terminal.nix.
      overlays = [
        (_: _: {
          tmux-conf = inputs.nixpkgs.legacyPackages.x86_64-linux.callPackage ../../pkgs/tmux-conf { };
        })
      ];
    };
    extraSpecialArgs = {
      inherit inputs;
      userParams = logistikon.hostParams.user;
      terminalUser = logistikon.hostParams.user;
      terminalColors = logistikon.lib.stylix.colors;
    };
    modules = [
      ../../modules/hosts/veriton/home.nix
      {
        home = {
          inherit (logistikon.hostParams.user) username;
          homeDirectory = "/home/${logistikon.hostParams.user.username}";
          # home-manager follows this repo's nixpkgs and the machines' is older.
          enableNixpkgsReleaseCheck = false;
        };
      }
    ];
  };
}
