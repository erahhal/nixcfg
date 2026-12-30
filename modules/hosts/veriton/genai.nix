# The genai-server node: chat models only. logistikon keeps everything that wants
# a fast card or an x86 Python stack (ComfyUI, images, speech).
#
# The catalog's speeds and floors are logistikon's, not these machines'.
{ ... }:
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

    # Only what the two machines are tested with. Their real job is one 1M-token
    # model across both, served outside this stack; whatever is listed here is
    # also downloaded at boot.
    llamaSwap.only = [ "gptoss-120b" ];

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
