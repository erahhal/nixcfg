# DeepSeek V4.1 across both machines. genai-server has the engine, the weights'
# preparation and the units; this is only what is particular to these two.
{ config, pkgs, ... }:
let
  # Which half this machine is. Only the leader answers requests.
  leader = config.networking.hostName == "veriton-1";
in
{
  services.genai-server.ds41 = {
    enable = true;
    role = if leader then "leader" else "follower";
    hosts = [ "192.168.200.1" "192.168.200.2" ];
    # The cable is in the second port of each machine.
    rdmaDevices = [ "mlx5_1:3" "mlx5_3:3" ];
    # Made on veriton-1; the private half has never left it.
    peerKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM2Fgm8fEkjlEmPD19L8bdPirTVLOlTpFuBr0enYCajg ds41@veriton-1";

    # 27 directions the engine projects out of the activations while it runs,
    # which stops most refusals. Its author's agreement was accepted.
    steering = {
      file = pkgs.fetchurl {
        url = "https://huggingface.co/Mike7jaz/DeepSeek-V4.1-Flash-1214-abliterated-cyber-GLP-27-L11-37-a0.65/resolve/2d1b99f192bb6952767f24bebb1342a8342276c6/glp.deepseek-v41-flash-1214-GLP-27-L11-37-a0.65.gguf";
        sha256 = "d2a32d3f5f397003cea9d89ddafeb48cbc82a4f4b2a6fd0bff6d61ef0d875243";
      };
      strength = "0.65";
    };
  };

  # veriton-1 keeps one more model, which it swaps with DeepSeek. veriton-2
  # serves nothing itself: a model loaded there beside its half of DeepSeek
  # would run it out of memory. Whatever is listed is downloaded at boot.
  services.genai-server.llamaSwap.only =
    if leader
    then [ "deepseek41-748b-a16b" "deepseek41-748b-a16b-uc" "gptoss-120b" ]
    else [ ];
}
