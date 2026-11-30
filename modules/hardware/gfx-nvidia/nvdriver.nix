## The nvdriver mode of gfx-nvidia: hostParams.gpu.nvidia.driver = "nvdriver".
##
## nvidia_rs.ko (pkgs/nvdriver, https://github.com/QuixiAI/nvdriver) takes
## the place of nvidia.ko and nvidia-uvm.ko, and NVIDIA's own userspace runs
## on it unmodified. This file is only what differs from the official
## driver; default.nix branches on the same switch for the settings it owns.
##
## HOW IT IS PLUGGED IN: through nixpkgs' own slot for an open kernel
## module. hardware.nvidia.package becomes the 580.178.04 userspace with its
## `open` attribute replaced by nvidia_rs, so nixpkgs' hardware.nvidia
## installs nvdriver where it would have installed nvidia-open, and goes on
## doing everything else as it does for the official driver: the userspace
## in /run/opengl-driver, the GSP firmware, the container toolkit.
##
## WHAT IT COSTS (as of 2026-11-30):
##   * Upstream has run it on Tesla V100s only. Its README lists Blackwell
##     (an RTX 5090, for one) as "verified offline, untested on physical
##     silicon". A failure can be a GPU that never comes up, or a kernel
##     oops. The way back is the previous generation in the boot menu.
##   * The userspace must be 580.178.04, a CUDA 13.0 driver, the only
##     release nvidia_rs answers to. A newer CUDA stack runs on it under
##     CUDA's minor-version compatibility as long as the code carries SASS
##     for the card, which cudaCapabilities builds do. PTX newer than the
##     driver cannot be JIT-compiled, and APIs newer than 13.0 fail with
##     cudaErrorCallRequiresNewerDriver.
##   * Compute only. nvidia-modeset and nvidia-drm are not loaded, so the
##     NVIDIA card has no KMS, GL, Vulkan presentation or VA-API. The
##     desktop has to scan out on another GPU, and default.nix points the
##     session's GL at Mesa.
##   * Suspend is not wired: nvidia_rs has no /proc/driver/nvidia/suspend,
##     so hardware.nvidia.powerManagement is off in this mode.
##   * nvidia-container-toolkit's CDI generator looks for the stock nodes
##     (nvidia-modeset among them) and may fail at boot. Nothing else here
##     depends on it.
{ config, lib, pkgs, inputs, ... }:
let
  cfg = config.nixcfg.hardware.gfx-nvidia;
  nvdriver = config.hostParams.gpu.nvidia.driver == "nvdriver";
  kp = config.boot.kernelPackages;

  ## THE NIGHTLY, NOT THE STABLE 1.100.0 the same file names first. NixOS
  ## kernels are built with CONFIG_X86_KERNEL_IBT, and for those nvdriver's
  ## Makefile adds -Z cf-protection=branch (the ENDBR64 landing pads objtool
  ## wants), which only a nightly accepts. This is the date
  ## rust-toolchain.toml names for that case, and the one upstream's
  ## validation report was built with. The package fails its build, naming
  ## this line, once the file stops naming it.
  ##
  ## (`kernel.config.isYes "X86_KERNEL_IBT"` reads false here; it only sees
  ## nixpkgs' own overrides, not the generated .config, which has it on.)
  rustNightly = "2026-11-29";

  module = kp.callPackage ../../../pkgs/nvdriver {
    rustChannel = "nightly-${rustNightly}";
    rustToolchain =
      ((inputs.rust-overlay.lib.mkRustBin { } pkgs).nightly.${rustNightly}.minimal).override {
        targets = [ "x86_64-unknown-none" ];
      };
    ## The release in nvdriver's DRIVER_VERSION, checked the same way.
    userspaceVersion = "580.178.04";
  };

  userspace =
    ((kp.nvidiaPackages.mkDriver {
      version = module.userspaceVersion;
      sha256_64bit = "sha256-WXWobuRb/8tib1GuM9EWmxCBhqLqR61lHnLxP6S21vk=";
      ## nvidia-settings configures X screens, and this mode has none on
      ## the NVIDIA card; persistenced is off on every host here.
      useSettings = false;
      usePersistenced = false;
    }).override {
      ## The GSP firmware: nvidia_rs loads nvidia/580.178.04/gsp_*.bin.
      ## nixpkgs extracts it only for a release it has open-module hashes
      ## for, and this one is not in nixpkgs.
      firmware = true;
    }).overrideAttrs (old: {
      passthru = old.passthru // { open = module; };
    });
in
{
  options.nixcfg.hardware.gfx-nvidia.nvdriver = {
    pciTarget = lib.mkOption {
      type = lib.types.str;
      default = "*";
      example = "0000:01:00.0";
      description = ''
        The GPUs nvidia_rs takes: a PCI address, a comma-separated list of
        them, or "*" for every NVIDIA display device. It takes none unless
        told, which is why this has to be set at all.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      internal = true;
      default = userspace;
      description = ''
        The 580.178.04 userspace carrying nvidia_rs as its open kernel
        module. default.nix makes it hardware.nvidia.package in this mode.
      '';
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [ {
    ## A SWITCH ACROSS THE TOGGLE IS REFUSED, in both directions. It would
    ## replace NVIDIA's userspace under a kernel module that cannot be
    ## unloaded while the box is using the card, libcuda would refuse the
    ## module it found, and every CUDA program would fail until a reboot,
    ## while systemd reported everything active.
    ##
    ## A check of its own rather than system.switch.inhibitors: an inhibitor
    ## only compares keys the RUNNING system already declares, so the first
    ## switch into a config that adds one is never stopped, and that first
    ## switch is the one this is for. Only the mode is compared, not the
    ## version, so a driver bump within "official" switches as it always has.
    ## `nixos-rebuild boot` skips the check; NIXOS_NO_CHECK=1 overrides it.
    system.preSwitchChecks.nvidiaKernelDriver = ''
      case "''${2-}" in boot|dry-activate) exit 0 ;; esac
      if [ -d /sys/module/nvidia_rs ]; then running=nvdriver
      elif [ -d /sys/module/nvidia ]; then running=official
      else exit 0
      fi
      if [ "$running" != ${config.hostParams.gpu.nvidia.driver} ]; then
        echo "The NVIDIA driver running now is \"$running\"; this configuration uses"
        echo "\"${config.hostParams.gpu.nvidia.driver}\" (hostParams.gpu.nvidia.driver). Switching would replace the"
        echo "userspace under the loaded kernel module, and CUDA would stop working until a"
        echo "reboot. Build it with \`nixos-rebuild boot\` and reboot instead."
        exit 1
      fi
    '';
  } (lib.mkIf nvdriver {
    ## runtime_engines=1 keeps the card's engines running between programs;
    ## without it nvidia_rs only identifies the GPU. gsp_abi=580 speaks the
    ## GSP protocol of the 580.178.04 firmware installed above (upstream's
    ## default, 620, wants firmware from a 620.70.06 driver).
    ##
    ## The softdeps load nvidia_rs before the two placeholders, so its
    ## /proc/driver/nvidia/params ("ModifyDeviceFiles: 0") is already there
    ## when nixpkgs' udev rules run nvidia-modprobe on the placeholders'
    ## arrival, and nvidia-modprobe then leaves /dev alone.
    boot.extraModprobeConfig = ''
      options nvidia_rs pci_target=${cfg.nvdriver.pciTarget} runtime_engines=1 gsp_abi=580
      softdep nvidia pre: nvidia_rs
      softdep nvidia_uvm pre: nvidia_rs
    '';

    ## nvidia_rs creates its nodes 0600; the stock driver's are 0666, and
    ## the services that use the card run as other users.
    services.udev.extraRules = ''
      SUBSYSTEM=="misc", KERNEL=="nvidia-rs-rmapi-ctl|nvidia-rs-rmapi-gpu[0-9]*|nvidia-rs-uvm", MODE="0666"
    '';

    ## NVIDIA's userspace opens /dev/nvidiactl, /dev/nvidia<N> and
    ## /dev/nvidia-uvm; nvidia_rs names its nodes nvidia-rs-* on purpose.
    ## Bind-mounting each over the stock name is what upstream's test VM
    ## does, and with "ModifyDeviceFiles: 0" libcuda accepts a node by its
    ## /dev/char link or its inode rather than by major 195 (upstream's
    ## tools/rmapi_namespace_launcher.py has the disassembly). A udev
    ## SYMLINK would be simpler but is not what was tested, and udev cannot
    ## mount: systemd-udevd runs with PrivateMounts.
    ##
    ## Ordered before sysinit.target, so every ordinary service starts after
    ## the names exist; the nodes themselves are there as soon as
    ## systemd-modules-load has loaded nvidia_rs.
    systemd.services.nvdriver-device-nodes = {
      description = "Present nvdriver's device nodes under NVIDIA's names";
      wantedBy = [ "sysinit.target" ];
      before = [ "sysinit.target" ];
      after = [ "systemd-modules-load.service" ];
      unitConfig.DefaultDependencies = false;
      path = [ pkgs.util-linux pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        for _ in $(seq 100); do
          [ -c /dev/nvidia-rs-rmapi-ctl ] && [ -c /dev/nvidia-rs-uvm ] && break
          sleep 0.1
        done

        present() {
          if [ ! -c "$1" ]; then
            echo "$1 is missing: nvidia_rs is not loaded, or failed (journalctl -k -g nvidia_rs)" >&2
            exit 1
          fi
          findmnt --mountpoint "$2" >/dev/null && return 0
          [ -e "$2" ] || touch "$2"
          mount --bind "$1" "$2"
        }

        present /dev/nvidia-rs-rmapi-ctl /dev/nvidiactl
        present /dev/nvidia-rs-uvm /dev/nvidia-uvm
        mkdir -p /dev/char
        ln -sfn ../nvidiactl /dev/char/195:255

        found=0
        for node in /dev/nvidia-rs-rmapi-gpu*; do
          [ -c "$node" ] || continue
          minor=''${node#/dev/nvidia-rs-rmapi-gpu}
          present "$node" "/dev/nvidia$minor"
          ln -sfn "../nvidia$minor" "/dev/char/195:$minor"
          found=1
        done
        if [ "$found" = 0 ]; then
          echo "nvidia_rs took no GPU (pci_target=${cfg.nvdriver.pciTarget}; journalctl -k -g nvidia_rs)" >&2
          exit 1
        fi
      '';
      preStop = ''
        for f in /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia[0-9]*; do
          if findmnt --mountpoint "$f" >/dev/null; then umount -l "$f"; fi
        done
      '';
    };
  }) ]);
}
