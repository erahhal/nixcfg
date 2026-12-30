# The genai-server node: chat models only. logistikon keeps everything that wants
# a fast card or an x86 Python stack (ComfyUI, images, speech).
#
# The catalog's speeds and floors are logistikon's, not these machines'.
{ config, lib, ... }:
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

    # DeepSeek (./ds41.nix) fills both machines, and only veriton-1's llama-swap
    # knows when it is loaded. So veriton-2 serves nothing itself: a model
    # loaded there beside it would run the machine out of memory. veriton-1
    # keeps one that it swaps with. Whatever is listed is downloaded at boot.
    llamaSwap.only = lib.optional (config.networking.hostName == "veriton-1") "gptoss-120b";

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
