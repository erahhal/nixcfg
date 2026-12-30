# ds41-fast runs as its own user: no wheel, no password, and one ssh key that is
# only accepted over the cable between the two machines. Its start script on
# veriton-1 uses that key to start its half on each.
{ config, lib, pkgs, ... }:
let
  first = config.networking.hostName == "veriton-1";
  ds41-fast = pkgs.callPackage ../../../pkgs/ds41-fast { };

  # A GLP vector: 27 directions the engine projects out of the activations while
  # it runs, which stops most refusals. The weights stay as they are, and both
  # model names are served at once. Its author's agreement was accepted.
  glpVector = pkgs.fetchurl {
    url = "https://huggingface.co/Mike7jaz/DeepSeek-V4.1-Flash-1214-abliterated-cyber-GLP-27-L11-37-a0.65/resolve/2d1b99f192bb6952767f24bebb1342a8342276c6/glp.deepseek-v41-flash-1214-GLP-27-L11-37-a0.65.gguf";
    sha256 = "d2a32d3f5f397003cea9d89ddafeb48cbc82a4f4b2a6fd0bff6d61ef0d875243";
  };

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
    DS41_GLP_FILE=${glpVector}
    DS41_GLP_ALPHA=0.65
    DS41_GLP_DUAL_MODEL=1
    DS41_GLP_MODEL_NAME=deepseek-v4.1-flash-1214-uncensored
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

  environment.systemPackages = [
    ds41-fast
    (command "ds41-start" "cluster_start.sh")
    (command "ds41-stop" "cluster_stop.sh")
  ];

  # The engine sizes itself by free memory and gives up if it is slow to come.
  # Files read earlier fill the rest of memory, so they are dropped first, on
  # both machines: with only one of them cleared, a start timed out.
  systemd.services.ds41-free-memory = {
    description = "Free cached file memory before ds41-fast starts";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "ds41-free-memory" ''
        ${pkgs.coreutils}/bin/sync
        echo 3 > /proc/sys/vm/drop_caches
        echo 1 > /proc/sys/vm/compact_memory
      '';
    };
  };
  systemd.paths.ds41-free-memory = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathModified = "/home/ds41/free-memory";
  };

  # DeepSeek on both machines, as one unit for llama-swap to start and stop.
  # Upstream's launcher detaches, so this stays and watches: the unit fails when
  # the engine does.
  systemd.services.ds41 = lib.mkIf first {
    description = "DeepSeek-V4.1-Flash across veriton-1 and veriton-2 (ds41-fast)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    path = [ pkgs.bash pkgs.coreutils pkgs.curl pkgs.gawk pkgs.gnugrep pkgs.gnused pkgs.openssh pkgs.systemd pkgs.util-linux pkgs.procps pkgs.hostname ];
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "all";
      User = "ds41";
      Group = "ds41";
      Environment = "HOME=/home/ds41";
      TimeoutStartSec = 600;
      TimeoutStopSec = 90;
      LimitMEMLOCK = "infinity";
      ExecStart = pkgs.writeShellScript "ds41-run" ''
        set -eu
        other="ssh -o BatchMode=yes -o ConnectTimeout=10 192.168.200.2"
        touch /home/ds41/free-memory
        $other 'touch free-memory'
        free='awk "/^MemFree/ {print int(\$2/1048576)}" /proc/meminfo'
        for _ in $(seq 20); do
          sleep 2
          [ "$(eval "$free")" -ge 105 ] && [ "$($other "$free")" -ge 105 ] && break
        done
        ${command "ds41-start" "cluster_start.sh"}/bin/ds41-start
        systemd-notify --ready
        misses=0
        while [ $misses -lt 6 ]; do
          sleep 5
          if pgrep -x ds41-serve > /dev/null; then misses=0; else misses=$((misses + 1)); fi
        done
        echo "ds41-serve is gone" >&2
        exit 1
      '';
      ExecStopPost = "${command "ds41-stop" "cluster_stop.sh"}/bin/ds41-stop";
    };
  };

  services.genai-server.llmModels = lib.mkIf first (lib.genAttrs
    [ "deepseek41-748b-a16b" "deepseek41-748b-a16b-uc" ]
    (_: { serve.external = { unit = "ds41.service"; url = "http://127.0.0.1:8199"; }; }));
  services.genai-server.llamaSwap.only = lib.mkIf first
    [ "deepseek41-748b-a16b" "deepseek41-748b-a16b-uc" ];

  # Upstream's advice: with the default, Linux reports over 1GB less free memory
  # than there is, and the engine sizes itself by that number.
  boot.kernel.sysctl."vm.watermark_boost_factor" = 0;
}
