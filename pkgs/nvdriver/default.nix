## nvdriver (nvidia_rs.ko): QuixiAI's clean-room Rust kernel driver for
## NVIDIA GPUs, https://github.com/QuixiAI/nvdriver. No Nix packaging
## exists upstream or elsewhere (checked 2026-11-30), so this is our own.
##
## Built per kernel, like nixpkgs' NVIDIA modules: call it with
## `boot.kernelPackages.callPackage`. modules/hardware/gfx-nvidia does that
## when hostParams.gpu.nvidia.driver is "nvdriver", and wires the rest.
##
## WHAT IS BUILT: nvidia_rs.ko only, with UVM inside it. Upstream's `make
## modules` also builds its own modeset, DRM and peermem modules, and has
## two bridges for NVIDIA's stock nvidia-uvm.ko / nvidia-modeset.ko. None of
## them is built: this is a compute-only driver here, upstream has not run
## its display path on any physical card yet, and its DRM module does not
## compile on current kernels.
##
## KNOWN, AND UPSTREAM'S: objtool warns ~1,600 times that the Rust object
## makes indirect calls without retpolines and returns without the return
## thunk, so the kernel's Spectre v2 / Retbleed / SRSO mitigations do not
## cover nvidia_rs's own code. rustc can emit both
## (-Zretpoline-external-thunk, -Zfunction-return=thunk-extern, as the
## kernel's own Rust does); upstream does not pass them, and neither does
## this package, which builds what upstream validated.
##
## Two PLACEHOLDER modules ride along, named `nvidia` and `nvidia_uvm`. They
## do nothing at all. Unmodified libcuda checks /sys/module/nvidia/initstate
## and /sys/module/nvidia_uvm/initstate before it opens a device node
## (upstream's HANDOFF.md, from strace of the stock driver), and the only
## way to make a sysfs file exist is to load a module of that name.
## Upstream's own test VM fakes them by mounting a directory over
## /sys/module instead, which on a real host would hide every other module.
##
## TO BUMP: change `rev` and `hash` (`nix flake prefetch --json
## github:QuixiAI/nvdriver/<rev>`). Two things are pinned in lock-step with
## the source and are checked at build time, so a bump that moves either
## fails here, naming the edit, instead of on the card:
##   * the Rust toolchain (`rustToolchain`, from rust-toolchain.toml), and
##   * the NVIDIA release the driver answers to (`userspaceVersion`, from
##     DRIVER_VERSION). libcuda refuses any other release, so the
##     userspace in gfx-nvidia must be exactly this version.
{
  lib,
  stdenv,
  fetchFromGitHub,
  kernel,
  kernelModuleMakeFlags,
  python3,
  kmod,
  writeText,
  rustToolchain,
  # The rustup name of rustToolchain, as rust-toolchain.toml spells it.
  rustChannel,
  userspaceVersion,
}:

let
  kdir = "${kernel.dev}/lib/modules/${kernel.modDirVersion}/build";

  placeholderSource = name: writeText "${name}.c" ''
    /* nvdriver placeholder: see pkgs/nvdriver in nixcfg. Present only so
     * /sys/module/${name}/initstate exists for NVIDIA's unmodified
     * userspace; nvidia_rs.ko is the driver. */
    #include <linux/module.h>
    #include <linux/init.h>
    static int __init placeholder_init(void) { return 0; }
    static void __exit placeholder_exit(void) { }
    module_init(placeholder_init);
    module_exit(placeholder_exit);
    MODULE_LICENSE("GPL");
    MODULE_VERSION("${userspaceVersion}");
    MODULE_DESCRIPTION("nvdriver placeholder for ${name}; nvidia_rs.ko drives the GPU");
  '';
in
stdenv.mkDerivation {
  pname = "nvdriver";
  version = "0.1.0-unstable-2026-11-30-${kernel.version}";

  src = fetchFromGitHub {
    owner = "QuixiAI";
    repo = "nvdriver";
    rev = "4472b75ccd698fb96b6a3077d283e5a18cd63610";
    hash = "sha256-NXx1IIA9vqA+hFVsW3369sfNou8LTxRpQ7hsRe+s/70=";
  };

  # rustToolchain first: this kernel has CONFIG_RUST, so its module build
  # dependencies bring nixpkgs' own rustc, and the make flags below name the
  # pinned one anyway.
  nativeBuildInputs = [ rustToolchain ] ++ kernel.moduleBuildDependencies ++ [
    python3
    kmod # modinfo, for tools/check_kernel_module.py
  ];

  postPatch = ''
    patchShebangs tools

    # The file names the stable channel and, in a comment, the nightly for
    # IBT kernels; either may be the one in use, and a bump changes both.
    if ! grep -qF '${rustChannel}' rust-toolchain.toml; then
      echo "rust-toolchain.toml no longer names ${rustChannel}, which this build uses:" >&2
      cat rust-toolchain.toml >&2
      echo "Move the toolchain in modules/hardware/gfx-nvidia/nvdriver.nix to match." >&2
      exit 1
    fi

    if ! grep -q 'pub const DRIVER_VERSION: &\[u8\] = b"${userspaceVersion}";' src/common/abi/src/lib.rs; then
      echo "nvdriver no longer answers to NVIDIA ${userspaceVersion}:" >&2
      grep -n 'pub const DRIVER_VERSION' src/common/abi/src/lib.rs >&2 || true
      echo "Move the userspace in modules/hardware/gfx-nvidia to that release." >&2
      exit 1
    fi
    # gsp_abi=580 loads the GSP firmware of that same release.
    grep -q '"nvidia/${userspaceVersion}/gsp_ga10x.bin' src/nvidia/src/gpu/gsp_image.rs

    # nvidia_rs alone. The other three in this Kbuild are the display and
    # peermem modules nothing here loads, and nvidia_rs_drm.c does not
    # compile on kernels from 6.14 on (it sets drm_driver.date, which 6.14
    # removed).
    grep -q '^obj-m += nvidia_rs.o nvidia_rs_modeset.o nvidia_rs_drm.o nvidia_rs_peermem.o$' kernel-open/Kbuild
    sed -i 's/^obj-m += nvidia_rs.o .*/obj-m += nvidia_rs.o/' kernel-open/Kbuild

    mkdir placeholders
    cp ${placeholderSource "nvidia"} placeholders/nvidia.c
    cp ${placeholderSource "nvidia_uvm"} placeholders/nvidia-uvm.c
    echo 'obj-m += nvidia.o nvidia-uvm.o' > placeholders/Kbuild
  '';

  # Also in the environment: tools/check_kernel_module.py reads it to decide
  # whether to enforce the IBT rule, and falls back to the build host's
  # /lib/modules otherwise.
  KERNEL_OUTPUT = kdir;

  makeFlags = kernelModuleMakeFlags ++ [
    "KERNEL_UNAME=${kernel.modDirVersion}"
    "KERNEL_SOURCES=${kdir}"
    "KERNEL_OUTPUT=${kdir}"
    "RUSTC=${rustToolchain}/bin/rustc"
    # No BTF for these modules: pahole cannot encode the Rust object's
    # debug info ("Complex, interval and imaginary float types are not
    # supported") and kbuild then deletes the .ko. BTF only feeds BPF
    # tooling; loading does not need it.
    "CONFIG_DEBUG_INFO_BTF_MODULES="
  ];

  # `modules` builds the Rust core, links nvidia_rs.ko and then runs
  # upstream's hygiene gate on it (tools/check_kernel_module.py: no GOT
  # relocations, no SIMD, no unwind tables, bounded stack frames), which
  # fails the build if the object breaks any of them.
  buildFlags = [ "modules" ];

  postBuild = ''
    make -C ${kdir} M=$PWD/placeholders ''${makeFlags[@]} modules
  '';

  # Through kbuild's modules_install, as nixpkgs' NVIDIA modules are: with
  # kernelModuleMakeFlags it signs each module (kmodigest) and writes the
  # .ko.cer that NixOS's module aggregation collects into modules.cer.
  # Copying the .ko files by hand leaves them unsigned, and the system build
  # then fails on the missing certificates.
  installPhase = ''
    runHook preInstall
    for dir in kernel-open placeholders; do
      make -C ${kdir} M=$PWD/$dir ''${makeFlags[@]} \
        INSTALL_MOD_PATH=$out INSTALL_MOD_DIR=extra INSTALL_MOD_STRIP=1 DEPMOD=true \
        modules_install
    done
    runHook postInstall
  '';

  # A kernel module must not keep the toolchain alive.
  allowedReferences = [ ];

  passthru = { inherit userspaceVersion; };

  meta = {
    description = "Clean-room Rust Linux kernel driver for NVIDIA GPUs (nvidia_rs.ko)";
    homepage = "https://github.com/QuixiAI/nvdriver";
    # The module declares MODULE_LICENSE("GPL"); the repository itself has
    # no license file.
    license = lib.licenses.gpl2Only;
    platforms = [ "x86_64-linux" ];
  };
}
