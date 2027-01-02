{ config, lib, pkgs, ... }:
let
  userParams = config.hostParams.user;
  cfg = config.nixcfg.programs.flatpak;
  hasNvidia = config.hardware.nvidia.modesetting.enable or false;

  mkGamescopeScript = import ../../../lib/mkGamescopeScript.nix { inherit pkgs lib config; };

  steam-gamescope-flatpak = mkGamescopeScript {
    name = "steam-gamescope-flatpak";
    innerCommand = "flatpak run com.valvesoftware.Steam -tenfoot -steamos3 -pipewire-dmabuf";
    # Remove stale theme symlinks in Flatpak persistent storage that conflict
    # with bwrap when home-manager nix store paths change after rebuilds
    preCommands = ''
      rm -rf "$HOME/.var/app/com.valvesoftware.Steam/.themes" 2>/dev/null
      rm -rf "$HOME/.var/app/com.valvesoftware.Steam/.icons" 2>/dev/null
    '';
  };

  # Shell snippet: find_tool, for things installed in any Steam library. Needs $sandbox.
  findSteamTool = ''
    # Library paths as Steam sees them in the sandbox. The main library (~/.local/share/Steam)
    # and extra drives are granted at the same path, so they also resolve on the host.
    mapfile -t libraries < <(
      for vdf in "$HOME/.local/share/Steam/steamapps/libraryfolders.vdf" \
                 "$sandbox/.local/share/Steam/steamapps/libraryfolders.vdf"; do
        [ -f "$vdf" ] && ${pkgs.gnused}/bin/sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$vdf"
      done
    )

    # Prints steamapps/common/<dir> of the first library that has steamapps/common/<dir>/<file>.
    find_tool() {
      local library
      for library in "''${libraries[@]}"; do
        if [ -e "$library/steamapps/common/$1/$2" ]; then
          echo "$library/steamapps/common/$1"
          return
        fi
      done
    }
  '';

  # Links SteamVR needs that point into Steam libraries. Steam decides at runtime which library
  # holds each tool (and moves them), so Nix can't hold the targets; this finds them and keeps
  # the links current.
  #
  # 1. OpenXR runtime, like SteamVR's own "Set as default" button. OpenXR games (Beat Saber...)
  #    find the runtime through $XDG_CONFIG_HOME/openxr/1/active_runtime.json (64-bit) and
  #    active_runtime.i686.json (32-bit). SteamVR's default-runtime check looks at both, against
  #    its steamxr_linux{64,32}.json. Without them: "OpenXR Runtime was not found". The Flathub
  #    wrapper makes $XDG_CONFIG_HOME (…/config) a symlink to …/.config
  #    (FLATPAK_STEAM_UPDATE_SYMLINKS); writing to .config also works before Steam's first run.
  # 2. SteamVR Home's launcher (steamtours.sh) relaunches itself through
  #    ~/.steam/bin/steam-runtime/run.sh. With the steamrt64 client ~/.steam/bin leads to
  #    Steam/steamrt32, which has no steam-runtime, so Home relaunches several times a second and
  #    every game launch waits behind it. SteamVR's other scripts use the Legacy Steam Runtime tool
  #    instead; link that where Home looks (ValveSoftware/SteamVR-for-Linux#899).
  steamvr-runtime-links = pkgs.writeShellScript "steamvr-runtime-links" ''
    sandbox="$HOME/.var/app/com.valvesoftware.Steam"

    ${findSteamTool}
    link() {
      if [ "$(readlink "$1")" != "$2" ]; then
        ln -sfn "$2" "$1"
        echo "$1 -> $2"
      fi
    }

    steamvr="$(find_tool SteamVR steamxr_linux64.json)"
    if [ -n "$steamvr" ]; then
      mkdir -p "$sandbox/.config/openxr/1"
      link "$sandbox/.config/openxr/1/active_runtime.json" "$steamvr/steamxr_linux64.json"
      if [ -f "$steamvr/steamxr_linux32.json" ]; then
        link "$sandbox/.config/openxr/1/active_runtime.i686.json" "$steamvr/steamxr_linux32.json"
      fi
    fi

    # ~/.steam/bin -> ~/.steam/bin32 in the sandbox's home; bin32 is an absolute link into the
    # granted ~/.local/share/Steam. Only fill in a missing (or dangling) steam-runtime: the old
    # client layout (ubuntu12_32) ships a real one.
    legacy="$(find_tool LegacySteamRuntime steam-runtime/run.sh)"
    bin32="$(readlink "$sandbox/.steam/bin32")"
    if [ -n "$legacy" ] && [ -d "$bin32" ] && [ ! -e "$bin32/steam-runtime" ]; then
      link "$bin32/steam-runtime" "$legacy/steam-runtime"
    fi
  '';

  # The Steam overlay has two halves that must come from the same client build:
  # gameoverlayrenderer.so, which Steam preloads into games from its client directory, and
  # steamoverlayvulkanlayer.so, which the Vulkan loader finds through the implicit-layer
  # manifests Steam writes to ~/.local/share/vulkan/implicit_layer.d in the sandbox. Steam writes
  # those manifests only when they're missing, so after the client moved from ubuntu12_{32,64} to
  # steamrt{32,64} they kept loading the old layer, and native Vulkan games crash in the overlay
  # at startup (The Talos Principle; ValveSoftware/steam-for-linux#13921). This points each
  # manifest at the directory steam.sh runs the client from: steamrt64, unless
  # .steam-disable-steamrt64-client exists. library_path is the sandbox's path into the granted
  # ~/.local/share/Steam, which is the same on the host.
  steam-vulkan-layers = pkgs.writeShellScript "steam-vulkan-layers" ''
    PATH=${lib.makeBinPath [ pkgs.jq pkgs.coreutils ]}
    shopt -s nullglob
    for manifest in "$HOME/.var/app/com.valvesoftware.Steam/.local/share/vulkan/implicit_layer.d"/steam*.json; do
      lib="$(jq -r '.layer.library_path // empty' "$manifest")" || continue
      dir="$(dirname "$lib")"
      root="$(dirname "$dir")"
      case "$(basename "$dir")" in
        ubuntu12_32 | steamrt32) bits=32 ;;
        ubuntu12_64 | steamrt64) bits=64 ;;
        *) continue ;;
      esac
      if [ -e "$root/.steam-disable-steamrt64-client" ] || [ ! -x "$root/steamrt64/steam" ]; then
        want="$root/ubuntu12_$bits/$(basename "$lib")"
      else
        want="$root/steamrt$bits/$(basename "$lib")"
      fi
      if [ "$lib" != "$want" ] && [ -e "$want" ]; then
        jq --tab --arg p "$want" '.layer.library_path = $p' "$manifest" > "$manifest.tmp" \
          && mv "$manifest.tmp" "$manifest" \
          && echo "$manifest: $lib -> $want"
      fi
    done
  '';

  # Applies steamCompatTools to Steam's config. Steam keeps config.vdf in memory and overwrites it,
  # so wait for the running client to exit. Only for that one: when Steam restarts, the new client is
  # up before the old one is gone, but doesn't read the file until about a second later. If it does
  # win that race it writes the file back, which starts this service again for the next exit.
  steam-compat-tools = pkgs.writeShellScript "steam-compat-tools" ''
    config="$HOME/.local/share/Steam/config/config.vdf"
    ${pkgs.procps}/bin/pidwait -x steam || true
    [ -f "$config" ] || exit 0
    exec ${pkgs.python3}/bin/python3 ${./steam-compat-tools.py} "$config" \
      ${lib.escapeShellArg (builtins.toJSON cfg.steamCompatTools)}
  '';

  # Since 2026-12-28 the Valve Index on msi-linux comes up at boot with its USB side working but
  # without giving the GPU its EDID. The NVIDIA driver then makes one up (vendor NVD, product 0), the
  # compositor has no headset to lease to SteamVR, and games run with a black headset (error 496).
  # The same happens when the PC wakes from sleep. Re-probing the connector doesn't help; rebooting
  # the headset does, in a few seconds. Right after waking, one reboot isn't always enough, so it
  # gets two per login or wake-up, and a headset that never recovers isn't rebooted over and over.
  steamvr-wake-index = pkgs.writeShellScript "steamvr-wake-index" ''
    sandbox="$HOME/.var/app/com.valvesoftware.Steam"
    drm="''${DRM_ROOT:-/sys/class/drm}"
    hidraw="''${HIDRAW_ROOT:-/sys/class/hidraw}"

    ${findSteamTool}

    index_serial() {
      ${pkgs.gnugrep}/bin/grep -lsi '^HID_ID=0003:000028DE:00002300$' "$hidraw"/*/device/uevent \
        | head -n1 | xargs -r ${pkgs.gnused}/bin/sed -n 's/^HID_UNIQ=//p'
    }

    has_index_display() {
      ${pkgs.gnugrep}/bin/grep -qsa 'Index HMD' "$drm"/card*-DP-*/edid
    }

    # A DisplayPort with something attached that hasn't identified itself.
    has_unknown_display() {
      local port id
      for port in "$drm"/card*-DP-*; do
        [ "$(cat "$port/status" 2>/dev/null)" = connected ] || continue
        id="$(${pkgs.coreutils}/bin/od -An -tx1 -j8 -N4 "$port/edid" 2>/dev/null | tr -d ' ')"
        case "$id" in "" | 3ac40000) return 0 ;; esac
      done
      return 1
    }

    serial="$(index_serial)"
    [ -n "$serial" ] || exit 0
    ! has_index_display && has_unknown_display || exit 0
    if ${pkgs.procps}/bin/pgrep -x vrserver > /dev/null; then
      echo "The Index has no display, but SteamVR is running: not rebooting the headset"
      exit 0
    fi

    steamvr="$(find_tool SteamVR tools/lighthouse/bin/linux64/lighthouse_console)"
    if [ -z "$steamvr" ]; then
      echo "The Index has no display, and SteamVR's lighthouse_console isn't installed"
      exit 0
    fi

    for attempt in 1 2; do
      if ${pkgs.procps}/bin/pgrep -x vrserver > /dev/null; then
        echo "SteamVR has started: not rebooting the headset again"
        exit 0
      fi
      echo "The Index has no display: rebooting the headset (attempt $attempt)"
      printf 'serial %s\nsleep 1000\n%s\nsleep 1000\nquit\n' "$serial" "''${INDEX_COMMAND:-reboot}" \
        | LD_LIBRARY_PATH="$steamvr/bin/linux64" ${pkgs.coreutils}/bin/timeout 20 \
          "$steamvr/tools/lighthouse/bin/linux64/lighthouse_console"

      for _ in {1..15}; do
        if has_index_display; then
          echo "The Index's display is back"
          exit 0
        fi
        sleep 1
      done
    done
    echo "The Index still has no display after two reboots"
    exit 1
  '';

  # Beat Saber opens fullscreen like every Steam game here, then seconds later makes its view on the
  # desktop a 1280x720 window, because its settings.ini says so. Corrected at login; the game reads the
  # file when it starts.
  beat-saber-fullscreen = pkgs.writeShellScript "beat-saber-fullscreen" ''
    sandbox="$HOME/.var/app/com.valvesoftware.Steam"

    ${findSteamTool}

    for library in "''${libraries[@]}"; do
      settings="$library/steamapps/compatdata/620980/pfx/drive_c/users/steamuser/AppData/LocalLow/Hyperbolic Magnetism/Beat Saber/settings.ini"
      if ${pkgs.gnugrep}/bin/grep -qs '^window\.fullscreen=false' "$settings"; then
        # Only the value changes, so the file's CRLF line endings stay.
        ${pkgs.gnused}/bin/sed -i \
          -e 's/^window\.fullscreen=false/window.fullscreen=true/' \
          -e 's/^window\.resolution\.x=1280/window.resolution.x=1920/' \
          -e 's/^window\.resolution\.y=720/window.resolution.y=1080/' \
          "$settings"
        echo "Set fullscreen in $settings"
      fi
    done
  '';

  # SteamVR moves the default audio output to the headset only when its lighthouse driver finds
  # the headset's audio through udev as a USB device. The Index's speakers are DisplayPort audio on
  # the GPU, so that never matches, and game audio stays on the desktop output (TV/receiver).
  # PipeWire knows which port the headset is on, so this does the switch itself: while SteamVR's
  # compositor runs, the headset sink is the default; afterwards the previous default comes back,
  # unless another output was picked by hand in the meantime. The sink's description can't be used
  # to find it: it only gets "[Index HMD]" if the headset was there when the sink was created, and
  # one that is rebooted at login (steamvr-wake-index) comes up after that.
  steamvr-hmd-audio = pkgs.writeShellScript "steamvr-hmd-audio" ''
    PATH=${lib.makeBinPath [ pkgs.pulseaudio pkgs.pipewire pkgs.gawk pkgs.gnugrep pkgs.coreutils ]}

    hmd_sink() {
      # Find the port the headset is on, then the sink playing to that port.
      { pactl list cards; pactl list sinks; } | awk '
        /^Card #/ { in_sinks = 0 }
        /^Sink #/ { in_sinks = 1 }
        /^\tName:/ { name = $2; id = $2; sub(/^alsa_(card|output)\./, "", id) }
        !in_sinks && /^\t\t[^\t ]+: .*\(type: / { port = $1; sub(/:$/, "", port) }
        !in_sinks && /device\.product\.name = "Index HMD"/ && port { card = id; hmd = port }
        in_sinks && /^\tActive Port:/ && hmd && $3 == hmd && index(id, card ".") == 1 { print name; exit }
      '
    }
    configured_sink() {
      pw-metadata -n default 0 default.configured.audio.sink 2>/dev/null \
        | grep -o '"name": *"[^"]*"' | cut -d'"' -f4
    }

    # vrcompositor listens on the abstract socket @/steamvr/VR_CompositorPipe_<vrserver pid>.
    # Reading /proc/net/unix is nearly free; a pgrep every 2 s costs ~1% of a core around the clock.
    compositor_running() {
      grep -q '@/steamvr/VR_CompositorPipe_' /proc/net/unix
    }

    # Don't touch the headset's audio right away. On 2026-12-28 the switch landed 0.4 s after
    # SteamVR took the display, the headset dropped off DisplayPort a second later, and SteamVR
    # failed with -203. Switching 11 minutes into a session was fine. So wait for the sink to have
    # been there for five checks (~10 s) after the compositor starts.
    mirror=${lib.boolToString cfg.steamvrAudioMirror}
    in_vr= saved= switched= seen=0 mirrored=
    while sleep 2; do
      if compositor_running; then
        if [ -z "$in_vr" ] && sink="$(hmd_sink)" && [ -n "$sink" ]; then
          seen=$((seen + 1))
        else
          seen=0
        fi
        if [ -z "$in_vr" ] && [ "$seen" -ge 5 ]; then
          in_vr=1
          saved="$(configured_sink)"
          if [ "$saved" != "$sink" ] && pactl set-default-sink "$sink"; then
            switched="$sink"
            echo "SteamVR running: default sink $saved -> $sink"
            if [ "$mirror" = true ] && [ -n "$saved" ]; then
              # Link the headset sink's monitor straight to the previous default's inputs. Plain
              # port links add no buffering, and unlike a loopback stream EasyEffects (which grabs
              # every output stream) can't pull the copy through its filter chain.
              for ch in FL FR; do pw-link "$sink:monitor_$ch" "$saved:playback_$ch"; done
              mirrored="$saved"
              echo "Mirroring headset audio to $saved"
            fi
          fi
        fi
      else
        if [ -n "$mirrored" ]; then
          for ch in FL FR; do pw-link -d "$switched:monitor_$ch" "$mirrored:playback_$ch"; done
          mirrored=
        fi
        if [ -n "$switched" ] && [ -n "$saved" ] && [ "$(configured_sink)" = "$switched" ]; then
          pactl set-default-sink "$saved" && echo "SteamVR exited: default sink back to $saved"
        fi
        in_vr= saved= switched= seen=0
      fi
    done
  '';

  flatpak-sync-nvidia-gl = pkgs.writeShellScript "flatpak-sync-nvidia-gl" ''
    # Get host NVIDIA driver version
    DRIVER_VERSION=$(cat /sys/module/nvidia/version 2>/dev/null || true)
    if [ -z "$DRIVER_VERSION" ]; then
      echo "No NVIDIA driver detected, skipping GL runtime sync"
      exit 0
    fi

    # Convert 595.58.03 -> nvidia-595-58-03
    FLATPAK_VERSION="nvidia-''${DRIVER_VERSION//./-}"
    GL_RUNTIME="org.freedesktop.Platform.GL.$FLATPAK_VERSION"
    GL32_RUNTIME="org.freedesktop.Platform.GL32.$FLATPAK_VERSION"

    echo "Host NVIDIA driver: $DRIVER_VERSION"
    echo "Required flatpak GL runtime: $FLATPAK_VERSION"

    # Install matching runtimes if not present
    for RUNTIME in "$GL_RUNTIME" "$GL32_RUNTIME"; do
      if ! ${pkgs.flatpak}/bin/flatpak info "$RUNTIME" &>/dev/null; then
        echo "Installing $RUNTIME..."
        ${pkgs.flatpak}/bin/flatpak install -y --noninteractive flathub "$RUNTIME" || \
          echo "Warning: failed to install $RUNTIME (may not be available yet)"
      else
        echo "$RUNTIME already installed"
      fi
    done

    # Remove old NVIDIA GL runtimes that don't match
    ${pkgs.flatpak}/bin/flatpak list --runtime --columns=application | grep 'org.freedesktop.Platform.GL' | grep nvidia | while read -r OLD; do
      if [ "$OLD" != "$GL_RUNTIME" ] && [ "$OLD" != "$GL32_RUNTIME" ]; then
        echo "Removing old runtime: $OLD"
        ${pkgs.flatpak}/bin/flatpak uninstall -y --noninteractive "$OLD" 2>/dev/null || true
      fi
    done
  '';
in {
  options.nixcfg.programs.flatpak = {
    enable = lib.mkEnableOption "Flatpak with Steam and SteamVR support";
    steamvrAudioMirror = lib.mkEnableOption ''
      copying the VR headset's audio to the desktop's previous default output (TV, speakers)
      while SteamVR runs, so people watching can hear. The copy has whatever delay that output
      chain adds (TV, receiver), and the player hears it too through the open-ear speakers'';
    steamCompatTools = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = ''
        Steam app IDs whose default is broken, and the compatibility tool to give them. Only fills
        in games with no tool chosen in Steam. "proton-stable" is Valve's current stable Proton.'';
      default = {
        # LIMBO: Valve recommends the native runtime, so Steam doesn't use Proton, but the store
        # doesn't list Linux, so Steam installs the Windows files and runs limbo.exe directly
        # ("cannot execute binary file").
        "48000" = "proton-stable";
        # Epistory: the Linux build is an older one (Unity 5) that crashes while loading. The
        # Windows build is newer (Unity 2021) and works.
        "398850" = "proton-stable";
        # Portal: the Linux build crashes in its renderer when a level loads, since Valve's update of
        # May 2025 (ValveSoftware/Source-1-Games#7278).
        "400" = "proton-stable";
      };
    };
  };
  config = lib.mkIf cfg.enable {
    services.flatpak = {
      enable = true;
      packages = [
        "com.valvesoftware.Steam"
        "com.github.Matoking.protontricks"
        "net.davidotek.pupgui2"
        "com.tencent.WeChat"
      ];
      remotes = [
        { name = "flathub"; location = "https://dl.flathub.org/repo/flathub.flatpakrepo"; }
      ];
      overrides = {
        "com.valvesoftware.Steam" = {
          Context = {
            filesystems = [
              "~/.local/share/Steam"
              "~/.themes:ro"
              "~/.icons:ro"
              "~/.local/bin:ro"
              "/nix/store:ro"
              # The containerized (steamrt64) client refuses every new library folder ("not a
              # supported location") unless the host root is visible at /run/host/root.
              # flathub/com.valvesoftware.Steam#1592
              "host-root:ro"
            ];
          };
          # Big Picture's network indicator queries NetworkManager over the system bus. The
          # Flathub manifest only allows UPower/UDisks2, so without this it shows "no network"
          # (crossed-out Wi-Fi) even while the client is logged in.
          "System Bus Policy" = {
            "org.freedesktop.NetworkManager" = "talk";
          };
          Environment = {
            FLATPAK_STEAM_XDG_DIRS_PREFIX = "~";
            FLATPAK_STEAM_UPDATE_SYMLINKS = "1";
            QT_QPA_PLATFORM = "xcb";
            STEAM_FORCE_DESKTOPUI_SCALING = "2.0";
            STEAM_DISABLE_BROWSER_SANDBOX_FOR_CEF_SUBPROCESSES = "1";
            STEAM_EXTRA_COMPAT_TOOLS_PATHS = "${pkgs.proton-ge-bin.steamcompattool}";
            PATH = "/app/bin:/app/utils/bin:/usr/bin:/home/${userParams.username}/.local/bin";
            # Since 2.41 glibc refuses to dlopen() libraries marked as needing an executable stack
            # ("cannot enable executable stack as shared object requires"). Old native games ship
            # some, mostly FMOD: Superliminal and Epistory lose their sound.
            # 2 allows them again, as glibc did before.
            GLIBC_TUNABLES = "glibc.rtld.execstack=2";
          } // lib.optionalAttrs hasNvidia {
            __NV_PRIME_RENDER_OFFLOAD = "1";
            __NV_PRIME_RENDER_OFFLOAD_PROVIDER = "NVIDIA-G0";
            # Was previously cleared to work around CEF GPU crash (flathub #1198),
            # but empty causes Steam to fall back to mesa/zink which fails entirely.
            # -cef-force-gpu flag handles CEF GPU rendering separately.
            __GLX_VENDOR_LIBRARY_NAME = "nvidia";
            __VK_LAYER_NV_optimus = "";
            # The driver caps each game's shader cache at 1 GiB and prunes it even with the
            # __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1 Steam sets, so big games (UE5: Black Myth
            # Wukong filled exactly 1 GiB on its first run) recompile shaders on every launch
            # (ValveSoftware/steam-for-linux#11392). Steam doesn't set a size; games inherit this.
            __GL_SHADER_DISK_CACHE_SIZE = "10737418240";
          };
        };
      };
    };

    hardware.steam-hardware.enable = true;

    environment.systemPackages = with pkgs; [
      gamescope
      steam-gamescope-flatpak
    ];

    home-manager.users.${userParams.username} = { lib, ... }: {
      xdg.desktopEntries.steam-gamescope-flatpak = {
        name = "Steam (Gamescope)";
        exec = "steam-gamescope-flatpak";
        terminal = false;
        type = "Application";
        icon = "steam";
      };

      # Place steamos-session-select inside ~/.local/bin so the Flatpak sandbox
      # can find it when Steam's "Switch to Desktop" falls back to the legacy
      # path: PATH="${SYSTEM_PATH-${PATH}}" steamos-session-select <session>
      # Kills Steam from within the sandbox; gamescope exits when its child dies.
      # Written as a real file (not symlink) because home-manager symlinks
      # point to the nix store which isn't accessible inside the Flatpak sandbox.
      home.activation.steamos-session-select = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        mkdir -p "$HOME/.local/bin"
        cat > "$HOME/.local/bin/steamos-session-select" << 'SCRIPT'
#!/bin/sh
kill $(pidof steam) 2>/dev/null
touch "$HOME/.local/share/Steam/.gamescope-exit"
SCRIPT
        chmod +x "$HOME/.local/bin/steamos-session-select"
      '';

      # Run at login, and again whenever Steam rewrites libraryfolders.vdf (a tool installed,
      # moved or uninstalled). A path that doesn't exist yet is watched through its parent.
      systemd.user.services.steamvr-runtime-links = {
        Unit.Description = "Keep SteamVR's OpenXR runtime and Legacy Steam Runtime links current";
        Service = {
          Type = "oneshot";
          ExecStart = "${steamvr-runtime-links}";
        };
        Install.WantedBy = [ "default.target" ];
      };
      # Run at login, and again whenever Steam writes its config (including its first run).
      systemd.user.services.steam-compat-tools = {
        Unit.Description = "Give Steam games with a broken default a compatibility tool";
        Service.ExecStart = "${steam-compat-tools}";
        Install.WantedBy = [ "default.target" ];
      };
      systemd.user.paths.steam-compat-tools = {
        Unit.Description = "Watch Steam's config";
        Path.PathChanged = "%h/.local/share/Steam/config/config.vdf";
        Install.WantedBy = [ "default.target" ];
      };
      systemd.user.services.steamvr-hmd-audio = {
        Unit = {
          Description = "Use the VR headset as the default audio output while SteamVR runs";
          After = [ "pipewire-pulse.service" "wireplumber.service" ];
        };
        Service = {
          ExecStart = "${steamvr-hmd-audio}";
          Restart = "on-failure";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
      systemd.user.services.steamvr-wake-index = {
        Unit.Description = "Reboot a Valve Index that came up without its display";
        Service = {
          Type = "oneshot";
          ExecStart = "${steamvr-wake-index}";
        };
        Install.WantedBy = [ "graphical-session.target" ];
      };
      systemd.user.services.beat-saber-fullscreen = {
        Unit.Description = "Make Beat Saber's desktop view fullscreen";
        Service = {
          Type = "oneshot";
          ExecStart = "${beat-saber-fullscreen}";
        };
        Install.WantedBy = [ "default.target" ];
      };
      # Run at login, and again when a game gets its Wine prefix on its first launch.
      systemd.user.services.rpg-maker-fullscreen = {
        Unit.Description = "Make RPG Maker VX Ace games start fullscreen";
        Service = {
          ExecStart = "${pkgs.python3}/bin/python3 ${./rpg-maker-fullscreen.py} %h/.local/share/Steam %h/.var/app/com.valvesoftware.Steam/.local/share/Steam";
        };
        Install.WantedBy = [ "default.target" ];
      };
      systemd.user.paths.rpg-maker-fullscreen = {
        Unit.Description = "Watch for new Wine prefixes of Steam games";
        Path.PathChanged = "%h/.local/share/Steam/steamapps/compatdata";
        Install.WantedBy = [ "default.target" ];
      };
      systemd.user.paths.steamvr-runtime-links = {
        Unit.Description = "Watch Steam library folders for SteamVR and the Legacy Steam Runtime";
        Path.PathChanged = [
          "%h/.local/share/Steam/steamapps/libraryfolders.vdf"
          "%h/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/libraryfolders.vdf"
        ];
        Install.WantedBy = [ "default.target" ];
      };

      # Run at login, when Steam writes a layer manifest, and when the client it runs changes.
      systemd.user.services.steam-vulkan-layers = {
        Unit.Description = "Point Steam's Vulkan layer manifests at the client Steam runs";
        Service = {
          Type = "oneshot";
          ExecStart = "${steam-vulkan-layers}";
        };
        Install.WantedBy = [ "default.target" ];
      };
      systemd.user.paths.steam-vulkan-layers = {
        Unit.Description = "Watch Steam's Vulkan layer manifests and client directory";
        Path.PathChanged = [
          "%h/.var/app/com.valvesoftware.Steam/.local/share/vulkan/implicit_layer.d"
          "%h/.local/share/Steam/steamrt64/steam"
          "%h/.local/share/Steam/.steam-disable-steamrt64-client"
        ];
        Install.WantedBy = [ "default.target" ];
      };
    };

    xdg.portal = {
      enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      config.common.default = "gtk";
    };

    # Sync flatpak NVIDIA GL runtime with host driver version
    systemd.services.flatpak-sync-nvidia-gl = lib.mkIf hasNvidia {
      description = "Sync flatpak NVIDIA GL runtime with host driver";
      after = [ "flatpak-managed-install.service" "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "graphical.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = "${flatpak-sync-nvidia-gl}";
    };

    # Native Steam creates some files as read-only; the Flatpak wrapper
    # uses set -e and dies on the first failed cp/write.
    systemd.services.steam-fix-flatpak-perms = {
      description = "Make Steam data directory writable for Flatpak";
      after = [ "local-fs.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        for user_home in /home/*; do
          STEAM_DIR="$user_home/.local/share/Steam"
          if [ -d "$STEAM_DIR" ]; then
            ${pkgs.findutils}/bin/find "$STEAM_DIR" -maxdepth 1 ! -perm -u+w -exec chmod u+w {} +
            echo "Fixed permissions in $STEAM_DIR"
          fi
        done
      '';
    };

    # The Index's USB hubs (the link box, 28de:2613, and what hangs off it) woke the PC seconds
    # after it went to sleep. Mice and keyboards can still wake it.
    services.udev.extraRules = ''
      ACTION=="add|change", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTRS{idVendor}=="28de", ATTRS{idProduct}=="2613", TEST=="power/wakeup", ATTR{power/wakeup}="disabled"
    '';

    # Waking from sleep loses the Index's display like booting does. Started a few seconds later,
    # when the displays have settled; does nothing when there is no Index or it is fine.
    powerManagement.resumeCommands = ''
      ${pkgs.systemd}/bin/systemd-run --quiet --collect --on-active=5 --timer-property=AccuracySec=1s \
        ${pkgs.systemd}/bin/systemctl --user --machine=${userParams.username}@.host \
        start --no-block steamvr-wake-index.service || true
    '';

    # SteamVR Flatpak fix
    systemd.services.steamvr-flatpak-fix = {
      description = "Fix SteamVR for Flatpak (setcap + patch vrsetup.sh)";
      after = [ "flatpak-managed-install.service" ];
      wants = [ "flatpak-managed-install.service" ];
      wantedBy = [ "graphical.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = with pkgs; [ libcap gnused ];
      script = ''
        for user_home in /home/*; do
          for STEAMVR_DIR in \
            "$user_home/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/SteamVR" \
            "$user_home/.local/share/Steam/steamapps/common/SteamVR"; do

            LAUNCHER="$STEAMVR_DIR/bin/linux64/vrcompositor-launcher"
            SETUP_SCRIPT="$STEAMVR_DIR/bin/vrsetup.sh"

            if [ -f "$LAUNCHER" ]; then
              setcap CAP_SYS_NICE=eip "$LAUNCHER" && \
                echo "Set CAP_SYS_NICE on $LAUNCHER"
            fi

            if [ -f "$SETUP_SCRIPT" ]; then
              sed -i '/# NIXOS_PATCHED: skip capability check/{N;d}' "$SETUP_SCRIPT"
              sed -i '/^function SteamVRLauncherSetup()/{n;a\    # NIXOS_PATCHED: skip capability check - capability set by systemd service\n    return 0
}' "$SETUP_SCRIPT"
              echo "Patched $SETUP_SCRIPT to skip capability check"
            fi
          done
        done
      '';
    };
  };
}
