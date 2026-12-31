{ ... }:
{
  perSystem = { pkgs, ... }:
  let
    mkApp = name: { runtimeInputs ? [], text }: {
      type = "app";
      program = "${pkgs.writeShellApplication {
        inherit name runtimeInputs text;
      }}/bin/${name}";
    };

    hostname = "\"$(hostname)\"";

    # Common cleanup steps run before/after switch
    preSwitch = ''
      # Clear mimeapps if not a symlink (gets overwritten by desktop environments)
      [ -L "''${HOME}/.config/mimeapps.list" ] || rm -f "''${HOME}/.config/mimeapps.list"

      # Clear GPU cache
      mkdir -p "''${HOME}/.config"
      find "''${HOME}/.config/." -type d -name GPUCache -exec rm -rf {} + 2>/dev/null || true

      # Plasma6 overwrites this, messing up the dark theme
      rm -f "''${HOME}/.gtkrc-2.0"
    '';

    postSwitch = ''
      # Fix gnupg permissions
      mkdir -p "''${HOME}/.gnupg"
      chmod 700 "''${HOME}/.gnupg"

      # Restore theme if build changed it
      CURR_THEME="''${CURR_THEME:-}"
      if [ -n "$CURR_THEME" ]; then
        NEW_THEME=$(cat "''${HOME}/.system-theme" 2>/dev/null || echo "")
        if [ "$CURR_THEME" != "$NEW_THEME" ]; then
          systemctl --user restart toggle-theme || true
        fi
      fi
    '';

    # BUILD WITH THE CACHES THE NEW CONFIGURATION DECLARES, not the running
    # system's. A build reads the CURRENT /etc/nix/nix.conf, so a cache taken
    # out of `nix.settings.substituters` because it is down would still be
    # queried -- and fail the build -- by the very rebuild that removes it.
    # Read from the evaluated host rather than restated here, because modules
    # add their own (hyprland does). Costs one extra eval, ~10-15s.
    targetCaches = extraArgs: ''
      SUBSTITUTERS=$(nix eval --raw ${extraArgs} \
        .#nixosConfigurations.${hostname}.config.nix.settings.substituters \
        --apply 'builtins.concatStringsSep " "')
    '';
    cacheArgs = ''--option substituters "$SUBSTITUTERS"'';

    buildAndSwitch = { extraArgs ? "" }: ''
      CURR_THEME=$(cat "''${HOME}/.system-theme" 2>/dev/null || echo "")
      ${preSwitch}
      ${targetCaches extraArgs}
      nixos-rebuild switch --sudo --flake .#${hostname} ${extraArgs} ${cacheArgs} -L
      ${postSwitch}
    '';
  in {
    apps = {
      switch = mkApp "nixcfg-switch" {
        text = buildAndSwitch {};
      };

      debug = mkApp "nixcfg-debug" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true";
        };
      };

      # The terminal setup on a Veriton, and nothing else of it: evaluated here,
      # built there, activated as the user.
      home-node = mkApp "nixcfg-home-node" {
        runtimeInputs = [ pkgs.nix pkgs.openssh ];
        text = ''
          target="erahhal@''${1:?usage: nix run .#home-node -- <address>}"
          attr=.#veritonHome.activationPackage
          drv=$(nix eval --raw "$attr.drvPath")
          out=$(nix eval --raw "$attr.outPath")
          nix build -L --no-link --eval-store auto --store "ssh-ng://$target" "$drv^*"
          # shellcheck disable=SC2029
          ssh "$target" "$out/activate"
        '';
      };

      # Deploy a headless ARM node (veriton-1, veriton-2) from here. This
      # machine evaluates, so the node needs no access to the private inputs,
      # and the node builds, because this one cannot build aarch64.
      switch-node = mkApp "nixcfg-switch-node" {
        runtimeInputs = [ pkgs.nixos-rebuild-ng ];
        text = ''
          node="''${1:?usage: nix run .#switch-node -- <host> [address]}"
          target="root@''${2:-$node.lan}"
          nixos-rebuild switch --flake ".#$node" \
            --build-host "$target" --target-host "$target" -L
        '';
      };

      boot = mkApp "nixcfg-boot" {
        text = ''
          ${targetCaches ""}
          nixos-rebuild boot --sudo --flake .#${hostname} ${cacheArgs} -L
        '';
      };

      show-trace = mkApp "nixcfg-show-trace" {
        text = ''
          ${preSwitch}
          ${targetCaches "--show-trace"}
          nixos-rebuild switch --sudo --show-trace --flake .#${hostname} ${cacheArgs} -L
          ${postSwitch}
        '';
      };

      offline = mkApp "nixcfg-offline" {
        text = ''
          nixos-rebuild switch --sudo --offline --option binary-caches "" --flake .#${hostname} -L
        '';
      };

      local = mkApp "nixcfg-nflx-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nflx-nixcfg ~/Code/nflx-nixcfg --override-input nflx-nixcfg/nm-openconnect-pulse-sso ~/Code/nm-openconnect-pulse-sso --override-input nixcfg-niri ~/Code/nixcfg-niri --override-input nixvim-config ~/Code/nixvim-config --override-input secrets ~/Code/nixcfg-secrets";
        };
      };

      # All three are OURS — genai-server no longer resolves anything
      # personal from a URL inside its own flake — so each is overridden
      # directly. ALL OR NONE: testing a stack change against a stale
      # catalog (or the reverse) is a build that proves nothing about the
      # set you are actually about to deploy.
      #
      # The third is nested, because genai-server-nsfw is an input of
      # genai-server-private rather than of this flake: a host that wants
      # those models wants the module that marks them, and the two arrive
      # together or the entries land in every picker with nothing to say
      # about them.
      genai-server-local = mkApp "genai-server-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input genai-server ~/Code/genai-server --override-input genai-server-private ~/Code/genai-server-private --override-input genai-server-private/genai-server-nsfw ~/Code/genai-server-nsfw";
        };
      };

      # genai-dev from the working tree, for testing a harness or gateway
      # change before it is pushed.
      genai-dev-local = mkApp "genai-dev-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input genai-dev ~/Code/genai-dev";
        };
      };

      nflx-local = mkApp "nixcfg-nflx-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nflx-nixcfg ~/Code/nflx-nixcfg";
        };
      };

      nflx-vpn = mkApp "nixcfg-nflx-vpn" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nflx-nixcfg ~/Code/nflx-nixcfg --override-input nflx-nixcfg/nm-openconnect-pulse-sso ~/Code/nm-openconnect-pulse-sso";
        };
      };

      nflx-vpn-haze = mkApp "nixcfg-nflx-vpn" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nflx-nixcfg ~/Code/nflx-nixcfg --override-input nflx-nixcfg/nm-openconnect-pulse-sso ~/Code/nm-openconnect-pulse-sso-haze";
        };
      };

      niri-local = mkApp "nixcfg-niri-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nixcfg-niri ~/Code/nixcfg-niri";
        };
      };

      nixvim-local = mkApp "nixcfg-nixvim-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input nixvim-config ~/Code/nixvim-config";
        };
      };

      secrets-local = mkApp "nixcfg-secrets-local" {
        text = buildAndSwitch {
          extraArgs = "--show-trace --override-input debug-mode github:boolean-option/true --override-input secrets ~/Code/nixcfg-secrets";
        };
      };

      update = mkApp "nixcfg-update" {
        text = ''
          nix flake update
        '';
      };

      update-nflx = mkApp "nixcfg-update-nflx" {
        text = ''
          nix flake lock --update-input nflx --update-input nflx-vpn --update-input openconnect-pulse-launcher
        '';
      };

      update-secrets = mkApp "nixcfg-update-secrets" {
        text = ''
          nix flake lock --update-input secrets
        '';
      };

      upgrade = mkApp "nixcfg-upgrade" {
        text = ''
          nix flake update
          ${buildAndSwitch {}}
        '';
      };

      # Dry-run the system build and show what would compile locally vs come
      # from a binary cache. Anything under "will be built" is not cached:
      # either unfree/custom (expected) or something Hydra hasn't built (or
      # failed) for the locked nixpkgs rev. Heavy compiles there usually mean
      # flake.lock landed ahead of the cache — wait a day or roll it back.
      preflight = mkApp "nixcfg-preflight" {
        text = ''
          echo "==> Dry-run evaluating host $(hostname) (takes a minute)..."
          log=$(nix build --dry-run .#nixosConfigurations.${hostname}.config.system.build.toplevel 2>&1) || {
            echo "$log"
            exit 1
          }

          mapfile -t builds < <(echo "$log" \
            | awk '/derivations? will be built:/{s=1;next} /paths? will be fetched/{s=0} s' \
            | grep -oE '[a-z0-9]{32}-\S+\.drv' \
            | sed -E 's/^[a-z0-9]{32}-//; s/\.drv$//' \
            | sort -u)

          nfetch=$(echo "$log" | awk '/paths? will be fetched/{s=1;next} s && /\/nix\/store\//{n++} END{print n+0}')
          dl=$(echo "$log" | grep -oE '[0-9.]+ [KMG]iB download' | head -1 || true)

          echo
          if [ "''${#builds[@]}" -eq 0 ]; then
            echo "Nothing to build locally."
          else
            echo "Will build locally (''${#builds[@]}):"
            printf '  %s\n' "''${builds[@]}"
            big=$(printf '%s\n' "''${builds[@]}" \
              | grep -iE 'rusty-v8|chromium|electron-unwrapped|webkit|qtwebengine|llvm|-gcc-|rustc|ghc-[0-9]|firefox|thunderbird|libreoffice|blender|cuda|tensorflow|linux-[0-9]' || true)
            if [ -n "$big" ]; then
              echo
              echo "WARNING: heavy builds missing from the binary cache:"
              echo "$big" | sed 's/^/  !! /'
              echo "Hydra likely hasn't finished this nixpkgs rev. Consider waiting"
              echo "a day, or: git checkout flake.lock"
            fi
          fi
          echo
          echo "Substitutable from caches: $nfetch paths ''${dl:+($dl)}"
        '';
      };

      bt-mic = mkApp "nixcfg-bt-mic" {
        runtimeInputs = [ pkgs.pulseaudio ];
        text = ''
          # Switch every connected Bluetooth audio card to the headset profile
          # so the mic engages. WirePlumber should do this automatically when
          # an app opens a recording stream; this is the manual escape hatch.
          mapfile -t cards < <(pactl list cards short | awk '/bluez_card/ {print $2}')
          if [ "''${#cards[@]}" -eq 0 ]; then
            echo "No bluez cards connected." >&2
            exit 1
          fi
          for card in "''${cards[@]}"; do
            echo "Switching $card -> headset-head-unit"
            pactl set-card-profile "$card" headset-head-unit
            mac="''${card#bluez_card.}"
            src="bluez_input.$(echo "$mac" | tr '_' ':')"
            pactl set-source-mute "$src" 0 2>/dev/null || true
          done
          echo "Done. Default source:"
          pactl get-default-source
        '';
      };

      gc = mkApp "nixcfg-gc" {
        text = ''
          nix-store --gc
          nix-env --delete-generations old
        '';
      };

      remote-install = mkApp "nixcfg-remote-install" {
        text = builtins.readFile ../nixos-anywhere/install.sh;
      };

      get-new-packages = mkApp "nixcfg-get-new-packages" {
        runtimeInputs = [ pkgs.nvd ];
        text = ''
          nix build --override-input nixpkgs github:NixOS/nixpkgs/nixos-24.05 -v .#nixosConfigurations."${hostname}".config.system.build.toplevel
          nvd diff /run/current-system result
          rm result
        '';
      };
    };
  };
}
