{ broken, config, lib, pkgs, ... }:

let
  userParams = config.hostParams.user;

  kvantummanager = pkgs.writeShellScriptBin "kvantummanager" ''
    ${pkgs.kdePackages.qtstyleplugin-kvantum}/bin/kvantummanager $@
  '';
  kvantumpreview = pkgs.writeShellScriptBin "kvantumpreview" ''
    ${pkgs.kdePackages.qtstyleplugin-kvantum}/bin/kvantumpreview $@
  '';
in
{
  imports = [
    ../desktop/vdhcoapp
    ../desktop/vlc-wayland
    ../../overlays/igv-scaled.nix
    ../../overlays/blender-with-nvidia-offload.nix
    ../desktop/bambu-studio-appimage
  ];

  environment.sessionVariables = {
    # ---------------------------------------------------------------------------
    # IME
    # ---------------------------------------------------------------------------
    # XMODIFIERS = "@im=ibus";
    # GTK_IM_MODULE = "ibus";
    # QT_IM_MODULE = "ibus";
    # SDL_IM_MODULE = "ibus";
    # INPUT_METHOD = "ibus";
    # XIM_SERVERS = "ibus";
    # GLFW_IM_MODULE = "ibus";

    GLFW_IM_MODULE = "fcitx";
    ## Both GTK_IM_MODULE and QT_IM_MODULE interfere with the Wayland input
    ## method frontend. Leave them unset so GTK/Qt apps use the Wayland
    ## text-input protocol directly (see i18n.inputMethod.fcitx5.waylandFrontend).
    # GTK_IM_MODULE = "fcitx";
    # QT_IM_MODULE = "fcitx";
    INPUT_METHOD = "fcitx";
    XMODIFIERS = "@im=fcitx";
    IMSETTINGS_MODULE = "fcitx";
    SDL_IM_MODULE = "fcitx";
    XIM_SERVERS = "fcitx";
    XIM = "fcitx";
    XIM_PROGRAM = "fcitx";
  };

  ### DON'T USE THIS - USE HOME MANAGER CONFIG INSTEAD
  # # i18n.inputMethod.enabled = "ibus";
  # # i18n.inputMethod.ibus.engines = with pkgs.ibus-engines; [ libpinyin ];
  # i18n = {
  #   defaultLocale = "en_US.UTF-8";
  #   inputMethod = {
  #     # enabled = "ibus";
  #     # ibus = { engines = with pkgs.ibus-engines; [ libpinyin rime ]; };
  #     enabled = "fcitx5";
  #     fcitx5.addons = with pkgs; [
  #       qt6Packages.fcitx5-configtool
  #       qt6Packages.fcitx5-chinese-addons
  #       fcitx5-gtk
  #       fcitx5-nord
  #       fcitx5-rime
  #       libsForQt5.fcitx5-qt
  #       qt6Packages.fcitx5-qt
  #       rime-data
  #     ];
  #   };
  # };

  # For xdg-desktop-portal-wlr
  # GTK apps will hang for 30 seconds at start of sway and render strangely without this
  services.dbus = {
    enable = true;
  };

  services.gnome.gnome-keyring.enable = true;

  # ── Firefox profile + cache: no CoW, no compression ────────────────
  # /home mounts compress=zstd:1, so every Firefox SQLite database is both
  # copy-on-write AND compressed.  SQLite in WAL mode fsync()s on every
  # checkpoint, and on CoW+compressed extents that fsync is enormously
  # expensive.  Measured on antikythera 2026-10-02 while streaming:
  #
  #   sqldb:cookies.sqlite thread   74% of a core, 9h CPU in 18h uptime
  #   firefox parent                159% total
  #   btrfs-transaction             29-60% of a core
  #   sustained writes              ~14.6 MB/s
  #
  # 10/10 gdb stack samples of that thread were in
  #   fsync -> unixSync -> sqlite3WalCheckpoint / pagerWalFrames
  # and strace of the parent showed where the bytes go:
  #   36.6 MB/10s  cookies.sqlite-wal      <- the actual driver
  #    7.0 MB/10s  cookies.sqlite
  #    0.3 MB/10s  cache2 entries          <- video cache is irrelevant
  # So this is a cookie write storm from tracker-heavy sites, NOT video.
  #
  # Be honest about what this rule buys: a controlled A/B (1500 cookie-sized
  # WAL commits, CoW+zstd vs NODATACOW) measured 11.5 MB vs 8.9 MB to the
  # block layer — about 23% less write traffic, and checkpoint latency
  # 1.5ms vs 0.8ms.  Worth having, but it is NOT the fix; it only trims a
  # storm whose source is the cookie write rate itself.  Do not expect this
  # alone to resolve the stalls.
  #
  # +C (NODATACOW) implies no compression and no checksums.  That is the
  # standard configuration for databases on btrfs, and the usual trade for
  # a browser profile.  NOTE: it only applies to files created AFTER it is
  # set — existing databases must be recreated (copy away, delete, copy
  # back) with Firefox closed, or they keep their current extents.
  systemd.tmpfiles.rules = [
    "d /home/${userParams.username}/.mozilla/firefox 0700 ${userParams.username} users -"
    "h /home/${userParams.username}/.mozilla/firefox - - - - +C"
    "d /home/${userParams.username}/.cache/mozilla 0700 ${userParams.username} users -"
    "h /home/${userParams.username}/.cache/mozilla - - - - +C"
  ];

  # Firefox — use "System theme — auto" to follow portal dark/light preference
  programs.firefox = {
    enable = true;
    policies = {
      Preferences = {
        "extensions.activeThemeID" = {
          Value = "default-theme@mozilla.org";
          Status = "default";
        };

        # ── Hardware video decode (VAAPI) on Wayland ───────────────────
        # Firefox's gfxInfo blocklist marks the AMD Phoenix iGPU (MESA
        # device 0x1900) as FEATURE_FAILURE_BROKEN_DRIVER and blocks
        # DMABUF_SURFACE_EXPORT, which gates the entire VAAPI path.
        # Without an override Firefox falls back to software decode on
        # every stream — which pegs the CPU and triggers thermal throttling
        # on Phoenix laptops (the chronic "becomes laggy every few minutes"
        # issue).
        #
        # NOTE (2026-10-02): two corrections to the claim above.
        #  1. These prefs do NOT clear DMABUF_SURFACE_EXPORT.  about:support's
        #     decision log shows X11_EGL / DMABUF / HARDWARE_VIDEO_DECODING as
        #     "user force_enabled" while DMABUF_SURFACE_EXPORT stays
        #     "env blocked / FEATURE_FAILURE_BROKEN_DRIVER".  Only
        #     gfx.blacklist.dmabuf.surface-export = 1 clears that row.
        #  2. That block is nonetheless NOT fatal: VAAPI decode works anyway.
        #     Verified by the RDD decoder process having libgallium (the real
        #     name behind radeonsi_drv_video.so) mapped, and by the main
        #     instance's RDD using only ~4 min CPU across 2d18h of use.
        #     So do not "fix" DMABUF_SURFACE_EXPORT without first proving
        #     hardware decode is actually broken.
        #  3. gfx.x11-egl.force-enabled is an X11 pref, inert under
        #     MOZ_ENABLE_WAYLAND=1; kept only for non-Wayland fallback.
        #
        # Locked so the prefs survive about:config changes; remove when
        # Firefox's gfxInfo correctly recognises Phoenix iGPUs.
        "gfx.x11-egl.force-enabled" = {
          Value = true;
          Status = "locked";
        };
        "widget.dmabuf.force-enabled" = {
          Value = true;
          Status = "locked";
        };
        "gfx.work-around-driver-bugs" = {
          Value = false;
          Status = "locked";
        };

        # WebGPU is still off by default on Linux (Firefox 153). The Vulkan
        # path works here: with this on, RADV yields a hardware adapter that
        # passes dom.webgpu.testing.assert-hardware-adapter, no blocklist
        # override needed. "default" not "locked" so about:config can still
        # turn it off if a site misbehaves.
        "dom.webgpu.enabled" = {
          Value = true;
          Status = "default";
        };
      };
    };

    # Kill the "<site> is now full screen" toast. This can't go in
    # policies.Preferences above: Firefox's Preferences policy only accepts
    # prefs under a fixed prefix allowlist (browser., dom., gfx., media.,
    # widget., ...) and silently drops full-screen-api.* ("Preference is not
    # allowed" in about:policies). AutoConfig (mozilla.cfg) has no such
    # restriction. timeout is in ms; <= 0 means never show it. delay = -1
    # stops the toast re-appearing when the pointer touches the top edge.
    #
    # Containers are deliberately off. Locked rather than set because any
    # extension holding the contextualIdentities permission (Tampermonkey
    # does) silently re-enables them at startup via
    # privacy.userContext.extension.
    autoConfig = ''
      lockPref("full-screen-api.warning.timeout", 0);
      lockPref("full-screen-api.keyboardlock-warning.timeout", 0);
      lockPref("full-screen-api.warning.delay", -1);
      lockPref("privacy.userContext.enabled", false);
      lockPref("privacy.userContext.ui.enabled", false);
    '';
  };

  home-manager.users.${userParams.username} = { osConfig, ... }: {
    imports = [
      # Terminals
      ../desktop/alacritty
      ../desktop/audio-visualizers
      ../desktop/foot
      ../desktop/ghostty
      ../desktop/kitty

      ../desktop/gthumb
      ../desktop/jellyfin-mpv-shim
      ../desktop/qt4-hidpi
      ../desktop/vscode-settings
      ../desktop/kdeconnect-home
    ];

    ## Until Hyprland bug https://github.com/hyprwm/Hyprland/issues/5815 is resolved
    ## Go to Fctix Configure --> Addons --> Wayland Input method front end --> disable "Forward key event..."

    ## Fcitx in Home Manager works properly, as it's run as a systemd service
    ## which seems to import all the proper input methods
    ## and doesn't need to be launched in the WM (e.g. Hyprland) config
    i18n = {
      # defaultLocale = "en_US.UTF-8";
      inputMethod = {
        # enabled = "ibus";
        # ibus = { engines = with pkgs.ibus-engines; [ libpinyin rime ]; };
        type = "fcitx5";
        enable = true;
        fcitx5 = {
          # Use Wayland input method frontend: prevents home-manager from
          # setting GTK_IM_MODULE/QT_IM_MODULE so GTK/Qt apps use the Wayland
          # text-input protocol directly. See https://fcitx-im.org/wiki/Using_Fcitx_5_on_Wayland
          waylandFrontend = true;
          addons = with pkgs; [
            qt6Packages.fcitx5-configtool
            qt6Packages.fcitx5-chinese-addons
            fcitx5-gtk
            fcitx5-mozc
            fcitx5-nord
            fcitx5-rime
            libsForQt5.fcitx5-qt
            qt6Packages.fcitx5-qt
            rime-data
          ];
          ## Declarative IMEs: keyboard-us + pinyin + mozc.
          ## ~/.config/fcitx5/ is a read-only symlink into a home-manager
          ## linkFarm (stylix writes conf/classicui.conf through the same
          ## `settings` API), so fcitx5-configtool changes never stick.
          ## Merge into that linkFarm via settings.inputMethod / globalOptions.
          settings = {
            inputMethod = {
              "Groups/0" = {
                Name = "Default";
                "Default Layout" = "us";
                DefaultIM = "keyboard-us";
              };
              "Groups/0/Items/0" = {
                Name = "keyboard-us";
                Layout = "";
              };
              "Groups/0/Items/1" = {
                Name = "pinyin";
                Layout = "";
              };
              "Groups/0/Items/2" = {
                Name = "mozc";
                Layout = "";
              };
              GroupOrder."0" = "Default";
            };
            globalOptions = {
              Hotkey = {
                EnumerateWithTriggerKeys = "True";
                EnumerateGroupForwardKeys = "Super+space";
                EnumerateGroupBackwardKeys = "Shift+Super+space";
              };
              "Hotkey/TriggerKeys"."0" = "Control+space";
              Behavior = {
                ActiveByDefault = "False";
                ShareInputState = "No";
                PreeditEnabledByDefault = "True";
                ShowInputMethodInformation = "True";
                showInputMethodInformationWhenFocusIn = "False";
                CompactInputMethodInformation = "True";
                ShowFirstInputMethodInformation = "True";
                DefaultPageSize = 5;
              };
            };
          };
        };
      };
    };

    gtk = {
      gtk2.extraConfig = ''
        gtk-im-module="fcitx"
      '';
      gtk3.extraConfig = {
        gtk-im-module = "fcitx";
      };
      gtk4 = {
        # theme intentionally unset — Stylix owns gtk.gtk4.theme (same as it
        # themes gtk3). Pinning it to null collides with Stylix under newer
        # home-manager ("option defined both null and not null").
        extraConfig = {
          gtk-im-module = "fcitx";
        };
      };
    };

    ## Screen scaling doesn't seem to make it into the systemd service,
    ## so set it explicitly
    systemd.user.services.fcitx5-daemon = {
      Service = {
        PassEnvironment = [
          "HOME"
          "XDG_DATA_HOME"
          "XDG_CONFIG_HOME"
          "XDG_CACHE_HOME"
          "XDG_RUNTIME_DIR"
          "DISPLAY"  # If needed for GUI applications
          "WAYLAND_DISPLAY"  # If using Wayland
        ];
        # You can also set them explicitly if needed
        Environment = [
          "HOME=%h"  # %h is a special variable that expands to the user's home directory
          "QT_SCALE_FACTOR=1.5"
        ];
      };
    };

    # ---------------------------------------------------------------------------
    # MIME apps
    # ---------------------------------------------------------------------------

    ## Desktop file locations:
    # system:           /run/current-system/sw/share/applications
    # home-manager:     /etc/profiles/per-user/erahhal/share/applications
    # manual overrides: ~/.local/share/applications
    # Flatpack: /var/lib/flatpak/exports/share/applications
    # Flatpack local: ~/.local/share/flatpak/exports/share/applications
    # Nix profile: ~/.nix-profile/share/applications
    # Nix profile: /nix/profile/share/applications
    # Local state: ~/.local/state/nix/profile/share/applications

    # echo $XDG_DATA_DIRS to see full list

    xdg.enable = true;
    xdg.mimeApps =
      let mimeTypes = {
        "inode/directory"                                                               = [ "nemo.desktop" ];

        "x-scheme-handler/http"                                                         = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-scheme-handler/https"                                                        = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-scheme-handler/about"                                                        = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-scheme-handler/unknown"                                                      = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-scheme-handler/chrome"                                                       = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "text/html"                                                                     = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-extension-htm"                                                   = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-extension-html"                                                  = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-extension-shtml"                                                 = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/xhtml+xml"                                                         = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-extension-xhtml"                                                 = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-extension-xht"                                                   = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/x-www-browser"                                                     = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "application/pdf"                                                               = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-www-browser"                                                                 = [ "io.github.alyraffauf.Switchyard.desktop" ];
        "x-scheme-handler/webcal"                                                       = [ "io.github.alyraffauf.Switchyard.desktop" ];

        "image/png"                                                                     = [ "swayimg.desktop" ];
        "image/jpg"                                                                     = [ "swayimg.desktop" ];
        "image/jpeg"                                                                    = [ "swayimg.desktop" ];
        "image/tiff"                                                                    = [ "swayimg.desktop" ];
        "image/webp"                                                                    = [ "swayimg.desktop" ];
        "image/gif"                                                                     = [ "swayimg.desktop" ];

        "video/x-flv"                                                                   = [ "mpv.desktop" ];
        "video/mp4"                                                                     = [ "mpv.desktop" ];
        "application/x-mpegURL"                                                         = [ "mpv.desktop" ];
        "video/MP2T"                                                                    = [ "mpv.desktop" ];
        "video/3gpp"                                                                    = [ "mpv.desktop" ];
        "video/quicktime"                                                               = [ "mpv.desktop" ];
        "video/webm"                                                                    = [ "mpv.desktop" ];
        "video/x-msvideo"                                                               = [ "mpv.desktop" ];
        "video/x-ms-wmv"                                                                = [ "mpv.desktop" ];

        "audio/flac"                                                                    = [ "vlc.desktop" ];
        "audio/mpeg"                                                                    = [ "vlc.desktop" ];
        "audio/mp3"                                                                     = [ "vlc.desktop" ];
        "audio/x-wav"                                                                   = [ "vlc.desktop" ];
        "audio/wav"                                                                     = [ "vlc.desktop" ];
        "audio/ogg"                                                                     = [ "vlc.desktop" ];
        "audio/x-vorbis+ogg"                                                            = [ "vlc.desktop" ];
        "audio/aac"                                                                     = [ "vlc.desktop" ];
        "audio/x-aac"                                                                   = [ "vlc.desktop" ];
        "audio/mp4"                                                                     = [ "vlc.desktop" ];
        "audio/x-m4a"                                                                   = [ "vlc.desktop" ];
        "audio/x-ms-wma"                                                                = [ "vlc.desktop" ];
        "audio/x-mpegurl"                                                               = [ "vlc.desktop" ];
        "audio/mpegurl"                                                                 = [ "vlc.desktop" ];
        "application/x-cue"                                                             = [ "vlc.desktop" ];

        "application/x-bittorrent"                                                      = [ "transmission-gtk.desktop" ];
        "x-scheme-handler/magnet"                                                       = [ "transmission-gtk.desktop" ];

        "x-scheme-handler/kdeconnect"                                                   = [ "org.kde.dolphin.desktop" ];

        # Zoom URL schemes
        "x-scheme-handler/zoommtg"                                                        = [ "Zoom.desktop" ];
        "x-scheme-handler/zoomus"                                                         = [ "Zoom.desktop" ];
        "x-scheme-handler/zoomphonecall"                                                  = [ "Zoom.desktop" ];
        "application/x-zoom"                                                              = [ "Zoom.desktop" ];

        "application/msword"                                                            = [ "writer.desktop" ];
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"       = [ "writer.desktop" ];
        "application/vnd.openxmlformats-officedocument.wordprocessingml.template"       = [ "writer.desktop" ];
        "application/vnd.ms-word.document.macroEnabled.12"                              = [ "writer.desktop" ];
        "application/vnd.ms-word.template.macroEnabled.12"                              = [ "writer.desktop" ];

        "application/vnd.ms-excel"                                                      = [ "calc.desktop" ];
        "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"             = [ "calc.desktop" ];
        "application/vnd.openxmlformats-officedocument.spreadsheetml.template"          = [ "calc.desktop" ];
        "application/vnd.ms-excel.sheet.macroEnabled.12"                                = [ "calc.desktop" ];
        "application/vnd.ms-excel.template.macroEnabled.12"                             = [ "calc.desktop" ];
        "application/vnd.ms-excel.addin.macroEnabled.12"                                = [ "calc.desktop" ];
        "application/vnd.ms-excel.sheet.binary.macroEnabled.12"                         = [ "calc.desktop" ];

        "application/vnd.ms-powerpoint"                                                 = [ "impress.desktop" ];
        "application/vnd.openxmlformats-officedocument.presentationml.presentation"     = [ "impress.desktop" ];
        "application/vnd.openxmlformats-officedocument.presentationml.template"         = [ "impress.desktop" ];
        "application/vnd.openxmlformats-officedocument.presentationml.slideshow"        = [ "impress.desktop" ];
        "application/vnd.ms-powerpoint.addin.macroEnabled.12"                           = [ "impress.desktop" ];
        "application/vnd.ms-powerpoint.presentation.macroEnabled.12"                    = [ "impress.desktop" ];
        "application/vnd.ms-powerpoint.template.macroEnabled.12"                        = [ "impress.desktop" ];
        "application/vnd.ms-powerpoint.slideshow.macroEnabled.12"                       = [ "impress.desktop" ];

        "application/vnd.ms-access"                                                     = [ "base.desktop" ];
      };
    in
    {
      enable = true;
      # Make sure VSCode doesn't take over file mimetype
      associations.added = mimeTypes;
      defaultApplications = mimeTypes;
    };

    # "Show in folder" (browsers, etc.) activates org.freedesktop.FileManager1 over D-Bus.
    # Nautilus and Nemo both ship a service file for it and the bus keeps whichever it reads
    # first; ~/.local/share/dbus-1/services is searched before every system dir, so pin Nemo here.
    # Nautilus is still installed system-wide (nixcfg-niri, and nixpkgs programs.niri.useNautilus
    # registers its D-Bus service): xdg-desktop-portal-gnome delegates the open/save dialogs to it.
    xdg.dataFile."dbus-1/services/org.freedesktop.FileManager1.service".text = ''
      [D-BUS Service]
      Name=org.freedesktop.FileManager1
      Exec=${pkgs.nemo}/bin/nemo --no-default-window
    '';

    # @TODO: For some reason ~/.config/mimeapps.list is ignored by the following commands:
    #
    #    XDG_UTILS_DEBUG_LEVEL=2 xdg-settings get default-web-browser
    #    XDG_UTILS_DEBUG_LEVEL=2 xdg-mime query default text/html
    #
    # but "mimeinfo.cache" is not ignored.
    #
    # @SHIT: seems that /etc/profiles/per-user/erahhal/share/applications/mimeinfo.cache still overriding everything
    #        location: echo $(readlink /etc/static/profiles/per-user/erahhal)/share/applications/mimeinfo.cache

    # xdg.dataFile."applications/mimeinfo.cache".text = ''
    #   [MIME Cache]
    #   application/rdf+xml=${defaultBrowserApp};
    #   application/rss+xml=${defaultBrowserApp};
    #   application/xhtml+xml=${defaultBrowserApp};
    #   application/xhtml_xml=${defaultBrowserApp};
    #   application/xml=${defaultBrowserApp};
    #   text/html=${defaultBrowserApp};
    #   text/xml=${defaultBrowserApp};
    # '';

    # ---------------------------------------------------------------------------
    # Display, Theme, DPI, Cursor Size settings
    # ---------------------------------------------------------------------------

    home.sessionVariables = {

      # ---------------------------------------------------------------------------
      # Browser
      # ---------------------------------------------------------------------------
      BROWSER = "switchyard";
      DEFAULT_BROWSER = "switchyard";

      # ---------------------------------------------------------------------------
      # Java / Jetbrains
      # ---------------------------------------------------------------------------
      _JAVA_AWT_WM_NONREPARENTING = "1";

      # ---------------------------------------------------------------------------
      # Command line
      # ---------------------------------------------------------------------------
      # MANPAGER = "vim -c ASMANPAGER -";

      # ---------------------------------------------------------------------------
      # BELOW: Desktop Environment
      # @TODO: How to load them conditionally at
      #        runtime depending on selected DE?
      # ---------------------------------------------------------------------------

      # ---------------------------------------------------------------------------
      # DPI-related
      # ---------------------------------------------------------------------------
      # GDK_SCALE = "1";
      # @TODO: HACK, why are the machines acting differently?
      # GDK_DPI_SCALE = if osConfig.hostParams.system.hostName == "upaya" then "1.75" else "1";
      # GDK_DPI_SCALE = "1";
      # QT_AUTO_SCREEN_SCALE_FACTOR = "0";
      ## Fractional QT_SCALE_FACTOR results in rendering artifacts, e.g. transparent lines
      # QT_SCALE_FACTOR = "1.25";
      # QT_FONT_DPI = "96";
    };

    # ---------------------------------------------------------------------------
    # Audio
    # ---------------------------------------------------------------------------

    ## Enable easyeffects service, which can add a Dolby Atmos filter
    ## Dolby Atmos is proprietary and typically only available for Windows
    ## https://forum.manjaro.org/t/how-can-i-make-easyeffects-run-on-startup-background/99041/3
    ## https://www.reddit.com/r/linuxquestions/comments/pfl0g7/dolby_atmos_support_in_linux/
    ## https://raw.githubusercontent.com/JackHack96/PulseEffects-Presets/master/install.sh
    ## https://github.com/shuhaowu/linux-thinkpad-speaker-improvements
    ### Install effects:
    ## bash -c "$(curl -fsSL https://raw.githubusercontent.com/JackHack96/PulseEffects-Presets/master/install.sh)"

    # systemd.user.services.easyeffects = {
    #   Unit = {
    #     Description = "Audio Filter";
    #     After = [ "multi-user.target" ];
    #   };
    #   Service = {
    #     Restart = "always";
    #     ExecStart = "${pkgs.easyeffects}/bin/easyeffects --gapplication-service";
    #   };
    #
    #   Install = {
    #     WantedBy = [ "default.target" ];
    #   };
    # };

    # ---------------------------------------------------------------------------
    # Selected packages for all hosts
    # ---------------------------------------------------------------------------

    home = {
      ## @TODO: Is this still necessary?
      extraOutputsToInstall = [ "man" ]; # Additionally installs the manpages for each pkg

      packages = with pkgs; [
        ## system
        arandr
        lsix
        grim              # Arbitrary capture of portion of screen
        gucharmap
        slurp             # Allows user to select portion of screen
        solaar            # for logitech unifying receiver setup
        # ubports-installer
        veracrypt
        wezterm
        wl-clipboard      # Manipulate wayland clipboard
        wf-recorder       # Record video of screen portions in wayland
        xdpyinfo
        xeyes
        xhost
        xlsclients        # List X11 clients connected to Xwayland
        xprop             # Inspect X11 window properties (click-to-identify)
        xrdb
        xsel              # Manipulate xwindows clipboard
        xwininfo          # Show X11 window tree / structure

        ## Cross-system desktop KVM
        deskflow
        # lan-mouse - provided by flake module in user.nix

        # kvantummanager
        # kvantumpreview

        ## disk space
        baobab
        qdirstat
        kdePackages.filelight

        # Browsers — firefox managed via programs.firefox below
        # librewolf-wayland

        ## apps
        audacity
        bambu-studio
        bitwarden-desktop
        brave
        calibre
        # czkawka-full = czkawka + krokiet + czkawka_cli, wrapped with ffmpeg on PATH.
        # Plain `czkawka` finds no similar VIDEOS without it, and says
        # "Not found any similar videos" while doing so.
        czkawka-full
        # digikam
        discord
        element-desktop
        evolutionWithPlugins
        feh
        freecad
        git-sync
        # Explicit list: the wrapper's default takes every gimpPlugin not marked
        # broken, and bimp/farbfeld/fourier/gimplensfun/lqrPlugin/texturize/
        # waveletSharpen are GIMP-2-only but unmarked (configure: no gimp-2.0).
        (gimp-with-plugins.override {
          plugins = with gimpPlugins; [ gmic lightning resynthesizer ];
        })
        # pr67576-gimp-wayland.gimp-with-plugins
        # pr67576-gimp-wayland.gimp
        glava
        endeavour       # replaces gnome.gnome-todo
        gnome-calculator
        igv # Integrative Genomics Viewer
        inkscape
        joplin-desktop
        # Not yet available in stable
        (broken kphotoalbum)
        krita
        libreoffice
        mpv
        rpi-imager
        shotwell
        signal-desktop
        slack
        spotify
        subsurface
        sxiv # image viewer with vim bindings
        stellarium
        telegram-desktop
        vesktop
        swayimg # image viewer; config ported from vimiv's keys in ./swayimg.lua
        vimiv-qt
        waydroid
        karere
        xournalpp
        zoom-us

        ## Video recording

        ## BAD - Saved an almost empty file after recording
        # webcamoid
        ## BAD - Janky video, audio out of sync
        # gnome3.cheese
        ## BAD - audio not recorded with video
        # guvcview
        ## BEST - works great
        obs-studio
        wf-recorder

        ## Video editing

        kdePackages.kdenlive
        ## Marks and exports many clips of a long video without encoding.
        ## Cuts begin at a keyframe; for training clips see mpv's i/o/x below.
        losslesscut-bin
        shotcut

        ## desktop

        ## file managers
        # dolphin          # Doesn't render very well
        # nautilus         # nixcfg-niri still installs it system-wide for the GNOME portal's file dialogs
        krusader
        nemo

        # unstable.ardour
        flavours
        adwaita-icon-theme
        eog # image viewer
        evince # PDF viewer
        openscad
        # @TODO: figure out a way to overlay instead of replacing the package
        # This will get out of date
        sweethome3d
        xfconf # Needed to save the preferences
        xfce4-exo # Used by default for `open terminal here`, but can be changed
        # qt5
        # qt6
        libsForQt5.qtstyleplugins
        playerctl
        teams-for-linux

        # Visualization
        cava
        mandelbulber
        qosmic
        xaos

        # Pipewire connection tool
        qpwgraph
        crosspipe            # this one is better
        unstable.coppwr   # not yet in stable

        ## Wine
        ## wine-staging (version with experimental features)
        ## winetricks and other programs depending on wine need to use the same wine version
        # bottles # Has issues with i686 dependencies (mangohud)
        wineWow64Packages.stagingFull
        winetricks
        # wineWowPackages.stable
        # winetricks
        # wineWowPackages.waylandFull

        # Dev
        kdiff3
        krename
        meld
        p4v
        sqlitebrowser

        # Hardware Dev
        gerbv

        ## unfree
        bcompare
        # nixpkgs-windsurf.windsurf
        devin-desktop # formerly windsurf
        code-cursor
      ] ++ lib.optional config.hostParams.desktop.easyeffects.enable easyeffects;
    };

    # ---------------------------------------------------------------------------
    # Program configuration
    # ---------------------------------------------------------------------------

    home.file.".fehrc".text = ''
      feh --auto-zoom
    '';

    services.caffeine = {
      # Using Wayland's idle functionality + a waybar widget
      enable = false;
    };

    ## @TODO: Setup conditional init.vim
    ## https://github.com/vscode-neovim/vscode-neovim
    programs.vscode = {
      enable = true;
      # package = pkgs.unstable.vscodium;
      ## fhs package allows for arbitrary extension installation
      # package = pkgs.vscodium.fhs;
      package = pkgs.vscode.fhs;
      # package = pkgs.unstable.vscodium-fhs;
      # extensions = with pkgs.vscode-extensions; [
      #   # dracula-theme.theme-dracula
      #   # emroussel.atomize-atom-one-dark-theme
      #   # enkia.tokyo-night
      #   # equinusocio.vsc-material-theme
      #   # mskelton.one-dark-theme
      #   # viktorqvarfordt.vscode-pitch-black-theme
      #   dhedgecock.radical-vscode
      #   # vscodevim.vim
      #   asvetliakov.vscode-neovim
      #   yzhang.markdown-all-in-one
      # ];
      # userSettings = {
      #   "extensions.experimental.affinity" = {
      #     "asvetliakov.vscode-neovim" = 1;
      #   };
      #   "workbench.colorTheme" = "Radical";
      #   "editor.renderWhitespace" = "trailing";
      # };
    };

    programs.mpv = {
      enable = true;
    };

    xdg.configFile."mpv/mpv.conf".text = ''
      no-border
      fullscreen=yes
      stop-screensaver=yes

      ytdl-format=bestvideo+bestaudio


      ## From nixos wiki:
      hwdec=auto
      # hwdec=auto-safe
      # hwdec=vaapi   # Set this in case nvidia opengl is broken
      vo=gpu
      opengl-es=yes
      profile=gpu-hq
      gpu-context=wayland

      ## GPU Accelerated Vulkan
      # vo=gpu-next
      # gpu-api=vulkan
      # hwdec=vulkan
      # gpu-context=waylandvk

    '';

    ## i/o mark a clip, x saves it as part of a training dataset, X picks which.
    xdg.configFile."mpv/scripts/training-clips.lua".source = ./training-clips.lua;
    xdg.configFile."mpv/script-opts/training_clips.conf".text = ''
      root=/mnt/storage/genai-archive/training
      ffmpeg=${pkgs.ffmpeg}/bin/ffmpeg
      mkdir=${pkgs.coreutils}/bin/mkdir
    '';

    xdg.configFile."mpv/input.conf".text = ''
      k seek 60
      j seek -60
      h seek -10
      l seek 10
      s cycle sub
      # Rotate video
      r cycle_values video-rotate 90 180 270 0
    '';

    xdg.configFile."swayimg/init.lua".text = ''
      WL_COPY = "${pkgs.wl-clipboard}/bin/wl-copy"
      GIO = "${pkgs.glib.bin}/bin/gio"
    '' + builtins.readFile ./swayimg.lua;

    xdg.configFile."vimiv/vimiv.conf".text = ''
      [GENERAL]
      start_fullscreen = True
      monitor_filesystem = True
      startup_library = True
      style = default
      read_only = False

      [COMMAND]
      history_limit = 100

      [COMPLETION]
      fuzzy = False

      [SEARCH]
      ignore_case = True
      incremental = True

      [IMAGE]
      autoplay = True
      autowrite = ask
      overzoom = 1.0
      zoom_wheel_ctrl = True

      [LIBRARY]
      width = 0.3
      show_hidden = False

      [THUMBNAIL]
      size = 128
      save = True

      [SLIDESHOW]
      delay = 2.0
      indicator = slideshow:

      [STATUSBAR]
      collapse_home = True
      show = True
      message_timeout = 60000
      mark_indicator = <b>*</b>
      left = {pwd}{read-only}
      left_image = {index}/{total} {basename}{read-only} [{zoomlevel}]
      left_thumbnail = {thumbnail-index}/{thumbnail-total} {thumbnail-basename}{read-only}
      left_manipulate = {basename}   {image-size}   Modified: {modified}   {processing}
      center_thumbnail = {thumbnail-size}
      center = {slideshow-indicator} {slideshow-delay} {transformation-info}
      right = {keys}  {mark-count}  {mode}
      right_image = {keys}  {mark-indicator} {mark-count}  {mode}

      [KEYHINT]
      delay = 500
      timeout = 5000

      [TITLE]
      fallback = vimiv
      image = vimiv - {basename}

      [METADATA]
      keys1 = Exif.Image.Make,Exif.Image.Model,Exif.Photo.LensModel,Exif.Image.DateTime,Exif.Image.Artist,Exif.Image.Copyright
      keys2 = Exif.Photo.ExposureTime,Exif.Photo.FNumber,Exif.Photo.ISOSpeedRatings,Exif.Photo.ApertureValue,Exif.Photo.ExposureBiasValue,Exif.Photo.FocalLength,Exif.Photo.ExposureProgram
      keys3 = Exif.GPSInfo.GPSLatitudeRef,Exif.GPSInfo.GPSLatitude,Exif.GPSInfo.GPSLongitudeRef,Exif.GPSInfo.GPSLongitude,Exif.GPSInfo.GPSAltitudeRef,Exif.GPSInfo.GPSAltitude
      keys4 = Iptc.Application2.Caption,Iptc.Application2.Keywords,Iptc.Application2.City,Iptc.Application2.SubLocation,Iptc.Application2.ProvinceState,Iptc.Application2.CountryName,Iptc.Application2.Source,Iptc.Application2.Credit,Iptc.Application2.Copyright,Iptc.Application2.Contact
      keys5 = Exif.Image.ImageWidth,Exif.Image.ImageLength,Exif.Photo.PixelXDimension,Exif.Photo.PixelYDimension,Exif.Image.BitsPerSample,Exif.Image.Compression,Exif.Photo.ColorSpace

      [SORT]
      image_order = alphabetical
      directory_order = alphabetical
      reverse = False
      ignore_case = False
      shuffle = False

      [PLUGINS]
      print = default
      metadata = default

      [ALIASES]
    '';

    xdg.configFile."vimiv/keys.conf".text = ''
      [GLOBAL]
      <colon> : command
      o : command --text='open '
      yi : copy-image
      yI : copy-image --primary
      yy : copy-name
      ya : copy-name --abspath
      yA : copy-name --abspath --primary
      yY : copy-name --primary
      x : delete %%
      gi : enter image
      gl : enter library
      gm : enter manipulate
      gt : enter thumbnail
      f : fullscreen
      G : goto -1
      gg : goto 1
      m : mark %%
      q : quit
      [ : quit
      . : repeat-command
      J : scroll down
      H : scroll left
      L : scroll right
      K : scroll up
      / : search
      ? : search --reverse
      N : search-next
      P : search-prev
      zh : set library.show_hidden!
      b : set statusbar.show!
      tl : toggle library
      tm : toggle manipulate
      tt : toggle thumbnail

      [IMAGE]
      M : center
      <button-right> : enter library
      <button-middle> : enter thumbnail
      | : flip
      _ : flip --vertical
      <end> : goto -1
      <home> : goto 1
      <button-forward> : next
      <page-down> : next
      j : next
      <ctrl>j : next --keep-zoom
      <space> : play-or-pause
      <button-back> : prev
      <page-up> : prev
      k : prev
      <ctrl>k : prev --keep-zoom
      > : rotate
      < : rotate --counter-clockwise
      W : scale --level=1
      <equal> : scale --level=fit
      w : scale --level=fit
      E : scale --level=fit-height
      e : scale --level=fit-width
      # H : scroll-edge left
      # J : scroll-edge down
      # K : scroll-edge up
      # L : scroll-edge right
      n : scroll left
      m : scroll down
      , : scroll up
      . : scroll right
      sl : set slideshow.delay +0.5
      sh : set slideshow.delay -0.5
      ss : slideshow
      + : zoom in
      l : zoom in
      - : zoom out
      h : zoom out

      [LIBRARY]
      <button-middle> : enter thumbnail
      go : goto 1 --open-selected
      <button-forward> : scroll down --open-selected
      n : scroll down --open-selected
      <ctrl>d : scroll half-page-down
      <ctrl>u : scroll half-page-up
      <button-right> : scroll left
      <ctrl>f : scroll page-down
      <ctrl>b : scroll page-up
      <button-back> : scroll up --open-selected
      p : scroll up --open-selected
      L : set library.width +0.05
      H : set library.width -0.05

      [THUMBNAIL]
      $ : end-of-line
      <button-right> : enter library
      ^ : first-of-line
      <ctrl>d : scroll half-page-down
      <ctrl>u : scroll half-page-up
      <button-back> : scroll left
      <ctrl>f : scroll page-down
      <ctrl>b : scroll page-up
      <button-forward> : scroll right
      + : zoom in
      - : zoom out

      [COMMAND]
      <tab> : complete
      <shift><tab> : complete --inverse
      <ctrl>p : history next
      <ctrl>n : history prev
      <up> : history-substr-search next
      <down> : history-substr-search prev
      <escape> : leave-commandline

      [MANIPULATE]
      <colon> : command
      f : fullscreen
      b : set statusbar.show!
    '';
  };
}
