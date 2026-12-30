# ds41-fast runs as its own user: no wheel, no password, and one ssh key that is
# only accepted over the cable between the two machines. Its start script on
# veriton-1 uses that key to start its half on each.
{ pkgs, ... }:
let
  ds41-fast = pkgs.callPackage ../../../pkgs/ds41-fast { };

  # Upstream's settings for two machines (scripts/cluster2.conf.example), except:
  # - the cable is in the second port, so mlx5_1 and mlx5_3;
  # - DS41_GB10_DISPLAY_CARVEOUT=0. It gains 2GB through the driver's private
  #   interface, tested on driver 595 and not on ours.
  clusterConf = pkgs.writeText "ds41-cluster.conf" ''
    DS41_HOSTS=(192.168.200.1 192.168.200.2)
    DS41_PEERS=192.168.200.1:29610,192.168.200.2:29610
    DS41_VERBS=mlx5_1:3,mlx5_3:3
    DS41_SERVE_BIN=${ds41-fast.server}/bin/ds41-serve
    DS41_LIB=${ds41-fast.engine}/lib/libds41_fast.so
    DS41_CUDA_LIB_DIR=${ds41-fast.cudaLibDir}
    DS41_PACK_DIR=/home/ds41/models/ds41-pack-tp2
    DS41_PORT=8199
    DS41_MAX_SLOTS=16
    DS41_KV_TOKENS=4194304
    DS41_MAX_MODEL_LEN=1048576
    DS41_ENGRAM_SAFETY_FLOOR_MIB=3072
    DS41_MIN_FREE_MIB=3072
    DS41_PREBOOT_COMPACT=1
    DS41_HEALTH_TIMEOUT=300
    DS41_VISION=1
    DS41_ENV=(DS41_SPEC_K=5 DS41_ENGRAM_CACHE_MIB=384 DS41_TP2_AVG_CAP=auto DS41_TP2_CUDA_GRAPH=1 DS41_PREFIX_MICRO_CONT=1 DS41_Z2B_MXFP8=0 DS41_ROCE_QP_TIMEOUT=14 MALLOC_ARENA_MAX=2 MALLOC_MMAP_THRESHOLD_=131072 DS41_GB10_DISPLAY_CARVEOUT=0)
  '';

  command = name: script: pkgs.writeShellScriptBin name ''
    exec ${pkgs.bash}/bin/bash ${ds41-fast}/share/ds41-fast/scripts/${script} --config ${clusterConf} "$@"
  '';
in
{
  users.groups.ds41 = { };
  users.users.ds41 = {
    isNormalUser = true;
    group = "ds41";
    home = "/home/ds41";
    openssh.authorizedKeys.keys = [
      ''from="192.168.200.0/24,192.168.201.0/24",no-agent-forwarding,no-port-forwarding,no-X11-forwarding ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM2Fgm8fEkjlEmPD19L8bdPirTVLOlTpFuBr0enYCajg ds41@veriton-1''
    ];
  };

  # As ds41 on veriton-1: ds41-start, ds41-stop. Nothing starts by itself.
  environment.systemPackages = [
    ds41-fast
    (command "ds41-start" "cluster_start.sh")
    (command "ds41-stop" "cluster_stop.sh")
  ];

  # Upstream's advice: with the default, Linux reports over 1GB less free memory
  # than there is, and the engine sizes itself by that number.
  boot.kernel.sysctl."vm.watermark_boost_factor" = 0;
}
