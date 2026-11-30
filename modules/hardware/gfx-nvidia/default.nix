{ config, lib, pkgs, ... }:
let userParams = config.hostParams.user; in

# See: https://nixos.wiki/wiki/Nvidia

## @IMPORTANT NOTE: On Hybrid setup:
## - Internal display is driven by intel GPU
## - External display is driven by nvidia GPU
## - Rendering on intel and offloading to nvidia is slow on external monitors, especially high resolution ones.
## - Rendering on nvidia and offloading to intel is slow on laptop monitor, but tolerable
## - SO, make sure window manager is using discrete nvidia GPU to render

# BIOS hybrid/discrete GPU
# intel modules loaded/not loaded
# AQ_DRM_DEVICES = "/dev/dri/card1:/dev/dri/card0", AQ_DRM_DEVICES = "/dev/dri/card1", AQ_DRM_DEVICES = "/dev/dri/card0";

# hybrid, modules loaded, "/dev/dri/card0:/dev/dri/card1"
#  - Hyprland works at all with external monitor
#  - Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  - Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  x Chromium-based apps use GPU
#  - GPU-based apps work at all
#  ? chrome hardware-based video encoding (e.g. filters on google meet)

# hybrid, modules loaded, "/dev/dri/card1:/dev/dri/card0"
#  - Hyprland works at all with external monitor
#  x Hyprland performance/animations smooth on external monitor
#  ~ Laptop display DPMS works
#  - Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  - Chromium-based apps use GPU
#  - GPU-based apps work at all

# hybrid, modules loaded, "/dev/dri/card0"
#  - Hyprland works at all with external monitor
#  - Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  - Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  x Chromium-based apps use GPU
#  - GPU-based apps work at all

# hybrid, modules loaded, "/dev/dri/card1"
#  x Hyprland works at all with external monitor
#  x Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  - Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  - Chromium-based apps use GPU
#  - GPU-based apps work at all

# hybrid, modules UNLOADED, "/dev/dri/card1"
#  - Hyprland works at all with external monitor
#  x Hyprland works at all with laptop display
#  - Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  x Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  - Chromium-based apps use GPU
#  - GPU-based apps work at all

# hybrid, modules UNLOADED, "/dev/dri/card0"
#  x Hyprland works at all with external monitor
#  x Hyprland works at all with laptop display
#  - Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  x Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  x Chromium-based apps use GPU
#  x GPU-based apps work at all

# hybrid, modules UNLOADED, "/dev/dri/card1:/dev/dri/card0"
#  - Hyprland works at all with external monitor
#  x Hyprland works at all with laptop display
#  x Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  x Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  x  Chromium-based apps use GPU
#  x  GPU-based apps work at all

# hybrid, modules UNLOADED, "/dev/dri/card0:/dev/dri/card1"
#  -  Hyprland works at all with external monitor
#  x  Hyprland works at all with laptop display
#  x  Hyprland performance/animations smooth on external monitor
#  x  Laptop display DPMS works
#  x  Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  x  Chromium-based apps use GPU
#  x  GPU-based apps work at all

# discrete, modules loaded, "/dev/dri/card0:/dev/dri/card1"
#   Hyprland works at all with external monitor
#   Hyprland performance/animations smooth on external monitor
#   Laptop display DPMS works
#   Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#   Chromium-based apps use GPU
#   GPU-based apps work at all

# discrete, modules loaded, "/dev/dri/card1:/dev/dri/card0"
#   Hyprland works at all with external monitor
#   Hyprland performance/animations smooth on external monitor
#   Laptop display DPMS works
#   Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#   Chromium-based apps use GPU
#   GPU-based apps work at all

# discrete, modules loaded, "/dev/dri/card0"
#   Hyprland works at all with external monitor
#   Hyprland performance/animations smooth on external monitor
#   Laptop display DPMS works
#   Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#   Chromium-based apps use GPU
#   GPU-based apps work at all

## !!!! SOLUTION
# discrete, modules loaded, "/dev/dri/card1"
#  - Hyprland works at all with external monitor
#  - Hyprland performance/animations smooth on external monitor
#  - Laptop display DPMS works
#  x Intel GPU used for basic rendering, with NVIDIA used for offload/special cases
#  - Chromium-based apps use GPU
#  - GPU-based apps work at all

let
  cfg = config.nixcfg.hardware.gfx-nvidia;
in
{
  key = "nixcfg/hardware/gfx-nvidia";

  # hostParams.gpu.nvidia.driver = "nvdriver": QuixiAI's Rust kernel driver
  # in place of NVIDIA's. Everything only that mode needs lives there; the
  # settings below that differ between the two branch on `nvdriver`.
  imports = [ ./nvdriver.nix ];

  options.nixcfg.hardware.gfx-nvidia = {
    enable = lib.mkEnableOption "NVIDIA GPU support";

    driver = lib.mkOption {
      type = lib.types.str;
      default = "latest";
      example = "legacy_580";
      description = ''
        Attribute of boot.kernelPackages.nvidiaPackages to build the driver
        from. Maxwell, Pascal and Volta GPUs need "legacy_580": 580 is the
        last branch that supports them, and the open kernel modules never did
        (set hardware.nvidia.open = false too; nixos-hardware's per-generation
        modules already do).
      '';
    };

    primeMode = lib.mkOption {
      type = lib.types.enum [ "reverse-sync" "offload" ];
      default = "reverse-sync";
      description = ''
        PRIME mode on Intel+NVIDIA hybrids (hostParams.gpu.intel.enable).
        "reverse-sync" suits laptops whose external outputs hang off the
        dGPU (ThinkPad P16). "offload" suits laptops whose outputs are all
        wired to the iGPU (Dell XPS 15 9560): everything renders on Intel
        and the dGPU runs only what is launched through `nvidia-offload`.
      '';
    };
  };

  config = lib.mkIf cfg.enable (let
    usingIntel = config.hostParams.gpu.intel.enable == true;
    offloadMode = usingIntel && cfg.primeMode == "offload";
    disableIntelModules = config.hostParams.gpu.intel.enable == false && config.hostParams.gpu.intel.disableModules == true;
    truecrack-cuda = pkgs.callPackage ../../../pkgs/truecrack-cuda { };
    # package = config.boot.kernelPackages.nvidiaPackages.beta;
    # package = config.boot.kernelPackages.nvidiaPackages.stable;
    # The nixpkgs#576397 builder.sh backport (split patchelf --set-rpath /
    # --interpreter, nixpkgs#576412) was dropped once the 2026-11-02 bump
    # brought the upstream fix.
    #
    # Under nvdriver, the release nvidia_rs answers to, whatever `driver`
    # says (see ./nvdriver.nix).
    nvdriver = config.hostParams.gpu.nvidia.driver == "nvdriver";
    package = if nvdriver then cfg.nvdriver.package
      else config.boot.kernelPackages.nvidiaPackages.${cfg.driver};
    # nixpkgs' nvidia-{suspend,hibernate,resume} services are in use, rather
    # than the in-kernel PM notifier.
    classicSleepServices = config.hardware.nvidia.powerManagement.enable
      && !config.hardware.nvidia.powerManagement.kernelSuspendNotifier;
  in {
    services.lact.enable = true;

    # The NVIDIA dGPU drives all external display outputs on this hardware
    # (HDMI + the Thunderbolt/USB4 dock's DisplayPort). With the open kernel
    # modules (GSP firmware) the GPU sometimes fails its first GSP boot at
    # startup -- "WPR2 already up" / "RmInitAdapter failed" -- which makes
    # nvidia_drm's one-shot KMS init fail with "Failed to allocate
    # NvKmsKapiDevice". The result is no NVIDIA DRM card node, so external
    # monitors stay dark even though the internal (Intel) panel and the dock's
    # USB audio/ethernet all work. The GPU's resource manager recovers on its
    # own shortly after boot, but nvidia_drm never retries KMS -- a one-time
    # reload of nvidia_drm once the GPU is healthy brings the card up.
    #
    # This service detects a missing NVIDIA DRM card, waits for the GPU to
    # become healthy (nvidia-smi succeeds), then reloads nvidia_drm. It runs
    # before the display manager so the external monitor is present at login.
    # On a normal boot the card already exists, so it detects it and exits
    # immediately -- a no-op on healthy hosts/boots.
    #
    # Not under nvdriver, which loads no nvidia_drm to recover.
    systemd.services.nvidia-drm-kms-recover = lib.mkIf (!nvdriver) {
      description = "Recover nvidia_drm KMS device if it failed to init at boot (GSP/WPR2)";
      wantedBy = [ "graphical.target" ];
      after = [ "systemd-modules-load.service" ];
      before = [ "display-manager.service" "greetd.service" ];
      path = [ pkgs.kmod pkgs.coreutils package.bin ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        have_nvidia_card() {
          for d in /sys/class/drm/card[0-9]; do
            [ -e "$d" ] || continue
            if [ "$(basename "$(readlink -f "$d/device/driver" 2>/dev/null)" 2>/dev/null)" = "nvidia" ]; then
              return 0
            fi
          done
          return 1
        }

        if have_nvidia_card; then
          echo "NVIDIA DRM card present; nothing to do."
          exit 0
        fi

        echo "No NVIDIA DRM card -- nvidia_drm KMS init failed at boot; attempting recovery."

        # Wait for the GPU's resource manager (GSP) to come up. Reloading
        # nvidia_drm before this would just fail the same way.
        healthy=0
        for ((i = 0; i < 60; i++)); do
          if nvidia-smi >/dev/null 2>&1; then healthy=1; break; fi
          sleep 1
        done
        if [ "$healthy" -ne 1 ]; then
          echo "nvidia-smi not healthy after 60s; GPU likely needs a full power cycle. Skipping."
          exit 0
        fi

        echo "GPU healthy; reloading nvidia_drm to re-attempt KMS init."
        modprobe -r nvidia_drm 2>/dev/null || true
        modprobe nvidia_drm modeset=1 fbdev=1

        if have_nvidia_card; then
          echo "nvidia_drm KMS device created; external outputs available."
        else
          echo "Reload did not create an NVIDIA DRM card; a reboot/power cycle may be needed."
        fi
      '';
    };

    # nixpkgs' classic sleep services only hook nvidia-sleep.sh into
    # systemd-suspend.service and systemd-hibernate.service. Under
    # suspend-then-hibernate the driver never gets its procfs "suspend", so
    # with NVreg_PreserveVideoMemoryAllocations=1 the kernel aborts every
    # attempt (nv_pmops_suspend returns -5). Order the same units around
    # systemd-suspend-then-hibernate.service, and install NVIDIA's
    # system-sleep hook, which moves the driver from suspend to hibernate
    # when the HibernateDelaySec alarm fires. The hook assumes that wake ends
    # in hibernate: if systemd suspends again instead (HibernateOnACPower =
    # false while on AC), the driver is left resumed and the re-suspend fails
    # with EIO, so keep HibernateOnACPower at its default on hosts that use
    # this. For plain suspend the hook also
    # switches back from VT 63 before user.slice is thawed. nvidia-sleep.sh
    # runs chvt from PATH, and systemd-sleep's PATH has no kbd.
    systemd.services.nvidia-suspend = lib.mkIf classicSleepServices {
      before = [ "systemd-suspend-then-hibernate.service" ];
      requiredBy = [ "systemd-suspend-then-hibernate.service" ];
    };
    systemd.services.nvidia-resume = lib.mkIf classicSleepServices {
      after = [ "systemd-suspend-then-hibernate.service" ];
      requiredBy = [ "systemd-suspend-then-hibernate.service" ];
    };
    environment.etc."systemd/system-sleep/nvidia" = lib.mkIf classicSleepServices {
      source = pkgs.writeShellScript "nvidia-system-sleep" ''
        export PATH=${lib.makeBinPath [ pkgs.kbd ]}:$PATH
        exec ${config.hardware.nvidia.package.out}/lib/systemd/system-sleep/nvidia "$@"
      '';
    };

    nixpkgs.config.allowUnfree = true;
    nixpkgs.config.nvidia.acceptLicense = true;

    hardware.graphics = {
      enable = true;
      enable32Bit = true;
      extraPackages = with pkgs; [
        nvidia-vaapi-driver
        libva-vdpau-driver           # VDPAU backend for VA-API
        libvdpau-va-gl       # VDPAU driver with VA-API/OpenGL backend
        vulkan-loader
        vulkan-validation-layers
        egl-wayland
        libva
        libva-utils
      ];
      extraPackages32 = with pkgs.pkgsi686Linux; [
        # nvidia-vaapi-driver # doesn't support i686 builds
        # libva-vdpau-driver
        # libvdpau-va-gl
        # libva
        # libva-utils
      ];
      # extraPackages = with pkgs; [
      #   # creates missing nvidia_gbm.so file
      #   (runCommand "nvidia-gbm-wrapper" {
      #     buildInputs = [ package ]; } ''
      #     mkdir -p $out/lib/gbm
      #     # Create an absolute symlink to the nvidia-drm_gbm.so file from the nvidia_x11 package
      #     ln -s ${package}/lib/gbm/nvidia-drm_gbm.so $out/lib/gbm/nvidia_gbm.so
      #   '')
      #   libvdpau-va-gl
      #   libva-vdpau-driver
      #   libva
      #   vulkan-loader
      #   vulkan-validation-layers
      #   nvidia-vaapi-driver
      # ];
      # extraPackages32 = with pkgs; [
      #   libvdpau-va-gl
      #   libva-vdpau-driver
      #   libva
      #   vulkan-loader
      #   vulkan-validation-layers
      #   libvdpau-va-gl
      #   nvidia-vaapi-driver
      # ];
    };

    services.xserver.videoDrivers = [ "nvidia" ];

    ## Make sure this is loadedbefore the rest to avoid issues with chromium, according to Hyprland wiki
    boot.initrd.kernelModules = lib.mkIf (disableIntelModules == false) [ "i915" ];
    ## Under nvdriver: nvidia_rs, which never autoloads (it has no PCI ID
    ## table), and the two placeholders pkgs/nvdriver builds under the stock
    ## names. No modeset or DRM: that mode is compute only.
    boot.kernelModules = if nvdriver then [ "nvidia_rs" "nvidia" "nvidia_uvm" ]
      else [ "nvidia" "nvidia_modeset" "nvidia_uvm" "nvidia_drm" ];
    ## Must blacklist intel modules if using nvidias as only GPU, otherwise external monitors are not available in Hyprland
    boot.blacklistedKernelModules = [ "nouveau" "bbswitch" ] ++ (if disableIntelModules then [ "i915" "xe" ] else []);
    # boot.blacklistedKernelModules = [ "nouveau" ];

    # services.xserver = {
    #   # @TODO: Are these still needed?
    #   screenSection = ''
    #     Option         "metamodes" "nvidia-auto-select +0+0 {ForceFullCompositionPipeline=On}"
    #     Option         "AllowIndirectGLXProtocol" "off"
    #     Option         "TripleBuffer" "on"
    #   '';
    # };

    environment.systemPackages = with pkgs; [
      # intel-gpu-tools
      # primus
      # truecrack-cuda
      # unstable.cudaPackages_12_3.cudatoolkit
      lact
      libglvnd
      libdrm
      mesa
      vulkan-loader
      vulkan-tools
      vulkan-validation-layers
      vdpauinfo
      libva-utils
    ];

    # # vga=0, rdblacklist=nouveau, and nouveau.modeset=0 fix issue with external screens not turning on
    #
    # The nvidia.* and nvidia-drm.* parameters are the official driver's;
    # under nvdriver `nvidia` is a placeholder that takes none, and there is
    # no nvidia-drm.
    boot.kernelParams = [
      "vga=0"
      "rdblacklist=nouveau"
      "nouveau.modeset=0"

      ## DISABLED: Incompatible with open=true (open kernel modules require GSP firmware).
      ## Likely cause of "Failed to initialize semaphore for plane fence" errors
      ## preventing external displays from turning on via USB4/Thunderbolt dock.
      # "nvidia.NVreg_EnableGpuFirmware=0"

      ## Supposedly solves issues with corrupted desktop / videos after waking
      ## See: https://wiki.hyprland.org/Nvidia/
      (lib.mkIf (!nvdriver) "nvidia.NVreg_PreserveVideoMemoryAllocations=1")

      ## Enable the NVIDIA driver's S0ix (Modern Standby) coordination path.
      ## Required on laptops whose firmware only exposes s2idle (no S3 /
      ## `deep` in /sys/power/mem_sleep -- e.g. ThinkPad P16 Gen 2). Without
      ## this flag the dGPU suspend path does not participate in the PMC
      ## S0ix handshake, so `slp_s0_residency_usec` stays 0 and the SoC
      ## never enters a low-power state during "sleep" -- the laptop just
      ## idles at ~1.5-2 W with the lid closed. `nvidia-smi -q` will then
      ## show:
      ##   S0ix Power Management:
      ##     Platform Support: Supported
      ##     Status:           Disabled   <-- this is what we are fixing
      ## No-op on platforms that do not advertise S0ix platform support.
      ## See:
      ##   https://download.nvidia.com/XFree86/Linux-x86_64/latest/README/powermanagement.html
      (lib.mkIf (!nvdriver) "nvidia.NVreg_EnableS0ixPowerManagement=1")

      ## Default since driver 515+; redundant
      # "nvidia.NVreg_UsePageAttributeTable=1"
      ## Experimental CUDA streaming feature, not relevant for display
      # "nvidia.NVreg_EnableStreamMemOPs=1"
      ## Can starve high-res displays (5120x2160) of memory bandwidth during VRR
      # "nvidia_modeset.disable_vrr_memclk_switch=1"

      (lib.mkIf config.hardware.nvidia.powerManagement.enable
        "nvidia.NVreg_TemporaryFilePath=/var/tmp" # store on disk, not /tmp which is on RAM
      )

      (lib.mkIf (!nvdriver) "nvidia-drm.modeset=1")

      ## Shouldn't be needed as it's set automatically with modeset=1 in latest drivers
      (lib.mkIf (!nvdriver) "nvidia-drm.fbdev=1")
    ] ++ (if disableIntelModules then [
      ## Adding to boot.blacklistedKernelModules is not enough
      "module_blacklist=nouveau,i915,xe"
    ] else [
      "module_blacklist=nouveau"
      ## Attempt to keep intel GPU clock rate up for fast offloading

      # ## may be useless or worse than useless on modern intel GPUs - just causes more power usage
      # "i915.enable_rc6=0"
      # ## Forces higher memory bandwidth usage
      # "i915.enable_fbc=0"
      # ## Significantly higher battery usage, but may help with sleep freezes
      # "i915.enable_dc=0"
      ## The GuC and HuC firmware can improve GPU performance and power management for newer Intel graphics
      "i915.enable_guc=3"
    ]);

    # hardware.bumblebee.enable = false;

    hardware.nvidia = {
      package = package;

      # nvidiaPersistenced = true;

      # Modesetting is required.
      # (Not under nvdriver, which has no nvidia-drm to set it on.)
      modesetting.enable = !nvdriver;

      # Nvidia power management. Experimental, and can cause sleep/suspend to fail.
      # powerManagement.enable = false;

      ## Hyprland config now recommends this
      ## Not under nvdriver: nixpkgs' sleep services write to
      ## /proc/driver/nvidia/suspend, which nvidia_rs does not have.
      powerManagement.enable = !nvdriver;

      # Fine-grained power management. Turns off GPU when not in use.
      # Experimental and only works on modern Nvidia GPUs (Turing or newer).
      powerManagement.finegrained = false;

      # Open source kernel module doesn't work with old card in Dell laptop

      # Use the NVidia open source kernel module (not to be confused with the
      # independent third-party "nouveau" open source driver).
      # Support is limited to the Turing and later architectures. Full list of
      # supported GPUs is at:
      # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
      # Only available from driver 515.43.04+
      # Do not disable this unless your GPU is unsupported or if you have a good reason to.
      # Use nvidia-open kernel modules for better kernel integration
      # May help with USB4 DP tunnel resume issues
      # mkDefault so nixos-hardware can override for older GPUs (e.g., Pascal)
      #
      # Forced under nvdriver, whatever the GPU: the open module's slot is
      # where nvidia_rs is plugged in (./nvdriver.nix), and with open = false
      # nixpkgs would load NVIDIA's closed module instead.
      open = if nvdriver then lib.mkForce true else lib.mkDefault true;

      # Enable the Nvidia settings menu,
      # accessible via `nvidia-settings`.
      # (Not under nvdriver: it configures X screens on the NVIDIA card, and
      # that mode has none, so its userspace is built without it.)
      nvidiaSettings = !nvdriver;

      # !!! PRIME Sync and Offload Mode cannot be enabled at the same time.
      prime = lib.mkIf usingIntel {
        ## sync introduces better performance and greatly reduces screen tearing, at the
        ## expense of higher power consumption since the Nvidia GPU will not go to sleep
        ## completely unless called for, as is the case in Offload Mode.

        # sync.enable = true;

        ## With Reverse Prime the primary rendering device is the device's APU and the
        ## NVIDIA GPU acts as an offload device. This is done while also allowing to use
        ## the video outputs connected to the NVIDIA device. Additionally, this might use
        ## less power than Prime Sync since the more power efficient APU does most of the
        ## rendering, thus, allowing the NVIDIA card to sleep where possible.

        reverseSync.enable = !offloadMode;

        ## Offload: everything renders on the iGPU; `nvidia-offload <cmd>`
        ## runs a single program on the dGPU. See cfg.primeMode.
        offload.enable = offloadMode;
        offload.enableOffloadCmd = offloadMode;

        intelBusId = "PCI:0:2:0";
        nvidiaBusId = "PCI:1:0:0";
      };
    };

    ## Generate different boot profiles when rebuilding your system.
    ## Enable PRIME sync by default, but also create a "on-the-go"
    ## specialization that disables PRIME sync and instead enables offload mode.
    ## @TODO: Currently broken when built with latest ZFS kernel

    # specialisation = {
    #   on-the-go.configuration = {
    #     system.nixos.tags = [ "on-the-go" ];
    #     hardware.nvidia = {
    #       prime.offload.enable = lib.mkForce true;
    #       prime.offload.enableOffloadCmd = lib.mkForce true;
    #       prime.sync.enable = lib.mkForce false;
    #       prime.reverseSync.enable = lib.mkForce false;
    #     };
    #   };
    # };
    home-manager.users.${userParams.username} = { pkgs, ... }: {
      ## Offload PRIME: leave apps on the iGPU, which owns every output.
      ## Forcing GLX/VA-API to NVIDIA would make each frame (and each decoded
      ## video frame) cross PCIe back to Intel for scanout. VA-API falls
      ## through to gfx-intel's LIBVA_DRIVER_NAME=iHD; `nvidia-offload` sets
      ## the NVIDIA variables per program.
      ##
      ## nvdriver: the NVIDIA card has no DRM device at all, so nothing may
      ## be steered to it. GL and GLX go to Mesa outright, because libglvnd
      ## tries 10_nvidia.json first, and NVIDIA's GL on nvidia_rs is untested
      ## anywhere. VA-API is left to autodetect; Hyprland's card list goes too,
      ## since the card numbers move once the NVIDIA DRM node is gone.
      home.sessionVariables = (removeAttrs ({
        ## Causes Niri to fail to load on external monitor
        # __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/10_nvidia.json:/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
        LIBVA_DRIVER_NAME = "nvidia";
        ## Auto-detected since driver 495+; can break multi-GPU setups
        # GBM_BACKEND = "nvidia-drm";
        # GBM_BACKENDS_PATH = "/run/opengl-driver/lib/gbm";
        __GLX_VENDOR_LIBRARY_NAME = "nvidia";
        ## Auto-detected by modern EGL; breaks XWayland apps when set globally
        # EGL_PLATFORM = "wayland";
        ## Tells chromium-based apps to use Wayland instead of X11
        ELECTRON_OZONE_PLATFORM_HINT = "auto";
        ## Should do the same thing as ELECTRON_OZONE_PLATFORM_HINT
        NIXOS_OZONE_WL = "1";

        # WLR_DRM_NO_ATOMIC = "1";
        # __VK_LAYER_NV_optimus = "NVIDIA_only";
        # NVD_BACKEND = "direct";

        ## wlroots-only; niri uses Smithay. Deprecated even in Hyprland 0.41+.
        # WLR_NO_HARDWARE_CURSORS = "1";
        # __GL_SYNC_TO_VBLANK = "1";
        # __GL_GSYNC_ALLOWED = "0";
        # __GL_VRR_ALLOWED = "0";
        # __GL_TRIPLE_BUFFER = "1";

        ## Get rid of stuttering at the start of Niri animations?
        __GL_SHADER_DISK_CACHE = "1";
        __GL_SHADER_DISK_CACHE_PATH = "/home/${userParams.username}/.cache/nvidia-shader-cache";
      } // (if offloadMode then {
      } else if usingIntel then {
        ## Prioritize NVidia GPU (card 1) over Intel GPU for Hyprland
        AQ_DRM_DEVICES = "/dev/dri/card1:/dev/dri/card0";
        ## For dual-gpu setup, deal with slowness/stuttering on external monitor due to memory copy between GPUs
        ## Doesn't seem to work.
        AQ_FORCE_LINEAR_BLIT = "1";

        ## Reverse PRIME for Niri - use intel GPU when possible
        __GLX_VENDOR_LIBRARY_NAME = lib.mkForce "mesa";
        __NV_PRIME_RENDER_OFFLOAD = "1";
        __VK_LAYER_NV_optimus = "NVIDIA_only";
        ## End reverse PRIME

      } else {
        ## Even with intel module not loaded, Nvidia device is still card1 instead of card0
        AQ_DRM_DEVICES = "/dev/dri/card1";
        # AQ_DRM_DEVICES = "/dev/dri/card0";
        # AQ_DRM_DEVICES = "/dev/dri/card0:/dev/dri/card1";
        # AQ_DRM_DEVICES = "/dev/dri/card1:/dev/dri/card0";
      })) (lib.optionals (offloadMode || nvdriver) [ "LIBVA_DRIVER_NAME" "__GLX_VENDOR_LIBRARY_NAME" ]
        ++ lib.optionals nvdriver [ "AQ_DRM_DEVICES" "__NV_PRIME_RENDER_OFFLOAD" "__VK_LAYER_NV_optimus" ]))
      // lib.optionalAttrs nvdriver {
        __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json";
        __GLX_VENDOR_LIBRARY_NAME = "mesa";
      };
    };
  });
}

