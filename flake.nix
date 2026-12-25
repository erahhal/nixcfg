{
  description = "NixOS configuration with flakes";

  inputs = {
    debug-mode.url = "github:boolean-option/false";

    # Use unstable for main
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    nixos-wsl.url = "github:nix-community/NixOS-WSL/main";

    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";

    lanzaboote.url = "github:nix-community/lanzaboote/v0.4.1";
    lanzaboote.inputs.nixpkgs.follows = "nixpkgs";

    # CachyOS-signed kernel + systemd-boot for Easy Anti-Cheat Linux v2 (Fortnite) on msi-linux.
    # Intentionally does NOT follow our nixpkgs: the signed NVIDIA kernel module must match NVIDIA
    # userspace from this flake's own nixpkgs, which its CI keeps in lockstep with CachyOS.
    nix-cachyos-kernel.url = "github:xddxdd/nix-cachyos-kernel";

    # Should match nixpkgs version
    # home-manager.url = "github:nix-community/home-manager/release-24.11";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # Trails trunk - latest packages with broken commits filtered out
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Very latest packages - some commits broken
    nixpkgs-trunk.url = "github:NixOS/nixpkgs";

    # Updated packages: blender
    nixpkgs-erahhal.url = "github:erahhal/nixpkgs";

    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    flake-utils.url = "github:numtide/flake-utils";

    flake-utils-plus.url = "github:gytis-ivaskevicius/flake-utils-plus";
    flake-utils-plus.inputs.flake-utils.follows = "flake-utils";

    # flake-parts
    flake-parts.url = "github:hercules-ci/flake-parts";
    flake-parts.inputs.nixpkgs-lib.follows = "nixpkgs";

    import-tree.url = "github:vic/import-tree";

    # Secrets management
    secrets.url = "git+ssh://git@github.com/erahhal/nixcfg-secrets";

    flox.url = "github:flox/flox";

    switchyard = {
      url = "github:alyraffauf/switchyard";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixcfg-niri = {
      url = "github:erahhal/nixcfg-niri";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # AI model-serving stack (llama-swap, whisper, Open WebUI, ComfyUI).
    genai-server = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/homefree/genai-server.git";
      ref = "main";
    };

    # The private half of that stack's model catalog: the model choices
    # that are personal, or otherwise not for publishing. A plain NixOS
    # module that only ADDS catalog entries — the shipped catalog is
    # mkDefault priority, so they merge rather than replace — and it holds
    # no secrets: gated entries set `civitaiToken = true` and read whatever
    # token the host points at.
    #
    # DECLARED HERE, not inside genai-server, and that is the whole reason
    # it moved. As an input of genai-server it made a publishable repo name
    # a private one, made the public flake unevaluable without read access
    # to it, and pushed those model choices onto every consumer of the
    # stack. Here it is what it always was: one more module this host
    # imports, next to the one it extends.
    #
    # RESTORED 2026-09-17. ff7fd22 ("oom fixes; bumped niri") deleted this
    # block while `flake-modules/hosts/logistikon.nix` kept importing
    # `inputs.genai-server-private.nixosModules.default`, so committed main
    # could not evaluate that host at all — "error: attribute
    # 'genai-server-private' missing". Nothing about the deletion was
    # deliberate: the commit is about OOM tuning and a niri bump, and the
    # rationale above went with it. An input and the import that needs it
    # are one decision; removing either alone is how a host stops building
    # for a reason nobody connects to the commit that did it.
    genai-server-private = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/erahhal/genai-server-private.git";
      ref = "main";
    };

    # Provider-agnostic AI development: programs.genai-dev renders one model
    # catalog per endpoint into every coding harness (claude-local,
    # opencode-local, hermes-local, ...), plus the model gateway and the
    # software factory. It never requires genai-server: the local fleet's
    # models are handed to it from genai-server's lib.harnessModels here.
    # NOT following our nixpkgs, deliberately: the gateway's Bifrost comes
    # from genai-dev's own pin, the version its config is tested against
    # (ours predates Bifrost in nixpkgs). The harnesses still use our pkgs.
    genai-dev = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/homefree/genai-dev.git";
      ref = "main";
    };

    # The house audio fleet (snapcast, run from the HomeFree box). Only its
    # `sender` module is used here -- a laptop's audio goes to the house as
    # a stream of its own; see modules/services/mediaserver-sender. That
    # module needs none of the flake's inputs, so they all follow ours and
    # the lock gains no second nixpkgs.
    mediaserver = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/homefree/mediaserver.git";
      ref = "master";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-unstable.follows = "nixpkgs-unstable";
      inputs.nixpkgs-trunk.follows = "nixpkgs-trunk";
      inputs.nixos-hardware.follows = "nixos-hardware";
      inputs.nixvim-config.follows = "nixvim-config";
    };

    steam-loader = {
      url = "path:./modules/programs/steam-loader";
    };

    # Home-manager theming
    nix-colors.url = "github:misterio77/nix-colors";

    stylix.url = "github:nix-community/stylix";
    stylix.inputs.nixpkgs.follows = "nixpkgs";

    # Software KVM - use flake for latest with modifier key fix (PR #238)
    lan-mouse.url = "github:feschber/lan-mouse";
    lan-mouse.inputs.nixpkgs.follows = "nixpkgs";

    # Hyprland WM
    hyprland.url = "git+https://github.com/hyprwm/Hyprland?submodules=1";

    nixd.url = "github:nix-community/nixd";

    # claude-code in nixpkgs trails Anthropic releases by days/weeks (PR
    # review + maintainer lag). sadjow/claude-code-nix republishes the
    # prebuilt native binary within ~1h of release via an hourly updater.
    # Its overlays.default sets pkgs.claude-code with final.callPackage, so
    # it builds against OUR nixpkgs -- `follows` just keeps the lock from
    # pulling in a second nixpkgs (the flake's own nixpkgs is only used by
    # its packages/apps/devShell outputs, which we don't consume). The
    # heavy part is a fixed-output binary fetch (content-addressed), so no
    # extra substituter is needed. Applied in modules/system/overlays.
    claude-code = {
      url = "github:sadjow/claude-code-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixpkgs dropped brave and brave-origin on 2026-11-03
    # (NixOS/nixpkgs#582838): a browser needs a committer among its
    # maintainers, and none of Brave's were. One of those maintainers,
    # buckley310, carries the same package on here -- make-brave.nix is
    # identical to the dropped one, repackaging Brave's official .deb, so
    # nothing compiles. Bump with `nix flake update brave-browser-nix`.
    # Applied in modules/system/overlays/brave.nix; drop it if brave
    # returns to nixpkgs.
    brave-browser-nix = {
      url = "git+https://codeberg.org/buckley310/brave-browser-nix?ref=main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Claude Code statusline showing 5h/7d rate-limit usage. Non-flake
    # source input so `nix flake update` tracks upstream; packaged in
    # pkgs/claude-statusbar, wired up in modules/programs/ai-coding.
    claude-statusbar = {
      url = "github:leeguooooo/claude-code-usage-bar";
      flake = false;
    };

    # Leap Motion (Ultraleap) hand tracking as hardware.leap-motion: the
    # rescued Gemini 5.17 service with fixes, on-demand start/stop, the
    # leap-midi bridge and Theremotion. Its module builds against the host's
    # pkgs; the follows also covers its ultraleap-nix input.
    leap-motion = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/erahhal/leap-motion.git";
      ref = "main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Projection-mapping / VJ pipeline (Splash, vimix, ossia score with
    # Shmdata, Blender + Splash add-on, Meshroom, hap-encode) as
    # programs.projection-mapping. Its module builds against the host's
    # pkgs, so the follows only keeps a second nixpkgs out of the lock.
    projection-mapping = {
      type = "git";
      url = "ssh://git@git.homefree.host:3022/erahhal/projection-mapping.git";
      ref = "main";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixvim-config.url = "git+https://git.homefree.host/homefree/nixvim-config";

    # HomeFree, for its Home Display kiosk module (modules/display-kiosk.nix,
    # used by hostParams.kiosk). Source only: the module needs nothing from
    # HomeFree's flake, and its inputs would all land in this lock.
    homefree-src = {
      url = "git+https://git.homefree.host/homefree/homefree?shallow=1";
      flake = false;
    };

    plasma-manager = {
      url = "github:nix-community/plasma-manager";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak/?ref=v0.6.0"; # Use latest stable

  };

  outputs = inputs:
  inputs.flake-parts.lib.mkFlake { inherit inputs; } {
    systems = [ "x86_64-linux" ];

    imports = [ (inputs.import-tree ./flake-modules) ];
  };
}
