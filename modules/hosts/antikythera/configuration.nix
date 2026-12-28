{ config, lib, pkgs, ... }:
{
  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.05"; # Did you read the comment?

  nixcfg = {
    desktop = {
      enable = true;
      niri.enable = true;
      dms.enable = true;
      pipewire.enable = true;
      fonts.enable = true;
      chromium-based-apps.enable = true;
      chromium-based-apps.braveSyncUrl = "https://brave-sync.homefree.host/v2";
    };
    networking = {
      tailscale = {
        enable = true;
        extraTailnets.slacktopia = {
          loginServer = "https://vpn.slacktopia.org";
          splitDnsDomains = [ "slacktopia.org" "slacktopia.lan" ];
        };
      };
      netbird.enable = true;
      mullvad.enable = true;
      astrill.enable = true;
      kdeconnect.enable = true;
      wireless.enable = true;
      wifi-qos.enable = true;
      homefree.enable = true;
      captive-portal.enable = true;
      exclusive-lan.enable = true;
      connection-sharing.enable = true;
    };
    hardware = {
      gfx-amd.enable = true;
      laptop.enable = true;
      udev-rules.enable = true;
      thinkpad-dock-udev.enable = true;
      power-clamp-notify.enable = true;
      spacenavd.enable = true;
      ryzenadj.enable = true;
      dmemcg = {
        enable = config.hostParams.gpu.amd.dmemcg.enable;
        foregroundBooster = config.hostParams.gpu.amd.dmemcg.foregroundBooster;
      };
    };
    programs = {
      appimage.enable = true;
      android.enable = true;
      totp.enable = true;
      xteink-unlocker.enable = config.hostParams.programs.xteink-unlocker.enable;
      flatpak.enable = true;
      flox.enable = true;
      switchyard.enable = true;
      whisper-dictation = {
        enable = true;
        # Toggle-style -- bind `whisper-dictate` to a compositor hotkey.
        # See modules/hosts/antikythera/niri.nix (Mod+Period).
      };
      nerd-dictation = {
        enable = config.hostParams.programs.nerd-dictation.enable;
        # Full 1.8 GB US English model -- most accurate non-gigaspeech option,
        # still realtime on this CPU. See models.nix for smaller alternatives:
        #   small-en-us-0_15     (≈40 MB, fastest)
        #   en-us-0_22-lgraph    (≈130 MB, balanced)
        #   en-us-0_22           (≈1.8 GB, this one)
        model = "en-us-0_22";
      };
      # moonshine dropped (2026-04): even on the largest streaming model
      # (MEDIUM_STREAMING) it clipped first words and hallucinated on
      # short utterances. Replaced by the combination of nerd-dictation
      # (streaming, Mod+Comma, en-us-0_22) + whisper-dictate (batch,
      # Mod+Period, large-v3-turbo Vulkan). Packaging kept in pkgs/ if
      # we want to revisit.
    };
    services = {
      waydroid.enable = true;
      mediaserver-sender.enable = config.hostParams.desktop.mediaserverSender.enable;
      nfs-mounts.enable = config.hostParams.services.nfs-mounts.enable;
      printers-scanners.enable = true;
    };
  };

  # Leap Motion controller (the leap-motion flake). Tracking runs only while
  # an app uses it; Theremotion; and snd-virmidi so Bitwig can take
  # leap-midi's output.
  hardware.leap-motion = {
    enable = true;
    theremotion.enable = true;
    virtualMidiPort.enable = true;
  };

  imports = [
    # device specific
    ./disk-config-btrfs.nix
    ./hardware-configuration.nix

    # host specific
    ./virtualization.nix

    # user specific
    ./user.nix

    # Display config
    ./kanshi.nix
    ./niri.nix
    ../../desktop/niri/user-window-rules.nix
    ../../desktop/niri/user-overrides.nix
  ];

  nixpkgs = {
    overlays = [
      (final: prev: {
        zoom-us-scaled = prev.zoom-us.overrideAttrs (oldAttrs: {
          pname = "zoom-us-scaled";

          postInstall = (oldAttrs.postInstall or "") + ''
            # Modify the desktop file to include scaling environment variables
            substituteInPlace $out/share/applications/Zoom.desktop \
              --replace "Exec=zoom" "Exec=env QT_AUTO_SCREEN_SCALE_FACTOR=1 QT_ENABLE_HIGHDPI_SCALING=1 QT_SCALE_FACTOR=1.5 USE_PHYSICAL_DPI=1 zoom" \
              --replace "Name=Zoom" "Name=Zoom (Scaled)"
          '';
        });
      })
      # (final: prev: {
      #   zoom-us-scaled = prev.zoom-us.overrideAttrs (oldAttrs: {
      #     pname = "zoom-us-scaled";
      #
      #     postInstall = (oldAttrs.postInstall or "") + ''
      #       # Modify the desktop file to include scaling environment variables
      #       substituteInPlace $out/share/applications/Zoom.desktop \
      #         --replace "Exec=zoom" "Exec=env QT_SCALE_FACTOR=1.5 zoom" \
      #         --replace "Name=Zoom" "Name=Zoom (Scaled)"
      #     '';
      #   });
      # })
    ];
    # config.packageOverrides = pkgs: {
    #   zoom-us = pkgs.zoom-us-scaled;
    # };
  };

  ## @TODO: Move elsewhere or just get rid of it
  networking.hostId = "8425e349";

  # --------------------------------------------------------------------------------------
  # Boot
  # --------------------------------------------------------------------------------------

  # Secure Boot: lanzaboote replaces the systemd-boot installer and signs the
  # bootloader and every generation with this machine's own keys, made once by
  # `sudo sbctl create-keys` (they must exist before a switch, or installing the
  # bootloader fails). They are enrolled in the firmware next to Microsoft's.
  # The disk is unlocked by a TPM2 + PIN keyslot bound to PCR 7, the Secure Boot
  # state (see crypttabExtraOpts in disk-config-btrfs.nix), with the passphrase
  # as fallback. When that state changes (a db/dbx update, new keys, a new
  # mainboard) the PIN stops working; re-enroll with:
  #   sudo systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto \
  #     --tpm2-pcrs=7 --tpm2-with-pin=yes /dev/disk/by-partlabel/disk-nvme0n1-luks
  boot.lanzaboote = {
    enable = true;
    pkiBundle = "/var/lib/sbctl";
  };
  environment.systemPackages = [ pkgs.sbctl ];

  boot.loader = {
    systemd-boot = {
      # Off because lanzaboote installs systemd-boot itself; it still reads
      # the settings below.
      enable = false;
      configurationLimit = 10;
      editor = false;
    };
    # Set font size early
    efi = {
      canTouchEfiVariables = true;
    };
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;

  # --------------------------------------------------------------------------------------
  # Device specific
  # --------------------------------------------------------------------------------------

  ## zswap is now enabled globally via modules/system/zswap.
  ## The 64GB swapfile is defined in disk-config-btrfs.nix.

  ## Change mac randomly on connection
  sec.macchanger = {
    enable = false;
    devices = [
      ## Real: NN
      "wlp0s20f3"
    ];
  };

  services.zfs = {
    trim.enable = true;
    autoScrub = {
      enable = true;
      pools = [ "rpool" ];
    };
    autoSnapshot = {
      enable = true;
      frequent = 8;
      monthly = 1;
    };
  };

  networking = {
    networkmanager = {
      enable = true;
      wifi = {
        # Use iwd backend for better roaming behavior
        backend = "iwd";
        ## Disabling powersave fixes stability issue with wifi
        powersave = false;
        scanRandMacAddress = false;
      };
      ## When NtworkManager-wait-online.service is enabled, having wg0
      ## as a managed interface may interfere with the service coming up.
      # unmanaged = [
      #   "wg0"
      # ];
    };
    wireless = {
      # Disable wpa_supplicant (using iwd instead)
      enable = false;
      iwd = {
        enable = true;
        settings = {
          General = {
            # Enable network configuration through iwd
            EnableNetworkConfiguration = false;
            # Aggressive roaming thresholds
            RoamThreshold = -70;
            RoamThreshold5G = -76;
          };
          Scan = {
            # Enable periodic scanning for better AP discovery
            DisablePeriodicScan = false;
          };
          Settings = {
            # Auto-connect to known networks
            AutoConnect = true;
          };
        };
      };
    };
    ## Don't include this line - it will add an additional default route.
    ## It's not necessary.
    # interfaces."wlp0s20f3".useDHCP = true;
  };

  # WiFi QoS now managed via nixcfg.networking.wifi-qos (see above)

  programs.captive-browser = {
    enable = true;
    interface = "wlp0s20f3";
  };

  # Splash, vimix, ossia score (Shmdata build, compiled locally),
  # Blender with Splash's add-on, hap-encode and gphoto2. Meshroom and NDI
  # stay at their default (off); on this AMD machine Meshroom could only
  # run its draft pipeline, since dense meshing is CUDA-only.
  programs.projection-mapping = {
    enable = true;
    users = [ config.hostParams.user.username ]; # camera group, for gphoto2
  };

  hardware.wirelessRegulatoryDatabase = true;

  # The `device` line matters: the module defaults to "TPPS/2 IBM TrackPoint",
  # which matches nothing here, so without it the tuning silently never
  # applies. This Elan variant (LEN0321) only exposes `sensitivity` and
  # `press_to_select`.
  hardware.trackpoint = {
    enable = true;
    device = "TPPS/2 Elan TrackPoint";
    sensitivity = 100;
  };

  # Enable fingerprint reading daemon.
  services.fprintd.enable = true;
  security.pam.services.login.fprintAuth = true;
  security.pam.services.xscreensaver.fprintAuth = true;

  # Allow passwordless modprobe for DDC/CI i2c-dev reload (needed for monitor input toggle through dock MST)
  security.sudo.extraRules = [{
    users = [ config.hostParams.user.username ];
    commands = [
      { command = "/run/current-system/sw/bin/modprobe -r i2c-dev"; options = [ "NOPASSWD" ]; }
      { command = "/run/current-system/sw/bin/modprobe i2c-dev"; options = [ "NOPASSWD" ]; }
    ];
  }];

  services.smokeping = {
    enable = false;
    hostName = "antikythera.lan";
    targetConfig = ''
      probe = FPing
      menu = Top
      title = Network Latency Grapher
      remark = Welcome to SmokePing
      + google
      menu = Google
      title = google Network
      ++ googlesite
      host = google.com
      ++ googledns
      host = 8.8.8.8
      + netflix
      menu = Netflix
      title = Netlix Network
      ++ vpn
      host = lt.ovpn.netflix.net
      + home
      menu = Home
      title = Home Network
      ++ nasserver
      host = nas.lan
    '';
  };

  networking.firewall = {
    allowedUDPPorts = [
      4242  # lan-mouse
    ];
    allowedTCPPorts = [
      # Common docker development port
      80
      3000
      8080
    ];
  };


  # --------------------------------------------------------------------------------------
  # Hardware specific
  # --------------------------------------------------------------------------------------

  ## Early OOM killer.
  ## Note: earlyoom's `-n` enables notifications, not "notify only" — earlyoom
  ## always kills when MemAvailable < threshold.  Thresholds raised so it
  ## acts before sustained heavy workloads (multi-stream recording + browser
  ## video) drive the system into swap-thrashing direct-reclaim.
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 10;    # Kill at 10% MemAvailable
    freeSwapThreshold = 20;   # Kill at 20% free swap
    enableNotifications = true;
    extraArgs = [
      "--prefer" "^(firefox|chromium|chrome|electron|Web Content)$"
      "--avoid" "^(niri|niri-session|systemd|sshd|pipewire|wireplumber|dbus)$"
    ];
  };

  # Despite the generic name, this is Lenovo specific
  ## Doesn't currently work with x1c CPU
  services.throttled.enable = false;

  # Thinkpad settings

  # Kernel settings - do not remove
  #   - Either adding these kernel modules and params,
  #     or turning off power saving on wifi fixed an intermittent
  #     hard freeze when on battery.
  # boot.extraModulePackages = with config.boot.kernelPackages; [ acpi_call ];
  # boot.kernelModules = [ "thinkpad-acpi" "acpi_call" ];
  # boot.initrd.kernelModules = [ "thinkpad-acpi" "acpi_call" ];
  boot.kernelParams = [
    "mem_sleep_default=s2idle"

    # Long-running AI compute kernels (e.g. 20B diffusion models via
    # stable-diffusion.cpp Vulkan) exceed the default 60s compute-ring
    # watchdog on the 780M iGPU, causing DeviceLost + GPU reset. Raise
    # compute to 10 min; keep gfx at 10s so display hangs still recover.
    "amdgpu.lockup_timeout=10000,600000"

    # Prevent spurious wakeups from a firmware bug where the EC or SMU generates spurious "heartbeat" interrupts during sleep
    "acpi.ec_no_wakeup=1"

    # Disabled 2026-06-08: originally added for Hyprland input lag (commit
    # ac61010), re-enabled later under a new "fixes DMUB IRQ storms"
    # justification — but the storm + wait_for_completion_timeout still
    # happen with this enabled on niri + current CachyOS kernel, so it
    # isn't preventing what the comment claimed.  Re-add only if input lag
    # returns and a specific bit can be tied to a current upstream issue.
    # "amdgpu.dcdebugmask=0x10"

    "amd_pstate=active"

    # AMD Ryzen C-state stability fixes
    # Limits deep C-states that can cause system freezes on Zen 4
    # See: https://gist.github.com/dlqqq/876d74d030f80dc899fc58a244b72df0
    "processor.max_cstate=5"

    # Offload RCU callbacks to reduce interrupt latency under load
    # 0-15 for 16 logical cores (8 cores x 2 threads)
    "rcu_nocbs=0-15"

    # Prevent USB autosuspend on dock hubs — keeps Thunderbolt dock USB tunnels
    # responsive during KVM switches. Without this, the GenesysLogic USB3.2 hub
    # (17ef:1043) inside the dock fails to re-enumerate after KVM switch,
    # cycling between connect/disconnect with error -62 (timeout).
    "usbcore.autosuspend=-1"

    ## Settings for low-latency gaming/audio
    "preempt=full"    # Realtime latency
    ## threadirqs removed - causes interrupt starvation under 100% CPU load, leading to hard freeze
    # "threadirqs"      # Forces interrupt handlers to run in threaded context
  ];

  # Set WiFi regulatory domain to fix ath11k "Failed to set Country regulatory setting" errors
  # The WCN6855 (ath11k) adapter repeatedly fails with -EINVAL when regulatory domain is unset
  boot.extraModprobeConfig = ''
    options cfg80211 ieee80211_regdom=US
  '';


  ## WiFi recovery for the ath11k adapter (Qualcomm QCNFA765 / WCN6855).
  ## Gated by hostParams.networking.wifi.ath11kRestartFix.enable. Both hooks
  ## are conditional: they reload the driver only when the device is actually
  ## broken, so healthy boots/resumes are no-ops.
  ##
  ## Hook 1 -- resume (below): the original 6.17-era "dead after suspend"
  ## driver bug. Not seen since kernel 7.0.12 (~80 clean resume cycles as of
  ## 2026-07-15) but the check is cheap. References:
  ##   https://bbs.archlinux.org/viewtopic.php?id=310363 (kernel 6.17+ issue)
  ##   https://bbs.archlinux.org/viewtopic.php?id=295356 (workaround)
  ##   https://bugs.archlinux.org/task/76068 (freeze after suspend/resume)
  ##   https://bugzilla.redhat.com/show_bug.cgi?id=2262577 (QCNFA765 suspend bug)
  ##   https://wiki.archlinux.org/title/Dell_XPS_13_(9310)#Suspend
  ## Using powerManagement.resumeCommands instead of a systemd service
  ## to ensure it only runs once on resume, not repeatedly.
  ##
  ## Hook 2 -- ath11k-boot-recovery service (further below): wlan0 stuck
  ## "unavailable" at boot. Incident 2026-07-21 (journal boot b0c1a5b3):
  ## ath11k attaches its regulatory domain asynchronously after registering
  ## the radio; iwd's initial GET_REG query landed inside that window (kernel
  ## WARN at nl80211.c:10285, returns -EINVAL) and iwd permanently abandoned
  ## the phy -- no retry, no log line -- leaving NM showing "unavailable"
  ## until manual recovery gave iwd a working phy again.
  ##
  ## Recurrence 2026-09-12 (journal boot f42030ce): a 64 s LUKS wait
  ## compressed the post-unlock userspace burst, so the ath11k probe and the
  ## iwd start landed in the same second and iwd lost the race again. The
  ## reload-only recovery below then FAILED: reloading the module merely
  ## re-runs the same race against a fresh phy, and iwd (same PID 1663) lost
  ## the rematch, hitting the identical WARN on phy1. Wifi stayed dead 11
  ## more minutes until a manual `systemctl restart iwd` connected in 2 s.
  ## Lesson: the radio is not what breaks -- iwd is. A fresh iwd start cannot
  ## lose, because by then the phy's regdom has long since attached. So
  ## restart iwd FIRST and keep the module reload as a fallback only.
  ## An iwd restart needs no NetworkManager restart (verified 2026-09-12: NM
  ## logged a single warn and the link came up), so it does not reintroduce
  ## the DMS wifi-icon desync. NOTE: the retired
  ## ath11k-boot-fix variant reloaded unconditionally and lacked
  ## RemainAfterExit, so `nixos-rebuild switch` re-ran it mid-session,
  ## restarting NM and desyncing the DMS wifi icon -- keep the boot service
  ## conditional and RemainAfterExit.
  powerManagement.resumeCommands = lib.mkIf config.hostParams.networking.wifi.ath11kRestartFix.enable ''
    # Give system time to stabilize after resume
    sleep 2

    # Only reload ath11k driver if device is in a bad state
    # Known issue: ath11k sometimes comes up "not ready" after resume
    # Detection: ip link set fails with EAGAIN when device isn't ready
    if ! ${pkgs.iproute2}/bin/ip link show wlan0 &>/dev/null; then
      # Interface doesn't exist, reload driver
      ${pkgs.kmod}/bin/modprobe -r ath11k_pci 2>/dev/null || true
      sleep 1
      ${pkgs.kmod}/bin/modprobe ath11k_pci
    elif ! ${pkgs.iproute2}/bin/ip link set wlan0 up 2>/dev/null; then
      # Interface exists but can't be brought UP - device in bad state
      ${pkgs.kmod}/bin/modprobe -r ath11k_pci || true
      sleep 1
      ${pkgs.kmod}/bin/modprobe ath11k_pci
    fi
    # else: interface exists and can be brought UP - device is OK, skip reload
  '';

  systemd.services.ath11k-boot-recovery = lib.mkIf config.hostParams.networking.wifi.ath11kRestartFix.enable {
    description = "Reload ath11k_pci if WiFi is stuck unavailable after boot";
    # exclusive-lan-reconcile settles the radio state first; systemd ignores
    # ordering against units that don't exist on a host.
    after = [ "NetworkManager.service" "iwd.service" "exclusive-lan-reconcile.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.networkmanager pkgs.kmod pkgs.gnugrep pkgs.coreutils ];
    serviceConfig = {
      Type = "oneshot";
      # Boot-only: stays "active (exited)" so `nixos-rebuild switch` never
      # starts it again mid-session.
      RemainAfterExit = true;
      TimeoutStartSec = "90s";
    };
    script = ''
      # Healthy boots exit within a couple of seconds: iwd adopts wlan0 and
      # NM reports disconnected/connecting/connected. Only the broken state
      # (radio on, wlan0 stuck "unavailable" or missing) survives the loop.
      for _ in $(seq 25); do
        state=$(nmcli -t -f DEVICE,STATE device 2>/dev/null | grep '^wlan0:' | cut -d: -f2 || true)

        # Wifi intentionally off (e.g. exclusive-lan docked boot): nothing to fix.
        [ "$(nmcli radio wifi 2>/dev/null)" = "enabled" ] || exit 0

        case "$state" in
          ""|unavailable) sleep 1 ;;
          *) exit 0 ;;
        esac
      done

      # The phy is almost always healthy -- iwd is the party that gave up on
      # it. Restart iwd first: a fresh start enumerates a phy whose regdom
      # attached long ago, so it cannot lose the race. Reloading the module
      # here would only re-run the race (2026-09-12: it lost the rematch).
      echo "wlan0 stuck ''${state:-missing} with radio enabled; restarting iwd"
      systemctl restart iwd.service

      for _ in $(seq 10); do
        state=$(nmcli -t -f DEVICE,STATE device 2>/dev/null | grep '^wlan0:' | cut -d: -f2 || true)
        case "$state" in
          ""|unavailable) sleep 1 ;;
          *) exit 0 ;;
        esac
      done

      # Still stuck: the radio itself is bad (the old 6.17-era probe bug),
      # not just iwd's view of it. Reload the driver, then give iwd a fresh
      # start so it cannot lose the regdom race on the new phy either.
      echo "iwd restart did not help; reloading ath11k_pci"
      modprobe -r ath11k_pci || true
      sleep 1
      modprobe ath11k_pci
      sleep 3
      systemctl restart iwd.service
    '';
  };

  # Enable power management
  # Note: powertop.enable disabled - its auto-tune overrides TLP's WIFI_PWR_ON_BAT=off
  # setting, re-enabling WiFi power save which causes ath11k (QCNFA765) disconnects.
  # TLP already handles all power management; powertop conflicts with it.
  powerManagement = {
    enable = true;
    powertop.enable = false;
  };

  # Explicitly disable WiFi power save for ath11k (QCNFA765/WCN6855)
  # Belt-and-suspenders approach alongside powertop.enable = false above.
  # The ath11k driver has known stability issues with power save enabled.
  services.udev.extraRules = ''
    # Disable WiFi power save when wlan interface appears (ath11k stability fix)
    ACTION=="add", SUBSYSTEM=="net", KERNEL=="wlan*", RUN+="${pkgs.iw}/bin/iw dev %k set power_save off"
  '';

  services.upower = {
    enable = true;
    criticalPowerAction = "Hibernate";
    # Headroom for the emergency hibernate. upower's defaults (low 20 /
    # critical 5 / action 2) fire it at 2%, about 1 Wh on this pack. A
    # hibernate here takes minutes -- 28-224 s just to preallocate the image,
    # then ~24 GB written to the encrypted swapfile -- at a 12-15 W draw, so
    # 2% is a coin flip on the EC cutting power mid-write. On 2026-09-23 it
    # was cut short by a hard reboot instead, because three minutes of dark
    # screen looks like a hang. 6% is ~3 Wh, ~12 min at that draw.
    # battery-notify (nixcfg-niri) reads these same levels for its warnings.
    percentageLow = 20;
    percentageCritical = 10;
    percentageAction = 6;
  };

  services.logind = {
    # Lid action lives in host-params.nix as hostParams.desktop.lidCloseAction,
    # which drives both logind's HandleLidSwitch and niri's lid-close binding so
    # only one of them is ever armed. Setting lidSwitch here would need mkForce
    # to beat the niri module and would silently re-arm both handlers.
    # Optional: also hibernate on external power so it doesn't cook in a bag
    # lidSwitchExternalPower = "suspend-then-hibernate";

    # ThinkPad Fn+4 emits the ACPI sleep key and gets hit accidentally.
    # Ignore short presses; require a long press to suspend.
    settings.Login = {
      HandleSuspendKey = "ignore";
      HandleSuspendKeyLongPress = "suspend";
    };
  };

  # suspend-then-hibernate, as it actually behaves here (systemd 262 sleep.c,
  # checked 2026-11-16):
  # - The battery's 5% alarm (ACPI _BTP, BAT0/alarm) is armed, so systemd
  #   uses its alarm + HibernateDelaySec path, but neither half of "hibernate
  #   on low battery" works: acpi.ec_no_wakeup=1 stops the EC (which raises
  #   battery and AC events) from waking the system, and systemd decides
  #   "battery alarm woke us" from the DMI wake-up type, which is a fixed
  #   "Power Switch" on this firmware. Only the HibernateDelaySec timer
  #   ever hibernates.
  # - HibernateOnACPower = false restarts the countdown at each timer
  #   wake-up that finds AC. Unplugging can't wake the system, so the first
  #   timer wake-up after an unplug hibernates however recently it happened
  #   (11-16: closed on AC, hibernated at the 12:53 wake-up).
  # - s2h-battery-delay below sets the delay from the charge at lid close;
  #   the 3h here is only its fallback.
  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "3h";
    HibernateOnACPower = false;
  };

  # Hibernate when the battery should be down to ~15%, assuming 3 %/h --
  # 2.5x the 1.2 %/h (0.60 W of 49.5 Wh) measured after the 11-15 ASPM fix
  # -- and never later than 12 h, so a normal night never hibernates:
  # 80% -> 12 h, 40% -> 8.3 h, 20% -> 1.7 h, <= 15% -> 10 min. Runs before
  # each suspend-then-hibernate (systemd-sleep reads sleep.conf once, at
  # start, and a /run/systemd/sleep.conf.d drop-in overrides /etc's
  # sleep.conf). On AC the battery can only gain charge, so the same rule
  # stays safe if the charger is pulled while asleep.
  systemd.services.s2h-battery-delay = {
    description = "Set the suspend-then-hibernate delay from battery charge";
    wantedBy = [ "systemd-suspend-then-hibernate.service" ];
    before = [ "systemd-suspend-then-hibernate.service" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.coreutils ];
    script = ''
      pct=$(cat /sys/class/power_supply/BAT0/capacity 2>/dev/null || echo 100)
      mins=$(( (pct - 15) * 20 ))
      mins=$(( mins > 720 ? 720 : mins < 10 ? 10 : mins ))
      mkdir -p /run/systemd/sleep.conf.d
      printf '[Sleep]\nHibernateDelaySec=%smin\n' "$mins" > /run/systemd/sleep.conf.d/90-battery-delay.conf
      echo "battery $pct%: hibernate after $mins min"
    '';
  };

  # User space (compositor, lock screen) stays frozen for the whole
  # hibernate, which takes minutes here (preallocating the image took 343 s
  # on 11-14), so the screen holds a stale frame and looks hung. That has
  # twice ended in a hard reboot that threw the image away (09-23, 11-16).
  # The kernel can still drive LEDs by itself, so for the hibernate phase
  # this blanks the panel and blinks the keyboard backlight (ledtrig-timer),
  # and restores both afterwards, also after a failed attempt.
  # Blinking keyboard = hibernating, leave it alone.
  environment.etc."systemd/system-sleep/hibernate-indicator".source = pkgs.writeShellScript "hibernate-indicator" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.kmod ]}
    kbd=/sys/class/leds/tpacpi::kbd_backlight
    bl=/sys/class/backlight/amdgpu_bl1
    saved=/run/hibernate-indicator
    case "$1/''${SYSTEMD_SLEEP_ACTION:-$2}" in
      pre/hibernate)
        echo "$(cat $kbd/brightness) $(cat $bl/brightness)" > $saved
        modprobe -q ledtrig_timer
        echo timer > $kbd/trigger
        echo 0 > $bl/brightness
        ;;
      post/hibernate)
        [ -r $saved ] || exit 0
        read -r kb br < $saved
        echo none > $kbd/trigger
        echo "$kb" > $kbd/brightness
        echo "$br" > $bl/brightness
        rm -f $saved
        ;;
    esac
    exit 0
  '';

  # ── Sleep / hibernate diagnostics (added 2026-11-15) ────────────────
  # 2026-11-14: the hibernate step of suspend-then-hibernate failed in
  # create_image ("Normal pages needed: 8386171 + 1024, available pages:
  # 7249001", Error -12) although preallocation had succeeded ("Allocated
  # 6087997 pages"): ~8.8 GiB of saveable memory appeared between
  # preallocation and the snapshot, i.e. while devices were being frozen.
  # systemd's fallback (one untimed suspend) then drained the battery at
  # ~2.5 W, several times a normal s0i3 draw.
  #
  # This hook logs, for every sleep phase, the memory picture the kernel
  # starts from (GPU VRAM/GTT, zswap pool, user.slice, swap) and, after
  # each suspend, the hardware-sleep (s0i3) residency and the average
  # battery draw. A failed hibernate leaves a "pre ... suspend-after-
  # failed-hibernate" entry with the post-preallocation state.
  #   journalctl -t sleep-diag
  # pm_debug_messages adds the kernel's own PM debug lines (s2idle wakeup
  # IRQs, timing). Remove both once hibernation and sleep drain are fixed.
  environment.etc."systemd/system-sleep/sleep-diag".source = pkgs.writeShellScript "sleep-diag" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.gawk pkgs.util-linux ]}
    stamp=/run/sleep-diag.last
    bat=/sys/class/power_supply/BAT0
    act=''${SYSTEMD_SLEEP_ACTION:-$2}
    now=$(date +%s)
    e_now=$(cat $bat/energy_now 2>/dev/null || echo 0)
    ok=$(cat /sys/power/suspend_stats/success 2>/dev/null || echo 0)
    {
      echo "$1 $2 action=$act battery=$(( e_now / 1000 ))mWh $(cat $bat/status 2>/dev/null) ac=$(cat /sys/class/power_supply/AC/online 2>/dev/null)"
      if [ "$1" = post ] && [ -r $stamp ]; then
        read -r t0 e0 ok0 < $stamp
        hw=-1
        # last_hw_sleep is only refreshed by a suspend that actually entered
        # s2idle (suspend_stats/success went up), never by hibernate. A
        # suspend that fails to freeze (e.g. a running btrfs balance) leaves
        # the previous cycle's value behind.
        case $act in
          *suspend*)
            if [ "$ok" -gt "''${ok0:-$ok}" ]; then
              hw=$(cat /sys/power/suspend_stats/last_hw_sleep 2>/dev/null || echo -1)
            else
              echo "suspend did not complete: last_failed_step=$(cat /sys/power/suspend_stats/last_failed_step 2>/dev/null) errno=$(cat /sys/power/suspend_stats/last_failed_errno 2>/dev/null)"
            fi ;;
        esac
        awk -v dt=$(( now - t0 )) -v e0="$e0" -v e1="$e_now" -v hw="$hw" -v act="$act" 'BEGIN {
          if (dt <= 0) exit
          hws = hw < 0 ? "n/a" : sprintf("%.1f%% of it", 100 * hw / 1e6 / dt)
          printf "slept %.2f h (%s): hw sleep %s, battery %+.2f Wh, avg %.2f W\n",
            dt / 3600, act, hws, (e1 - e0) / 1e6, (e0 - e1) / 1e6 / (dt / 3600) }'
      fi
      awk '/^(MemFree|MemAvailable|Cached|Shmem|AnonPages|Unevictable|SwapFree|Zswap|Zswapped|Slab|SUnreclaim|PageTables):/ {
        printf "%s%d ", $1, $2 / 1024 } END { print "(MiB)" }' /proc/meminfo
      for d in /sys/class/drm/card*/device; do
        [ -r "$d/mem_info_vram_used" ] || continue
        echo "gpu vram_used=$(( $(cat $d/mem_info_vram_used) >> 20 ))MiB gtt_used=$(( $(cat $d/mem_info_gtt_used) >> 20 ))MiB"
      done
      z=/sys/kernel/debug/zswap
      [ -r $z/pool_total_size ] && echo "zswap pool=$(( $(cat $z/pool_total_size) >> 20 ))MiB stored_pages=$(cat $z/stored_pages) written_back=$(cat $z/written_back_pages) pool_limit_hit=$(cat $z/pool_limit_hit)"
      u=/sys/fs/cgroup/user.slice
      echo "user.slice current=$(( $(cat $u/memory.current) >> 20 ))MiB swap=$(( $(cat $u/memory.swap.current) >> 20 ))MiB swap.max=$(cat $u/memory.swap.max) image_size=$(( $(cat /sys/power/image_size) >> 20 ))MiB"
    } 2>&1 | logger -t sleep-diag
    [ "$1" = pre ] && echo "$now $e_now $ok" > $stamp
    exit 0
  '';
  systemd.tmpfiles.rules = [ "w /sys/power/pm_debug_messages - - - - 1" ];

  # Thinkpad power and performance management
  services.power-profiles-daemon.enable = false;
  services.tlp = {
    enable = true;
    # tlp-pd (DMS's power-profile switcher) is enabled by nixcfg-niri's
    # dms-shell module. Keep AMDGPU_ABM_LEVEL, MEM_SLEEP, PCIE_ASPM and
    # WIFI_PWR identical across _AC/_BAT/_SAV: a profile switch then can't
    # touch the hibernate/s2idle fixes.
    settings = {
      # ------------------------------------------------------------------------------
      # tlp - Parameters for power saving

      # Set to 0 to disable, 1 to enable TLP.
      # Default: 1

      TLP_ENABLE = 1;

      # Control how warnings about invalid settings are issued:
      #   0=disabled,
      #   1=background tasks (boot, resume, change of power source) report to syslog,
      #   2=shell commands report to the terminal (stderr),
      #   3=combination of 1 and 2
      # Default: 3

      #TLP_WARN_LEVEL = 3;

      # Operation mode when no power supply can be detected: AC, BAT.
      # Concerns some desktop and embedded hardware only.
      # Default: <none>

      #TLP_DEFAULT_MODE = "AC";

      # Operation mode select: 0=depend on power source, 1=always use TLP_DEFAULT_MODE
      # Note: use in conjunction with TLP_DEFAULT_MODE=BAT for BAT settings on AC.
      # Default: 0

      #TLP_PERSISTENT_DEFAULT = 0;

      # Power supply classes to ignore when determining operation mode: AC, USB, BAT.
      # Separate multiple classes with spaces.
      # Note: try on laptops where operation mode AC/BAT is incorrectly detected.
      # Default: <none>

      #TLP_PS_IGNORE = "BAT";

      # Seconds laptop mode has to wait after the disk goes idle before doing a sync.
      # Non-zero value enables, zero disables laptop mode.
      # Default: 0 (AC), 2 (BAT)

      DISK_IDLE_SECS_ON_AC = 0;
      DISK_IDLE_SECS_ON_BAT = 2;

      # Dirty page values (timeouts in secs).
      # Default: 15 (AC), 60 (BAT)

      MAX_LOST_WORK_SECS_ON_AC = 15;
      MAX_LOST_WORK_SECS_ON_BAT = 60;

      # Select a CPU scaling driver operation mode.
      # Intel CPU with intel_pstate driver:
      #   active, passive.
      # AMD Zen 2 or newer CPU with amd-pstate_driver as of kernel 6.3/6.4(*):
      #   active, passive, guided(*).
      # Default: <none>
      CPU_DRIVER_OPMODE_ON_AC = "active";
      CPU_DRIVER_OPMODE_ON_BAT = "active";

      # Select a CPU frequency scaling governor.
      # Intel CPU with intel_pstate driver or
      # AMD CPU with amd-pstate driver in active mode ('amd-pstate-epp'):
      #   performance, powersave(*).
      # Intel CPU with intel_pstate driver in passive mode ('intel_cpufreq') or
      # AMD CPU with amd-pstate driver in passive or guided mode ('amd-pstate') or
      # Intel, AMD and other CPU brands with acpi-cpufreq driver:
      #   conservative, ondemand(*), userspace, powersave, performance, schedutil(*).
      # Use tlp-stat -p to show the active driver and available governors.
      # Important:
      #   Governors marked (*) above are power efficient for *almost all* workloads
      #   and therefore kernel and most distributions have chosen them as defaults.
      #   You should have done your research about advantages/disadvantages *before*
      #   changing the governor.
      # Default: <none>

      # CPU_SCALING_GOVERNOR_ON_AC = "balance_power";
      CPU_SCALING_GOVERNOR_ON_AC = "powersave";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";

      # Set the min/max frequency available for the scaling governor.
      # Possible values depend on your CPU. For available frequencies see
      # the output of tlp-stat -p.
      # Notes:
      # - Min/max frequencies must always be specified for both AC *and* BAT
      # - Not recommended for use with the intel_pstate driver, use
      #   CPU_MIN/MAX_PERF_ON_AC/BAT below instead
      # Default: <none>

      CPU_SCALING_MIN_FREQ_ON_AC = 400000;
      CPU_SCALING_MAX_FREQ_ON_AC = 5132000;
      CPU_SCALING_MIN_FREQ_ON_BAT = 400000;
      CPU_SCALING_MAX_FREQ_ON_BAT = 1200000;

      # Set CPU energy/performance policies EPP and EPB:
      #   performance, balance_performance, default, balance_power, power.
      # Values are given in order of increasing power saving.
      # Requires:
      # * Intel CPU
      #   EPP: Intel Core i 6th gen. or newer CPU with intel_pstate driver
      #   EPB: Intel Core i 2nd gen. or newer CPU with intel_pstate driver
      #     as of kernel 5.2; alternatively module msr and
      #     x86_energy_perf_policy from linux-tools
      #   EPP and EPB are mutually exclusive: when EPP is available, Intel CPUs
      #   will not honor EPB. Only the matching feature will be applied by TLP.
      # * AMD Zen 2 or newer CPU
      #   EPP: amd-pstate driver in active mode ('amd-pstate-epp') as of kernel 6.3
      # Default: balance_performance (AC), balance_power (BAT)

      CPU_ENERGY_PERF_POLICY_ON_AC = "balance_performance";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";

      # Set Intel CPU P-state performance: 0..100 (%).
      # Limit the max/min P-state to control the power dissipation of the CPU.
      # Values are stated as a percentage of the available performance.
      # Requires Intel Core i 2nd gen. or newer CPU with intel_pstate driver.
      # Default: <none>

      # CPU_MIN_PERF_ON_AC = 0;
      # CPU_MAX_PERF_ON_AC = 100;
      # CPU_MIN_PERF_ON_BAT = 0;
      # CPU_MAX_PERF_ON_BAT = 30;

      # Set the CPU "turbo boost" (Intel) or "turbo core" (AMD) feature:
      #   0=disable, 1=allow.
      # Allows to raise the maximum frequency/P-state of some cores if the
      # CPU chip is not fully utilized and below it's intended thermal budget.
      # Note: a value of 1 does *not* activate boosting, it just allows it.
      # Default: <none>

      CPU_BOOST_ON_AC = 1;
      CPU_BOOST_ON_BAT = 0;

      # Set Intel/AMD CPU dynamic boost feature:
      #   0=disable, 1=enable.
      # Improve performance by increasing minimum P-state limit dynamically
      # whenever a task previously waiting on I/O is selected to run.
      # Requires:
      # * Intel Core i  6th gen. or newer CPU: intel_pstate driver in active mode
      # * AMD Zen 2 or newer CPU: amd-pstate driver in active mode ('amd-pstate-epp')
      #   provided by a yet unreleased kernel 6.x
      # Default: <none>

      CPU_HWP_DYN_BOOST_ON_AC = 1;
      CPU_HWP_DYN_BOOST_ON_BAT = 0;

      # Kernel NMI Watchdog:
      #   0=disable (default, saves power), 1=enable (for kernel debugging only).
      # Default: 0

      NMI_WATCHDOG = 0;

      # Select platform profile:
      #   performance, balanced, low-power.
      # Controls system operating characteristics around power/performance levels,
      # thermal and fan speed. Values are given in order of increasing power saving.
      # Note: check the output of tlp-stat -p to determine availability on your
      # hardware and additional profiles such as: balanced-performance, quiet, cool.
      # Default: <none>

      PLATFORM_PROFILE_ON_AC = "balanced";
      PLATFORM_PROFILE_ON_BAT = "low-power";

      # System suspend mode:
      #   s2idle: Idle standby - a pure software, light-weight, system sleep state,
      #   deep: Suspend to RAM - the whole system is put into a low-power state,
      #     except for memory, usually resulting in higher savings than s2idle.
      # CAUTION: changing suspend mode may lead to system instability and even
      # data loss. As for the availability of different modes on your system,
      # check the output of tlp-stat -s. If unsure, stick with the system default
      # by not enabling this.
      # Default: <none>

      MEM_SLEEP_ON_AC = "s2idle";
      MEM_SLEEP_ON_BAT = "s2idle";

      # Define disk devices on which the following DISK/AHCI_RUNTIME parameters act.
      # Separate multiple devices with spaces.
      # Devices can be specified by disk ID also (lookup with: tlp diskid).
      # Default: "nvme0n1 sda"

      DISK_DEVICES = "nvme0n1 sda";

      # Disk advanced power management level: 1..254, 255 (max saving, min, off).
      # Levels 1..127 may spin down the disk; 255 allowable on most drives.
      # Separate values for multiple disks with spaces. Use the special value 'keep'
      # to keep the hardware default for the particular disk.
      # Default: 254 (AC), 128 (BAT)

      DISK_APM_LEVEL_ON_AC = "254 254";
      DISK_APM_LEVEL_ON_BAT = "128 128";

      # Exclude disk classes from advanced power management (APM):
      #   sata, ata, usb, ieee1394.
      # Separate multiple classes with spaces.
      # CAUTION: USB and IEEE1394 disks may fail to mount or data may get corrupted
      # with APM enabled. Be careful and make sure you have backups of all affected
      # media before removing 'usb' or 'ieee1394' from the denylist!
      # Default: "usb ieee1394"

      #DISK_APM_CLASS_DENYLIST = "usb ieee1394";

      # Hard disk spin down timeout:
      #   0:        spin down disabled
      #   1..240:   timeouts from 5s to 20min (in units of 5s)
      #   241..251: timeouts from 30min to 5.5 hours (in units of 30min)
      # See 'man hdparm' for details.
      # Separate values for multiple disks with spaces. Use the special value 'keep'
      # to keep the hardware default for the particular disk.
      # Default: <none>

      #DISK_SPINDOWN_TIMEOUT_ON_AC = "0 0";
      #DISK_SPINDOWN_TIMEOUT_ON_BAT = "0 0";

      # Select I/O scheduler for the disk devices.
      # Multi queue (blk-mq) schedulers:
      #   mq-deadline(*), none, kyber, bfq
      # Single queue schedulers:
      #   deadline(*), cfq, bfq, noop
      # (*) recommended.
      # Separate values for multiple disks with spaces. Use the special value 'keep'
      # to keep the kernel default scheduler for the particular disk.
      # Notes:
      # - Multi queue (blk-mq) may need kernel boot option 'scsi_mod.use_blk_mq=1'
      #   and 'modprobe mq-deadline-iosched|kyber|bfq' on kernels < 5.0
      # - Single queue schedulers are legacy now and were removed together with
      #   the old block layer in kernel 5.0
      # Default: keep

      #DISK_IOSCHED = "mq-deadline mq-deadline";

      # AHCI link power management (ALPM) for SATA disks:
      #   min_power, med_power_with_dipm(*), medium_power, max_performance.
      # (*) recommended.
      # Multiple values separated with spaces are tried sequentially until success.
      # Default: med_power_with_dipm (AC & BAT)

      #SATA_LINKPWR_ON_AC = "med_power_with_dipm";
      #SATA_LINKPWR_ON_BAT = "med_power_with_dipm";
      SATA_LINKPWR_ON_AC = "med_power_with_dipm max_performance";
      SATA_LINKPWR_ON_BAT = "med_power_with_dipm max_performance";

      # Exclude SATA links from AHCI link power management (ALPM).
      # SATA links are specified by their host. Refer to the output of
      # tlp-stat -d to determine the host; the format is "hostX".
      # Separate multiple hosts with spaces.
      # Default: <none>

      #SATA_LINKPWR_DENYLIST = "host1";

      # Runtime Power Management for NVMe, SATA, ATA and USB disks
      # as well as SATA ports:
      #   on=disable, auto=enable.
      # Note: SATA controllers are PCIe bus devices and handled by RUNTIME_PM further
      # down.

      # Default: on (AC), auto (BAT)

      #AHCI_RUNTIME_PM_ON_AC = "on";
      #AHCI_RUNTIME_PM_ON_BAT = "auto";

      # Seconds of inactivity before disk is suspended.
      # Note: effective only when AHCI_RUNTIME_PM_ON_AC/BAT is activated.
      # Default: 15

      AHCI_RUNTIME_PM_TIMEOUT = 15;

      # Power off optical drive in UltraBay/MediaBay: 0=disable, 1=enable.
      # Drive can be powered on again by releasing (and reinserting) the eject lever
      # or by pressing the disc eject button on newer models.
      # Note: an UltraBay/MediaBay hard disk is never powered off.
      # Default: 0

      #BAY_POWEROFF_ON_AC = 0;
      #BAY_POWEROFF_ON_BAT = 0;

      # Optical drive device to power off
      # Default: sr0

      #BAY_DEVICE = "sr0";

      # Set the min/max/turbo frequency for the Intel GPU.
      # Possible values depend on your hardware. For available frequencies see
      # the output of tlp-stat -g.
      # Default: <none>

      #INTEL_GPU_MIN_FREQ_ON_AC = 0;
      #INTEL_GPU_MIN_FREQ_ON_BAT = 0;
      #INTEL_GPU_MAX_FREQ_ON_AC = 0;
      #INTEL_GPU_MAX_FREQ_ON_BAT = 0;
      #INTEL_GPU_BOOST_FREQ_ON_AC = 0;
      #INTEL_GPU_BOOST_FREQ_ON_BAT = 0;

      # AMD GPU power management.
      # Performance level (DPM): auto, low, high; auto is recommended.
      # Note: requires amdgpu or radeon driver.
      # Default: auto

      RADEON_DPM_PERF_LEVEL_ON_AC = "auto";
      RADEON_DPM_PERF_LEVEL_ON_BAT = "low";

      # Dynamic power management method (DPM): balanced, battery, performance.
      # Note: radeon driver only.
      # Default: <none>

      RADEON_DPM_STATE_ON_AC = "performance";
      RADEON_DPM_STATE_ON_BAT = "battery";

      # Graphics clock speed (profile method): low, mid, high, auto, default;
      # auto = mid on BAT, high on AC.
      # Note: radeon driver on legacy ATI hardware only (where DPM is not available).
      # Default: default

      RADEON_POWER_PROFILE_ON_AC = "default";
      RADEON_POWER_PROFILE_ON_BAT = "low";

      # amdgpu panel power savings (sysfs panel_power_savings): 0=off .. 4.
      # Default: 0 (AC), 1 (BAT), 3 (SAV)
      # Must stay 0 on this machine: a non-zero level is what caused the
      # black screen after resuming from hibernation. On this OLED panel the
      # level is sent to the display firmware (DMCUB) as CACP_SET_LEVEL. When
      # amdgpu restores the display after hibernation (or a GPU reset) it has
      # just reset that firmware and sends the level before the CACP config
      # (CACP_INIT_CONFIG only goes out later, from dm_late_init); the
      # firmware then hangs and answers nothing until it is reset again, so
      # the panel stays dark while the system runs. Reproduced 2026-11-27 on
      # kernel 7.3.4 / DMUB 8.0.101.0 with pm_test=core: level 1 dies every
      # time, level 0 never. Suspend (s2idle) is unaffected. Revisit when the
      # kernel sends the config first.
      AMDGPU_ABM_LEVEL_ON_AC = 0;
      AMDGPU_ABM_LEVEL_ON_BAT = 0;
      AMDGPU_ABM_LEVEL_ON_SAV = 0;

      # Wi-Fi power saving mode: on=enable, off=disable.
      # Default: off (AC), on (BAT)

      WIFI_PWR_ON_AC = "off";
      WIFI_PWR_ON_BAT = "off";  # Disabled to prevent ath11k driver instability

      # Disable Wake-on-LAN: Y/N.
      # Default: Y

      WOL_DISABLE = "Y";

      # Enable audio power saving for Intel HDA, AC97 devices (timeout in secs).
      # A value of 0 disables, >= 1 enables power saving.
      # Note: 1 is recommended for Linux desktop environments with PulseAudio,
      # systems without PulseAudio may require 10.
      # Default: 1

      SOUND_POWER_SAVE_ON_AC = 0;
      SOUND_POWER_SAVE_ON_BAT = 1;

      # PCIe Active State Power Management (ASPM):
      #   default(*), performance, powersave, powersupersave.
      # (*) keeps BIOS ASPM defaults (recommended)
      # Default: <none>

      # Keep the BIOS defaults. "powersave" (BAT) clears the L1.1/L1.2
      # substates the BIOS enables on the WLAN (02:00.0) and NVMe (03:00.0)
      # links, and "performance" (AC) disables ASPM outright. 2026-11-15
      # amd-s2idle on battery: powersave = 97.4% hw sleep, 0.83 W (5 min);
      # default = 99.1% hw sleep, 0.60 W (15 min). The tool also flags any
      # override as a failed s2idle prerequisite.
      PCIE_ASPM_ON_AC = "default";
      PCIE_ASPM_ON_BAT = "default";

      # Runtime Power Management for PCIe bus devices: on=disable, auto=enable.
      # Default: on (AC), auto (BAT)

      #RUNTIME_PM_ON_AC = "on";
      #RUNTIME_PM_ON_BAT = "auto";

      # Exclude listed PCIe device adresses from Runtime PM.
      # Note: this preserves the kernel driver default, to force a certain state
      # use RUNTIME_PM_ENABLE/DISABLE instead.
      # Separate multiple addresses with spaces.
      # Use lspci to get the adresses (1st column).
      # Default: <none>

      #RUNTIME_PM_DENYLIST = "11:22.3 44:55.6";

      # Exclude PCIe devices assigned to the listed drivers from Runtime PM.
      # Note: this preserves the kernel driver default, to force a certain state
      # use RUNTIME_PM_ENABLE/DISABLE instead.
      # Separate multiple drivers with spaces.
      # Default: "mei_me nouveau radeon", use "" to disable completely.

      #RUNTIME_PM_DRIVER_DENYLIST = "mei_me nouveau radeon";

      # Permanently enable/disable Runtime PM for listed PCIe device addresses
      # (independent of the power source). This has priority over all preceding
      # Runtime PM settings. Separate multiple addresses with spaces.
      # Use lspci to get the adresses (1st column).
      # Default: <none>

      #RUNTIME_PM_ENABLE = "11:22.3";
      #RUNTIME_PM_DISABLE = "44:55.6";

      # Set to 0 to disable, 1 to enable USB autosuspend feature.
      # Default: 1

      USB_AUTOSUSPEND = "0";

      # Exclude listed devices from USB autosuspend (separate with spaces).
      # Use lsusb to get the ids.
      # Note: input devices (usbhid) and libsane-supported scanners are excluded
      # automatically.
      # Default: <none>

      #USB_DENYLIST = "1111:2222 3333:4444";

      # Exclude audio devices from USB autosuspend:
      #   0=do not exclude, 1=exclude.
      # Default: 1

      USB_EXCLUDE_AUDIO = 1;

      # Exclude bluetooth devices from USB autosuspend:
      #   0=do not exclude, 1=exclude.
      # Default: 0

      USB_EXCLUDE_BTUSB = 0;

      # Exclude phone devices from USB autosuspend:
      #   0=do not exclude, 1=exclude (enable charging).
      # Default: 0

      USB_EXCLUDE_PHONE = 0;

      # Exclude printers from USB autosuspend:
      #   0=do not exclude, 1=exclude.
      # Default: 1

      USB_EXCLUDE_PRINTER = 1;

      # Exclude WWAN devices from USB autosuspend:
      #   0=do not exclude, 1=exclude.
      # Default: 0

      USB_EXCLUDE_WWAN = 0;

      # Allow USB autosuspend for listed devices even if already denylisted or
      # excluded above (separate with spaces). Use lsusb to get the ids.
      # Default: 0

      #USB_ALLOWLIST = "1111:2222 3333:4444";

      # Set to 1 to disable autosuspend before shutdown, 0 to do nothing
      # Note: use as a workaround for USB devices that cause shutdown problems.
      # Default: 0

      #USB_AUTOSUSPEND_DISABLE_ON_SHUTDOWN = 0;

      # Restore radio device state (Bluetooth, WiFi, WWAN) from previous shutdown
      # on system startup: 0=disable, 1=enable.
      # Note: the parameters DEVICES_TO_DISABLE/ENABLE_ON_STARTUP/SHUTDOWN below
      # are ignored when this is enabled.
      # Default: 0

      #RESTORE_DEVICE_STATE_ON_STARTUP = 0;

      # Radio devices to disable on startup: bluetooth, nfc, wifi, wwan.
      # Separate multiple devices with spaces.
      # Default: <none>

      #DEVICES_TO_DISABLE_ON_STARTUP="bluetooth nfc wifi wwan"

      # Radio devices to enable on startup: bluetooth, nfc, wifi, wwan.
      # Separate multiple devices with spaces.
      # Default: <none>

      #DEVICES_TO_ENABLE_ON_STARTUP = "wifi";

      # Radio devices to disable on shutdown: bluetooth, nfc, wifi, wwan.
      # Note: use as a workaround for devices that are blocking shutdown.
      # Default: <none>

      #DEVICES_TO_DISABLE_ON_SHUTDOWN = "bluetooth nfc wifi wwan"];

      # Radio devices to enable on shutdown: bluetooth, nfc, wifi, wwan.
      # (to prevent other operating systems from missing radios).
      # Default: <none>

      #DEVICES_TO_ENABLE_ON_SHUTDOWN = "wwan";

      # Radio devices to enable on AC: bluetooth, nfc, wifi, wwan.
      # Default: <none>

      #DEVICES_TO_ENABLE_ON_AC = "bluetooth nfc wifi wwan";

      # Radio devices to disable on battery: bluetooth, nfc, wifi, wwan.
      # Default: <none>

      #DEVICES_TO_DISABLE_ON_BAT = "bluetooth nfc wifi wwan";

      # Radio devices to disable on battery when not in use (not connected):
      #   bluetooth, nfc, wifi, wwan.
      # Default: <none>

      #DEVICES_TO_DISABLE_ON_BAT_NOT_IN_USE = "bluetooth nfc wifi wwan";

      # Battery Care -- Charge thresholds
      # Charging starts when the charger is connected and the charge level
      # is below the start threshold. Charging stops when the charge level
      # is above the stop threshold.
      # Required hardware: Lenovo ThinkPads and select other laptop brands
      # are driven via specific plugins
      # - Active plugin and support status are shown by tlp-stat -b
      # - Vendor specific threshold levels are shown by tlp-stat -b, some
      #   laptops support only 1 (on)/ 0 (off) instead of a percentage level
      # - When your hardware supports a start *and* a stop threshold, you must
      #   specify both, otherwise TLP will refuse to apply the single threshold
      # - When your hardware supports only a stop threshold, set the start
      #   value to 0
      # - Older ThinkPads may require an external kernel module, refer to the
      #   output of tlp-stat -b
      # For further explanation and vendor specific details refer to
      # - https://linrunner.de/tlp/settings/battery.html
      # - https://linrunner.de/tlp/settings/bc-vendors.html

      # BAT0: Primary / Main / Internal battery
      # Note: also use for batteries BATC, BATT and CMB0
      # Default: <none>

      # Charge thresholds for BAT0 are set below, gated on the
      # `thinkpad-battery-charge-to-full` host param.

      # BAT1: Secondary / Ultrabay / Slice / Replaceable battery
      # Note: primary on some laptops
      # Default: <none>

      # Battery charge level below which charging will begin.
      #START_CHARGE_THRESH_BAT1 = 75;
      # Battery charge level above which charging will stop.
      #STOP_CHARGE_THRESH_BAT1 = 80;

      # Restore charge thresholds when AC is unplugged: 0=disable, 1=enable.
      # Default: 0

      #RESTORE_THRESHOLDS_ON_BAT = 1;

      # Control battery care drivers: 0=disable, 1=enable.
      # Default: 1 (all)

      #NATACPI_ENABLE = 1;
      #TPACPI_ENABLE = 1;
      #TPSMAPI_ENABLE = 1;

      # ------------------------------------------------------------------------------
      # tlp-rdw - Parameters for the radio device wizard

      # Possible devices: bluetooth, wifi, wwan.
      # Separate multiple radio devices with spaces.
      # Default: <none> (for all parameters below)

      # Radio devices to disable on connect.

      #DEVICES_TO_DISABLE_ON_LAN_CONNECT = "wifi wwan";
      #DEVICES_TO_DISABLE_ON_WIFI_CONNECT = "wwan";
      #DEVICES_TO_DISABLE_ON_WWAN_CONNECT = "wifi";

      # Radio devices to enable on disconnect.

      #DEVICES_TO_ENABLE_ON_LAN_DISCONNECT = "wifi wwan";
      #DEVICES_TO_ENABLE_ON_WIFI_DISCONNECT = "";
      #DEVICES_TO_ENABLE_ON_WWAN_DISCONNECT = "";

      # Radio devices to enable/disable when docked.

      #DEVICES_TO_ENABLE_ON_DOCK = "";
      #DEVICES_TO_DISABLE_ON_DOCK = "";

      # Radio devices to enable/disable when undocked.

      #DEVICES_TO_ENABLE_ON_UNDOCK = "wifi";
      #DEVICES_TO_DISABLE_ON_UNDOCK = "";

      # Restore charge thresholds when AC is unplugged, ensuring any
      # temporary overrides (e.g. from `tlp fullcharge`) get reverted.
      RESTORE_THRESHOLDS_ON_BAT = 1;

      # The following prevents the battery from charging fully to
      # preserve lifetime. Run `tlp fullcharge` to temporarily force
      # full charge.
      # https://linrunner.de/tlp/faq/battery.html#how-to-choose-good-battery-charge-thresholds
    } // (if config.hostParams.system.thinkpad-battery-charge-to-full then {
      ## START can't be above 99
      START_CHARGE_THRESH_BAT0 = 99;
      STOP_CHARGE_THRESH_BAT0 = 100;
    } else {
      START_CHARGE_THRESH_BAT0 = 79;
      STOP_CHARGE_THRESH_BAT0 = 81;
    });
  };
}

