# ds41-fast (github.com/knapcio/ds41-fast): serves DeepSeek-V4.1-Flash-1214 at
# its original weights on one or two GB10 machines, keeping rarely used experts
# on the SSD. aarch64 only.
#
# Built from a pinned tag, not the published binaries. The CUDA release is pinned
# too: its cuBLASLt picks a kernel policy by version, and 13.5.1 is what upstream
# measured (nvcc 13.5.79, cuBLAS 13.11.0.59).
{ lib, callPackage, path, fetchFromGitHub, rustPlatform, symlinkJoin, runCommand
, python3, rdma-core, autoAddDriverRunpath, cudaPackages_13_5 }:
let
  version = "0.21.0";
  src = fetchFromGitHub {
    owner = "knapcio";
    repo = "ds41-fast";
    rev = "8d356776ea2e5e7976ac6053281351bd7718d70f"; # v0.21.0
    hash = "sha256-MmyW9BfZF95zB/MQzs6RArbxMhDKSO8hvZu2Is8ATh0=";
  };

  cudaPackages = callPackage (path + "/pkgs/development/cuda-modules") {
    manifests = removeAttrs cudaPackages_13_5.manifests [ "cublas" ] // {
      cuda = lib.importJSON (builtins.fetchurl {
        url = "https://developer.download.nvidia.com/compute/cuda/redist/redistrib_13.5.1.json";
        sha256 = "0hzlpzl2zdsz1143w1s45ym0yj8qp3dlp36aj2y3nrb35agk5wc1";
      });
    };
  };

  engine = cudaPackages.backendStdenv.mkDerivation {
    pname = "libds41_fast";
    inherit version src;
    nativeBuildInputs = [ cudaPackages.cuda_nvcc autoAddDriverRunpath python3 ];
    buildInputs = [
      cudaPackages.cuda_cudart
      cudaPackages.cuda_cccl
      cudaPackages.libcublas
      rdma-core
    ];
    enableParallelBuilding = true;
    # libcuda belongs to the driver; this is NVIDIA's stand-in to link against.
    env.NIX_LDFLAGS = "-L${cudaPackages.cuda_cudart}/lib/stubs";
    # Upstream's flags for the build its numbers come from (docs/running.md).
    buildPhase = ''
      runHook preBuild
      make cuda-toolchain-check NVCC=nvcc EXPECTED_NVCC=V13.5.79
      make -j''${NIX_BUILD_CORES:-1} lib-cuda NVCC=nvcc NVCC_FLAGS='-std=c++17 -O3 -gencode arch=compute_121a,code=sm_121a -I. -Iinclude --ftz=false --prec-div=true --prec-sqrt=true --fmad=true'
      runHook postBuild
    '';
    installPhase = ''
      runHook preInstall
      install -Dm755 build/libds41_fast.so $out/lib/libds41_fast.so
      runHook postInstall
    '';
  };

  server = rustPlatform.buildRustPackage {
    pname = "ds41-serve";
    inherit version src;
    sourceRoot = "source/front";
    # Upstream's, copied: reading it from src would build src while evaluating.
    # No dependencies in it.
    cargoLock.lockFile = ./Cargo.lock;
    # The tests want the mock engine library, which only the Makefile builds.
    doCheck = false;
  };

  scripts = runCommand "ds41-fast-scripts-${version}" { } ''
    mkdir -p $out/share/ds41-fast
    cp -r ${src}/scripts ${src}/pack ${src}/tools ${src}/docs $out/share/ds41-fast/
  '';
in
symlinkJoin {
  name = "ds41-fast-${version}";
  paths = [ engine server scripts ];
  passthru = {
    inherit engine server src;
    # What DS41_CUDA_LIB_DIR has to point at.
    cudaLibDir = "${lib.getLib cudaPackages.libcublas}/lib";
    packPython = python3.withPackages (ps: [ ps.numpy ps.torch ps.safetensors ps.tokenizers ]);
  };
  meta = {
    description = "DeepSeek-V4.1-Flash server for one or two GB10 machines";
    homepage = "https://github.com/knapcio/ds41-fast";
    license = lib.licenses.mit;
    platforms = [ "aarch64-linux" ];
  };
}
