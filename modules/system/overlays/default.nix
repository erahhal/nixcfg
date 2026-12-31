# Package config: allowUnfree, unstable/trunk channels, overlays
{ config, inputs, lib, system, ... }:
{
  nixpkgs = {
    config = {
      allowUnfree = true;

      # NO allowBroken HERE, AND IT MUST STAY THAT WAY. It is not a harmless
      # "let me build broken things" switch any more: since the 2026-10-01
      # nixpkgs bump, meta.broken is computed from the new problems framework
      # (check-meta.nix: `broken = hasProblemKind "broken"`) and the broken
      # problem's generator opens with `if allowBroken then attrs: false`
      # (problems.nix). Setting it therefore makes meta.broken read FALSE on
      # EVERY package in the tree -- not just for us, but for the ~20 places
      # in nixpkgs whose own Nix code filters on it: gimp/wrapper.nix and
      # inkscape/with-extensions.nix dropping incompatible plugins,
      # matrix-synapse's optional deps, tree-sitter grammars, nushell and
      # maubot plugins, `doCheck = !valgrind.meta.broken`. With it on,
      # gimp-with-plugins pulled all seven GIMP-2-only plugins into a GIMP 3
      # build and died compiling farbfeld.
      #
      # Nothing here needs it. The `broken` stub helper (lib/broken.nix, used
      # as `(broken vllm)` in modules/hosts/nflx-erahhal-p16) builds its
      # stubs from its OWN pkgs instance that sets allowBroken itself
      # (lib/shared.nix, flake-modules/home.nix) -- and nixpkgs only checks
      # validity in the instance that CREATES a derivation, never in the
      # consumer, so those stubs pass through this one untouched. Verified.
      #
      # If a package here is ever genuinely marked broken upstream, eval
      # fails naming it; wrap it as `(broken thatPackage)` or set
      # `problems.handlers.<pkg>.broken = "warn"` for that one package, which
      # leaves meta.broken intact. Do not reach for the global flag.
      #
      # (An electron_39 note used to sit here. It documented
      # `permittedInsecurePackages = [ "electron-39.8.10" ]`, added
      # 2026-06-03 and removed 2026-06-13 in "fixed issues with slow
      # builds"; the comment outlived the setting. logseq is not installed
      # anywhere in this repo, and obsidian and bitwarden-desktop both
      # evaluate with no flag at all. Note electron_39 is marked INSECURE,
      # not broken, so allowBroken never covered it regardless.)

      # gtk2 is marked broken as a removal notice (NixOS/nixpkgs#410814),
      # not because it fails to build: "migrate to gtk3/gtk4 before NixOS
      # 27.05". Astrill (pkgs/astrillvpn) is a prebuilt GTK2 binary, with
      # the vendored pkgs/libappindicator-gtk2 alongside it, so it can't
      # migrate. This lets gtk2 evaluate (as a warning) without touching
      # meta.broken. Once nixpkgs actually removes gtk2, Astrill has to be
      # dropped or gtk2 vendored as well.
      problems.handlers."gtk+".broken = "warn";

      packageOverrides = pkgs: {
        unstable = import inputs.nixpkgs-unstable {
          config = config.nixpkgs.config;
          inherit system;
        };
        trunk = import inputs.nixpkgs-trunk {
          config = config.nixpkgs.config;
          inherit system;
        };
        erahhal = import inputs.nixpkgs-erahhal {
          config = config.nixpkgs.config;
          inherit system;
        };
        # bottles = pkgs.bottles.override {
        #   removeWarningPopup = true;
        # };
      };
    };
  };

  nixpkgs.overlays = [
    # Always-fresh Claude Code. nixpkgs' claude-code lags Anthropic releases
    # by days/weeks; sadjow/claude-code-nix republishes within ~1h. This
    # overlay redefines pkgs.claude-code (a prebuilt native Bun binary built
    # against our nixpkgs via final.callPackage), transparently upgrading the
    # `claude-code` entry in modules/base-user. See the input in flake.nix.
    inputs.claude-code.overlays.default

    (final: prev: {
      # xwayland-satellite 0.8.3 rounds X11 popup sizes DOWN to whole logical
      # pixels at fractional scales, then sizes the X window back from that,
      # so every menu ends up 1-2 px shorter than GTK asked for. GtkMenu then
      # decides its items don't fit and turns on scroll arrows, which take
      # most of a short menu: Bambu Studio's 2-item File > Import submenu at
      # scale 1.8 came out as two arrows around an unreadable sliver. Every X11
      # GTK app is affected, at GDK_SCALE=1 too. Upstream fixed it the day after
      # 0.8.3 (Supreeeme/xwayland-satellite#448, the first commit after the
      # tag). The version gate drops that patch once a newer release ships it.
      #
      # It also drops a fullscreen request that arrives between mapping a window and creating its
      # toplevel ("Tried to set window without role fullscreen"), so games lose a race and open
      # tiled now and then (Factorio did). Not fixed upstream as of 2026-12-28 (fbeec71), so this
      # one has no version gate: when it stops applying, check whether upstream has fixed it.
      #
      # And it doesn't apply the display scale to relative motion, so in games that capture the
      # mouse it is slower than the normal pointer by that factor (2.67x on the 4K TV: Disfigure,
      # Enlisted). Open upstream as Supreeeme/xwayland-satellite#409, fix in #420. No version gate
      # either: drop it once it's merged.
      xwayland-satellite = prev.xwayland-satellite.overrideAttrs (old: {
        patches =
          (old.patches or [ ])
          ++ final.lib.optional (prev.xwayland-satellite.version == "0.8.3") (final.fetchpatch {
            name = "xwayland-satellite-round-up-popup-size.patch";
            url = "https://github.com/Supreeeme/xwayland-satellite/commit/63cdf17f17b4ee231ef862690048549f218e8e0e.patch";
            hash = "sha256-S8CGCP7HIqyJd+eiiUxfV9fEOZummbd4AkwpnobR8wg=";
          })
          ++ [
            ../../../overlays/xwayland-satellite-early-fullscreen.patch
            ../../../overlays/xwayland-satellite-relative-motion-scale.patch
          ];
      });

      # Fix gamescope 3.16.22 swapchain handling for Wayland compositors:
      # 1) vulkan_remake_swapchain() re-queries surface capabilities (stale
      #    caps from init cause vkCreateSwapchainKHR to fail on Wayland)
      # 2) Replace assert(bRet) with graceful error return
      # 3) Replace infinite acquire loops with bounded retry
      # (ValveSoftware/gamescope#1857). Remove once upstream fixes this.
      gamescope = prev.gamescope.overrideAttrs (old: {
        postPatch = (old.postPatch or "") + ''
          # 1) In vulkan_remake_swapchain: re-query surface caps + replace assert
          substituteInPlace src/rendervulkan.cpp \
            --replace-fail \
              '	bool bRet = vulkan_make_swapchain( pOutput );
	assert( bRet ); // Something has gone horribly wrong!
	return bRet;
}' \
              '	// Re-query surface capabilities (may have changed since init on Wayland)
	if ( GetBackend()->UsesVulkanSwapchain() )
	{
		auto result = g_device.vk.GetPhysicalDeviceSurfaceCapabilitiesKHR( g_device.physDev(), pOutput->surface, &pOutput->surfaceCaps );
		if ( result != VK_SUCCESS )
		{
			fprintf( stderr, "[gamescope] vulkan_remake_swapchain: failed to re-query surface caps\\n" );
			return false;
		}
		uint32_t formatCount = 0;
		result = g_device.vk.GetPhysicalDeviceSurfaceFormatsKHR( g_device.physDev(), pOutput->surface, &formatCount, nullptr );
		if ( result == VK_SUCCESS && formatCount != 0 )
		{
			pOutput->surfaceFormats.resize( formatCount );
			g_device.vk.GetPhysicalDeviceSurfaceFormatsKHR( g_device.physDev(), pOutput->surface, &formatCount, pOutput->surfaceFormats.data() );
		}
	}
	bool bRet = vulkan_make_swapchain( pOutput );
	if ( !bRet )
		fprintf( stderr, "[gamescope] vulkan_remake_swapchain: swapchain recreation failed\\n" );
	return bRet;
}

// Bounded retry for swapchain acquire (prevents infinite loop)
bool vulkan_remake_and_acquire( void )
{
	int attempts = 0;
	while ( !acquire_next_image() )
	{
		if ( ++attempts > 3 || !vulkan_remake_swapchain() )
			return false;
	}
	return true;
}'

          # 2) Replace infinite acquire loops with bounded retry
          substituteInPlace src/rendervulkan.cpp \
            --replace-fail \
              '	while ( !acquire_next_image() )
		vulkan_remake_swapchain();
}

gamescope::Rc<CVulkanTexture> vulkan_create_1d_lut' \
              '	vulkan_remake_and_acquire();
}

gamescope::Rc<CVulkanTexture> vulkan_create_1d_lut'

          # 3) Replace infinite acquire loop in vulkan_make_output
          substituteInPlace src/rendervulkan.cpp \
            --replace-fail \
              '		while ( !acquire_next_image() )
			vulkan_remake_swapchain();
	}
	else' \
              '		vulkan_remake_and_acquire();
	}
	else'

          # 4) Replace infinite acquire loop in steamcompmgr
          substituteInPlace src/steamcompmgr.cpp \
            --replace-fail \
              '			vulkan_remake_swapchain();

				while ( !acquire_next_image() )
					vulkan_remake_swapchain();' \
              '			vulkan_remake_swapchain();
				vulkan_remake_and_acquire();'

          # 5) Fix: set g_bFirstFrame=false before focus check in paint_all().
          # Without this, during Steam startup when no X11 window has focus,
          # paint_all() returns early and g_bFirstFrame stays true forever,
          # preventing the SDL window from ever being shown.
          substituteInPlace src/steamcompmgr.cpp \
            --replace-fail \
              '	if ( !pFocus )
		return;' \
              '	g_bFirstFrame = false;
	if ( !pFocus )
		return;'

          # 6) Add declaration to header
          substituteInPlace src/rendervulkan.hpp \
            --replace-fail \
              'bool vulkan_remake_swapchain( void );' \
              'bool vulkan_remake_swapchain( void );
bool vulkan_remake_and_acquire( void );'
        '';
      });

      # JetBrains moved Toolbox downloads behind signed CloudFront URLs, so the
      # download-cdn.jetbrains.com path nixpkgs pins now 404s on every unsigned
      # request and the build dies in fetchzip rather than in the package.
      # download.jetbrains.com still serves it and redirects to a signed CDN
      # URL, which curl follows.
      #
      # This has to go through `.override` on the fetchzip argument rather than
      # `overrideAttrs`: on Linux the package is a buildFHSEnv whose `src` is a
      # let-bound fetchzip, baked into runScript/extraInstallCommands as a
      # string and re-exported only as passthru.src. An `overrideAttrs` src is
      # therefore never read -- it silently does nothing. Rewriting only the
      # host leaves upstream's version and hash in play (the fetch is
      # fixed-output, so the store path doesn't change), which keeps a future
      # nixpkgs bump working. Drop this once nixpkgs stops fetching the CDN
      # host directly.
      jetbrains-toolbox = (prev.jetbrains-toolbox.override {
        fetchzip = args: prev.fetchzip (args // {
          url = builtins.replaceStrings
            [ "https://download-cdn.jetbrains.com/" ]
            [ "https://download.jetbrains.com/" ]
            args.url;
        });
      }).overrideAttrs (old: {
        buildInputs = (old.buildInputs or []) ++ [ prev.makeWrapper ];
        postInstall = old.postInstall or "" + ''
          wrapProgram "$out/bin/jetbrains-toolbox" \
            --add-flags "--graphics-api software"
        '';
      });

      # TEMPORARY: the vendor deletes old Devin Desktop tarballs, so nixpkgs'
      # pinned 3.11.238 (and trunk's 3.12.59) now 404 and the fetch fails.
      # Pinned to the current release from the update API that nixpkgs' own
      # update script reads (windsurf-stable.codeium.com/api/update/linux-x64/
      # stable/latest); sha256 is the API's sha256hash, checked against the
      # download. nixpkgs master builds a vscode-1.141.2 Devin with the same
      # buildVscode and package.nix as ours, so a src/version swap is enough.
      # Drop once nixpkgs ships a version whose tarball still exists.
      devin-desktop = prev.devin-desktop.overrideAttrs (old: {
        version = "3.15.14";
        src = prev.fetchurl {
          url = "https://windsurf-stable.codeiumdata.com/linux-x64/stable/cfa79668e1a5e000e036cea74fc23449b0aedec3-c16c32bf7d9d42345cd0c798c527a68e/Devin-linux-x64-3.15.14.tar.gz";
          sha256 = "6cd616eae9890237d2b77d0d410fc6f83151eacce0c862bfb707e2c5d9eac703";
        };
        passthru = old.passthru // { vscodeVersion = "1.141.2"; };
      });

      ranger = prev.ranger.overrideAttrs (old: {
        imagePreviewSupport = true;
      });

      weechat = prev.weechat.override {
        configure = { availablePlugins, ... }: {
          scripts = with prev.weechatScripts; [];
        };
      };
    })
  ];
}
