# The genai-server node: the big MoE chat models and nothing else.
#
# logistikon keeps everything that wants a fast card or an x86 Python stack
# (ComfyUI, images, speech). These are the models it can only run by streaming
# experts out of DDR5; here each one sits whole in the GPU's memory.
#
# Not measured yet. The catalog's speeds and floors are logistikon's.
{ lib, ... }:
{
  services.genai-server = {
    enable = true;
    role = "node";
    openFirewallGlobally = true;

    hardware = {
      unified = true;
      ramGB = 119;
      cudaCapabilities = [ "12.1" ];
    };

    # Both machines hold the same set (about 400GB), so either can take over
    # any of them. WHICH ONE IS ASKED is the controller's choice: the Models
    # field of each node's row in HomeFree's GenAI app. Splitting the list
    # between the two rows keeps two different models loaded.
    llamaSwap.only = [
      "deepseek4-284b-a13b"
      "glm53-320b-a18b"
      "gptoss-120b"
      "minimax27-229b-a10b"
      "qwen3-coder-80b-a3b"
      "qwen35-122b-a10b"
    ];

    # The catalog gives these a 32GB prompt cache in host RAM, which here is
    # the memory the weights are in.
    llmModels = lib.genAttrs [ "glm53-320b-a18b" "qwen3-coder-80b-a3b" "qwen35-122b-a10b" ] (_: {
      serve.extraFlags = lib.mkForce
        "-n 16384 -b 4096 -ub 2048 --cache-ram 4096 --ctx-checkpoints 8";
    });

    # Try the archive on the HomeFree box before the internet. It answers once
    # this machine's address is in the GenAI Archive app's allowed list, and
    # the fetch falls through to the internet until then.
    remoteStore = {
      enable = true;
      url = "http://10.0.0.1:8898";
    };

    comfyui.enable = false;
    imageServer.enable = false;
    mediaTools.enable = false;
    segment.enable = false;
    ttsHq.enable = false;
    faces.enable = false;
    pirateFace.enable = false;
  };
}
