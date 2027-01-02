{ config, lib, pkgs, inputs, ... }:
{
  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?

  # Keep the Valve Index for SteamVR even while it can't say what it is. After sleep the NVIDIA
  # driver gives its DisplayPort a made-up 640x480 monitor, no longer marked as a headset, but niri
  # still knows it by the Index's name. So the "Nvidia 0x0000 Unknown" rule in niri.nix doesn't
  # match, and niri moved the whole desktop there. niri-flake's settings don't have drm-lease yet.
  nixcfg-niri.desktop.niriExtraConfig = ''
    output "Valve Corporation Index HMD 0x92B574CE" {
        drm-lease
    }
  '';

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
      mullvad.enable = true;
      kdeconnect.enable = true;
      connection-sharing.enable = true;
    };
    hardware = {
      gfx-nvidia.enable = true;
      gfx-intel.enable = true;
      laptop.enable = true;
      udev-rules.enable = true;
      openrgb = {
        enable = true;
        motherboard = "intel";
        color = "00FF77"; # aquamarine
      };
      keyboard-debounce.enable = true;
      spacenavd.enable = true;
    };
    programs = {
      android.enable = true;
      flatpak = {
        enable = true;
        # People in the room hear VR games on the TV/receiver too.
        steamvrAudioMirror = true;
      };
      flox.enable = true;
      switchyard.enable = true;
    };
    services = {
      nfs-mounts.enable = config.hostParams.services.nfs-mounts.enable;
    };
  };

  imports =
    [
      ./disk-config-btrfs.nix
      ./steam-fix.nix

      # user specific
      ./user.nix

      # display
      ./kanshi.nix
      ../../desktop/niri/user-window-rules.nix
      ../../desktop/niri/user-overrides.nix
    ];

  networking = {
    networkmanager = {
      enable = true;
    };
  };

  # --------------------------------------------------------------------------------------
  # Boot
  # --------------------------------------------------------------------------------------

  boot.loader = {
    timeout = 75;

    systemd-boot = {
      enable = true;
      configurationLimit = 4;
      consoleMode = "max";

      # No `windows` / `edk2-uefi-shell` entries: they start the EDK2 shell, which is unsigned, so
      # the firmware refuses it with Secure Boot on (see cachyos-eac below). Windows' boot files
      # are copied onto this ESP instead (sync-windows-boot-manager below), where systemd-boot's
      # built-in "Windows Boot Manager" entry finds them; the firmware verifies bootmgfw.efi
      # against Microsoft's keys in db.
      #
      # With hostParams.system.windowsBootEntry off, hide that entry but leave the files alone.
      # auto-entries covers only systems systemd-boot finds by itself, not the NixOS generations
      # or "Reboot Into Firmware Interface". NixOS has no option for it, but rewrites loader.conf
      # just before running this, so turning the entry back on needs no cleanup.
      extraInstallCommands = lib.mkIf (!config.hostParams.system.windowsBootEntry.enable) ''
        echo "auto-entries no" >> /boot/loader/loader.conf
      '';
    };

    efi = {
      canTouchEfiVariables = true;
      # assuming /boot is the mount point of the  EFI partition in NixOS (as the installation section recommends).
      efiSysMountPoint = "/boot";
    };

    # grub = {
    #   # despite what the configuration.nix manpage seems to indicate,
    #   # as of release 17.09, setting device to "nodev" will still call
    #   # `grub-install` if efiSupport is true
    #   # (the devices list is not used by the EFI grub install,
    #   # but must be set to some value in order to pass an assert in grub.nix)
    #   devices = [ "nodev" ];
    #   efiSupport = true;
    #   enable = true;
    #   # set $FS_UUID to the UUID of the EFI partition
    #   extraEntries = ''
    #     menuentry "Windows" {
    #       insmod part_gpt
    #       insmod fat
    #       insmod search_fs_uuid
    #       insmod chain
    #       search --fs-uuid --set=root $FS_UUID
    #       chainloader /EFI/Microsoft/Boot/bootmgfw.efi
    #     }
    #   '';
    #   useOSProber = true;
    # };
  };

  ## Settings that supposedly increase gaming perf and prevent HDMI audio dropouts during gaming
  boot.kernelParams = [
    "preempt=full"    # Realitime latency
    "nohz_full=all"   # Reduce latency for realtime apps
    "threadirqs"      # forces most interrupt handlers to run in a threaded context, thus reducing input latency.
    # "video=3840x2160@60"
    # "video=efifb"
  ];

  # Kernel: CachyOS's prebuilt, CachyOS-signed EAC kernel (nix-cachyos-kernel's cachyos-eac), so
  # Easy Anti-Cheat Linux v2 (Fortnite) can verify the boot chain. The module sets
  # boot.kernelPackages, installs CachyOS's signed systemd-boot, and adds lockdown=integrity,
  # module.sig_enforce=1, intel_iommu=on and kexec off. It asserts there are no kernel patches and
  # no out-of-tree modules besides CachyOS's signed NVIDIA one. Lockdown also rules out hibernation
  # and raw MSR / IO-port access.
  # The module inhibits a live `switch` between this and any other kernel: use `nix run .#boot`
  # and reboot.
  # Secure Boot: the firmware db needs the CachyOS EAC CA alongside Microsoft's keys. Never sign
  # the kernel or systemd-boot with sbctl; EAC rejects a boot that was also verified by your key.
  cachyos-eac.enable = true;
  services.epic-eac.enable = true;

  # cachyos-eac sets systemd.package to systemd from *its own* (newer) nixpkgs with the signed
  # systemd-boot swapped in. Our nixpkgs' NixOS systemd module appends systemd-search-path.patch
  # to whatever systemd.package is (its "HORRIBLE HACK" `apply`), and the newer systemd already
  # contains that change, so the patch phase fails. Do the same signed systemd-boot swap on our
  # own systemd, which that patch is written for. Revisit once our nixpkgs drops the hack.
  systemd.package = lib.mkForce (pkgs.systemd.overrideAttrs (old: {
    postInstall = (old.postInstall or "") + ''
      rm -rf $out/lib/systemd/boot/efi
      install -Dm644 \
        ${pkgs.cachyosKernels.systemd-boot-cachyos-signed}/systemd-bootx64.efi \
        $out/lib/systemd/boot/efi/systemd-bootx64.efi
    '';
  }));

  # Before `switch` or `boot` installs a generation, check the firmware will accept it: its
  # systemd-boot and kernel must be signed by the CachyOS EAC CA, and that CA must be in the
  # firmware's db. systemd-boot is one binary on the ESP shared by every generation, so one signed
  # with a key the firmware doesn't trust (e.g. CachyOS rotating its CA in a `nix flake update`)
  # would make every boot entry fail, not just the new one. Skipped with Secure Boot off.
  system.preSwitchChecks.cachyosEacSecureBoot =
    let
      ca = pkgs.cachyosKernels.cachyos-eac-signing-key;
      bootloader = "${config.systemd.package}/lib/systemd/boot/efi/systemd-bootx64.efi";
      kernel = "${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile}";
      od = "${pkgs.coreutils}/bin/od";
      tr = "${pkgs.coreutils}/bin/tr";
      sbverify = "${pkgs.sbsigntool}/bin/sbverify";
    in
    lib.mkIf config.cachyos-eac.enable ''
      case "''${2-}" in
        switch|boot) ;;
        *) exit 0 ;;  # test and dry-activate don't install the bootloader
      esac

      vars=/sys/firmware/efi/efivars
      secureboot=$vars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c
      db=$vars/db-d719b2cb-3d3a-4596-a3bc-dad00e67656f
      if [[ ! -r $secureboot || $(${od} -An -tu1 -j4 -N1 "$secureboot" | ${tr} -d ' ') != 1 ]]; then
        echo "Secure Boot is off; not checking the CachyOS EAC signing chain"
        exit 0
      fi

      echo "Checking the new bootloader and kernel against Secure Boot db..."
      for file in ${bootloader} ${kernel}; do
        if ! ${sbverify} --cert ${ca}/cachyos-eac-ca.crt "$file" >/dev/null 2>&1; then
          echo "error: $file is not signed by the CachyOS EAC CA (${ca})."
          echo "The firmware would refuse it with Secure Boot on."
          echo "NIXOS_NO_CHECK=1 skips this check."
          exit 1
        fi
      done

      hex() { ${od} -An -v -tx1 "$1" | ${tr} -d ' \n'; }
      if [[ $(hex "$db") != *"$(hex ${ca}/cachyos-eac-ca.der)"* ]]; then
        echo "error: the firmware's Secure Boot db lacks the CachyOS EAC CA that signs this"
        echo "generation's bootloader and kernel (${ca}; did CachyOS change its key?)."
        echo "Installing it would leave every boot entry unbootable with Secure Boot on."
        echo "Add the CA to db first, keeping the existing keys, then run the switch again:"
        echo "  sudo install -Dm644 ${ca}/cachyos-eac-ca.der /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der"
        echo "  sudo sbctl enroll-keys --append --partial db --custom --ignore-immutable"
        echo "NIXOS_NO_CHECK=1 skips this check."
        exit 1
      fi
      echo "ok"
    '';

  environment.systemPackages = [
    pkgs.sbctl

    # Epic's native Linux launcher: it installs Fortnite and Epic's EAC service (which
    # services.epic-eac prepares NixOS for) and runs the game through GE-Proton. nixpkgs packages
    # it from Epic's .deb inside Steam's runtime env, with the host /tmp (privateTmp = false), as
    # the EAC installer fails with code 203 under a private /tmp. Our nixpkgs pin predates that
    # package, so build nix-cachyos-kernel's nixpkgs copy of it against our pkgs. Use
    # pkgs.epic-games-launcher instead once our nixpkgs has it.
    (pkgs.callPackage
      "${inputs.nix-cachyos-kernel.inputs.nixpkgs}/pkgs/by-name/ep/epic-games-launcher/package.nix"
      {
        # Games inherit the launcher's environment. Without these, Fortnite's D3D12 picked the
        # Intel UHD 630 (gfx-intel; Proton reports it with 23.9 GB "dedicated" memory) over the
        # RTX 3080, fell back to the ES3_1 mobile renderer, and showed a white window on the
        # NVIDIA-connected display. Hide every non-NVIDIA GPU from DXGI (DXVK) and D3D12
        # (vkd3d-proton); both match substrings of the Vulkan device name.
        extraEnv = {
          DXVK_FILTER_DEVICE_NAME = "NVIDIA";
          VKD3D_FILTER_DEVICE_NAME = "NVIDIA";
        };
      })
  ];

  # Copy Windows Boot Manager (\EFI\Microsoft) from the Windows ESP on the other disk to /boot, so
  # systemd-boot shows its built-in Windows entry. systemd-boot only detects bootmgfw.efi on its
  # own ESP and can't start a file on another partition, and the old EDK2-shell chainload doesn't
  # pass Secure Boot. Runs at every boot to pick up Windows Update's boot manager changes.
  # `--update` never overwrites a file that is newer on /boot, in case Windows (started from this
  # copy) updates the copy itself. C: is not BitLocker-encrypted, so starting bootmgfw.efi from
  # another ESP doesn't trigger a recovery-key prompt.
  systemd.services.sync-windows-boot-manager =
    let
      windowsEsp = "/dev/disk/by-partuuid/5cb2ea4c-1d81-446a-9d55-5102a677f9fc";
    in
    lib.mkIf config.hostParams.system.windowsBootEntry.enable {
      description = "Copy Windows Boot Manager from the Windows ESP to /boot";
      wantedBy = [ "multi-user.target" ];
      unitConfig = {
        ConditionPathExists = windowsEsp;
        RequiresMountsFor = [ "/boot" ];
      };
      path = [ pkgs.util-linux pkgs.rsync ];
      serviceConfig = {
        Type = "oneshot";
        PrivateMounts = true;
        PrivateTmp = true;
      };
      script = ''
        mkdir -p /tmp/windows-esp
        mount -t vfat -o ro ${windowsEsp} /tmp/windows-esp
        mkdir -p /boot/EFI/Microsoft
        rsync --recursive --times --update --modify-window=1 \
          /tmp/windows-esp/EFI/Microsoft/ /boot/EFI/Microsoft/
        umount /tmp/windows-esp
      '';
    };

  # sbctl (above) for Secure Boot key enrollment, with the CachyOS EAC CA where
  # `sbctl enroll-keys --custom` picks it up (the path CachyOS's cachyos-eac-signing-key uses).
  # It must be a regular file (`C`, a copy), not a symlink: sbctl 0.18's GetCustomCerts skips
  # anything that isn't a regular file, so a symlinked CA is silently left out of db.
  systemd.tmpfiles.rules = [
    "d /var/lib/sbctl 0700 root root -"
    "d /var/lib/sbctl/keys 0700 root root -"
    "C /var/lib/sbctl/keys/custom/db/cachyos-eac-ca.der - - - - ${pkgs.cachyosKernels.cachyos-eac-signing-key}/cachyos-eac-ca.der"
  ];

  # --------------------------------------------------------------------------------------
  # Hardware specific
  # --------------------------------------------------------------------------------------

  # -------
  # OpenRGB
  # -------

  boot.kernelModules = [ "i2c-dev" "snd-hda-intel" "kvm-intel" ];

  hardware.i2c.enable = true;

  ## Experimental

  nix.settings.extra-platforms = [ "i686-linux" ];
  nix.settings.sandbox = true;
  boot.binfmt.emulatedSystems = [ "i686-linux" ];
  # boot.kernel.sysctl."abi.vsyscall32" = 1;

  systemd.services.fix-console-fb = {
    description = "Set frambuffer resolution";
    wantedBy = [ "multi-user.target" ];
    before = [ "getty@tty1.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.fbset}/bin/fbset -g 3840 2160 3840 2160 32";
    };
  };

  # Watchdog for known-latent btrfs extent-tree damage on /: fails the unit if any device stat counter becomes non-zero.
  systemd.services.btrfs-device-stats-check = {
    description = "Check btrfs device error counters on /";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.btrfs-progs}/bin/btrfs device stats -c /";
    };
  };
  systemd.timers.btrfs-device-stats-check = {
    description = "Weekly btrfs device stats check on /";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
    };
  };

  # --------------------------------------------------------------------------------------
  # Shared Steam library: NTFS partition "Games" (D: in Windows)
  # --------------------------------------------------------------------------------------

  # In-kernel ntfs3 driver. No "force" option on purpose: if Windows leaves the volume dirty
  # (crash / forced power-off) it mounts read-only instead of risking damage.
  # Proton prefixes (steamapps/compatdata) stay on btrfs via a symlink - see ~/STEAM-MIGRATION.md.
  fileSystems."/mnt/games" = {
    device = "/dev/disk/by-partlabel/Games";
    fsType = "ntfs3";
    options = [ "uid=1000" "gid=100" "umask=022" "windows_names" "nofail" "x-systemd.device-timeout=10s" ];
  };

  # Flatpak Steam only sees paths granted in its overrides; merged with the list in modules/programs/flatpak.
  # Grant library drives one by one: the Flathub launcher refuses to start with "host", "home" or ~ access.
  services.flatpak.overrides."com.valvesoftware.Steam".Context.filesystems = [ "/mnt/games" ];

  # SteamVR's vrcompositor-launcher.sh looks for the Legacy Steam Runtime only in the main
  # library and in $STEAM_COMPAT_LIBRARY_PATHS. Steam doesn't set that variable for SteamVR,
  # and Steam refuses to move or uninstall the tool ("Missing shared content"). Without it,
  # the compositor exits ("relaunched under the SteamRT3 legacy stub...") and SteamVR shows error 303.
  # Steam still sets its own value for each game launch.
  services.flatpak.overrides."com.valvesoftware.Steam".Environment.STEAM_COMPAT_LIBRARY_PATHS =
    "/home/${config.hostParams.user.username}/.local/share/Steam/steamapps:/mnt/games/SteamLibrary/steamapps";

  # The Index's speakers are a DisplayPort audio device on the GPU's HDA controller, next to the
  # TV's HDMI audio. The stock ALSA card profiles open only one HDMI/DP output at a time (the TV), so
  # the headset had no sink, and SteamVR left game audio on the TV/receiver. This profile opens all
  # four outputs at once. NVIDIA hands out the PCMs (3/7/8/9 = hdmi-stereo, -extra1..3) as displays
  # connect, so the TV and headset can swap PCMs between boots, and all four are always open.
  # The mappings are copied from PipeWire's default.conf; the single-output profiles stay available.
  services.pipewire.wireplumber.extraConfig."60-nvidia-all-hdmi-outputs" = {
    "monitor.alsa.rules" = [
      {
        matches = [ { "device.vendor.id" = "0x10de"; "device.api" = "alsa"; } ];
        actions.update-props."device.profile-set" = toString (pkgs.writeText "nvidia-all-hdmi.conf" ''
          [General]
          auto-profiles = yes

          [Mapping hdmi-stereo]
          description = Digital Stereo (HDMI)
          device-strings = hdmi:%f
          paths-output = hdmi-output-0
          channel-map = left,right
          priority = 9
          direction = output

          [Mapping hdmi-stereo-extra1]
          description = Digital Stereo (HDMI 2)
          device-strings = hdmi:%f,1
          paths-output = hdmi-output-1
          channel-map = left,right
          priority = 7
          direction = output

          [Mapping hdmi-stereo-extra2]
          description = Digital Stereo (HDMI 3)
          device-strings = hdmi:%f,2
          paths-output = hdmi-output-2
          channel-map = left,right
          priority = 7
          direction = output

          [Mapping hdmi-stereo-extra3]
          description = Digital Stereo (HDMI 4)
          device-strings = hdmi:%f,3
          paths-output = hdmi-output-3
          channel-map = left,right
          priority = 7
          direction = output

          [Profile output:hdmi-stereo+output:hdmi-stereo-extra1+output:hdmi-stereo-extra2+output:hdmi-stereo-extra3]
          description = Digital Stereo (all HDMI/DP outputs)
          output-mappings = hdmi-stereo hdmi-stereo-extra1 hdmi-stereo-extra2 hdmi-stereo-extra3
          priority = 10000
        '');
      }
    ];
  };
}

