{ config, pkgs, inputs, ... }:
{
  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?

  nixcfg = {
    desktop = {
      enable = true;
      niri.enable = true;
      dms.enable = true;
      pipewire.enable = true;
      fonts.enable = true;
      chromium-based-apps.enable = true;
    };
    networking = {
      mullvad = {
        enable = true;
        ## Connect on boot, and block internet traffic whenever the tunnel is
        ## down. Safe only because an account is logged in here — without one
        ## this blocks all non-LAN traffic on every boot (see the module).
        autoConnect = true;
        lockdownMode = true;
        ## The module default, pinned: keeps the LAN (and the box's own
        ## services) reachable while lockdown is blocking.
        allowLan = true;
      };
      kdeconnect.enable = true;
      connection-sharing.enable = true;
    };
    hardware = {
      gfx-nvidia.enable = true;
      gfx-amd.enable = true;
      udev-rules.enable = true;
      openrgb = {
        enable = true;
        motherboard = "amd";
        ## No static profile: the usage daemon rewrites both controllers
        ## several times a second, so a startup profile would only ever be
        ## seen for the moment before it connects — and it was what left the
        ## card and the front panel sitting red.
        usage.enable = true;
        ## Red throughout, with utilisation as brightness: lit but only just
        ## at rest, full red flat out. To go back to a colour sweep instead,
        ## give the two ends different hues — `idle.hue = 120` with these
        ## values makes it run green to red.
        ##
        ## `value` here is perceived brightness, not duty cycle, so 0.08 is
        ## genuinely faint rather than the quarter-brightness a raw 0.08 duty
        ## would give on the front panel's strip.
        usage.idle = { hue = 0; saturation = 1.0; value = 0.08; };
        usage.busy = { hue = 0; saturation = 1.0; value = 1.0; };
        ## A GPU under sustained load reports utilisation that flickers around
        ## the high nineties rather than pinning at 100, so top the ramp out
        ## early enough that a card that is genuinely maxed goes fully bright.
        usage.ceiling = 0.9;
      };
      keyboard-debounce.enable = true;
      spacenavd.enable = true;
    };
    programs = {
      android.enable = true;
      flatpak.enable = true;
      flox.enable = true;
      switchyard.enable = true;
    };
    services = {
      nfs-mounts.enable = config.hostParams.services.nfs-mounts.enable;
    };
  };

  ## `network-online.target` has to MEAN something on this box.
  ##
  ## modules/system/networking masks NetworkManager-wait-online by default to
  ## stop boot hanging on a link that never comes up — right for the laptops,
  ## and for antikythera and nflx-erahhal-p16, where a managed wg0 keeps the
  ## service from completing at all. With nothing backing the target, though,
  ## systemd reaches it instantly regardless of connectivity, and every unit
  ## ordered after it starts anyway. Measured 2026-08-10: target reached at
  ## 23:45:50, genai-models-prefetch started 23:45:51 and every HF lookup
  ## returned "cannot resolve repo"; mnt-data.mount got "Network is
  ## unreachable". Both had been failing that way for at least three boots,
  ## and both are fine once the network is actually up — the ordering they
  ## declare is correct, the target was lying to them.
  ##
  ## This host has no wireguard interface, so the reason for the default does
  ## not apply. The upstream unit is `nm-online -s --timeout=30`, so the worst
  ## case is a bounded 30s wait rather than a hang; with enp8s0 wired it costs
  ## a second or two.
  systemd.services.NetworkManager-wait-online.enable = true;

  ## Make the scratch disk (see disk-config-btrfs.nix) writable the way the
  ## model store is: owned by root, group `genai`, setgid so anything created
  ## under it inherits the group instead of the creator's primary one. A bare
  ## mountpoint is root-owned 0755, which would make it useless to the very
  ## services it exists for — they run as DynamicUser or `genai`, and humans
  ## get write access by being in that group.
  systemd.tmpfiles.rules = [ "d /mnt/scratch 2775 root genai -" ];

  ## AI model-serving stack (external flake: ~/Code/genai-server)
  services.genai-server.enable = true;

  ## RTX 5090 only. The default compiles every CUDA engine for nine GPU
  ## generations, which is most of a nixpkgs bump's build time. Change
  ## this with the card: an engine built for sm_120 will not run on another.
  services.genai-server.hardware.cudaCapabilities = [ "12.0" ];

  ## A NODE: this machine is the card and the engines that touch it, and
  ## the singletons -- portal, Open WebUI, the tool servers, identity --
  ## live once on the router, which fronts them.
  ##
  ## The role FORCES the controller-scoped services off here rather than
  ## defaulting them off, so a second Open WebUI cannot come back because
  ## some option elsewhere still says `enable = true`. That is the whole
  ## reason it is a role and not another switch: the failures it replaces
  ## were all units acting on a subsystem that lived on the other machine.
  services.genai-server.role = "node";

  ## media-tools moved node-side (it is the engine's front desk: its op
  ## list IS this machine's capability surface), and it needs the TTS
  ## facade for text_to_speech. That facade is NOT a thin router — Piper
  ## runs in it, on the CPU — so it stays on the controller, and this node
  ## reaches back for it. The mirror image of ttsHq, which the controller
  ## already reaches for over here: CPU voices there, GPU voices here, and
  ## each side points at the half it does not host.
  services.genai-server.backends.tts = "http://10.0.0.1:8892";
  ## Stop ComfyUI when no client has been connected for 30 minutes, and let
  ## the activation socket start it again (~7s) on the next request.
  ## Measured 2026-08-02: idle for two days after its last render it still
  ## held 3.9GB of VRAM and 13GB of RAM — the CUDA context and its kernel
  ## images, which `/free` cannot reach and only process exit releases. On
  ## a box where both the card and RAM are contended (minimax alone wants
  ## ~65GB) that is worth a 7s wait. 30min is deliberately longer than any
  ## hand-started render, since idleness is measured by connections.
  services.genai-server.comfyui.idleStopMinutes = 30;
  ## The bulk media sets this box runs, DECLARED rather than fetched by
  ## hand. Everything else in mediaModels is downloaded because it is
  ## declared; these two are held back by comfyui.optInModelSets purely on
  ## size (`comfy` ~90GB: Wan 2.2, LTX 2.3, FLUX.2, ACE-Step; `h3` ~63GB:
  ## MiniMax H3, video with native audio), so a host that wants them says
  ## so here and the comfyui unit fetches them before it serves.
  ##
  ## The `comfy` weights were already on disk with nothing declaring them —
  ## i.e. this machine's store was not a function of its config, and a
  ## rebuild from scratch would have come up missing the models its
  ## workflow templates reference. Fetches are idempotent, so listing them
  ## costs nothing when the files are present.
  ## `phantom` (17GB): the Wan 2.1 VACE+Phantom merge behind the
  ## up-to-four-people reference tool.
  ## `ltx25` (45GB), `flux3` (23GB) and `qwenimage21` (43GB), 2026-12-26:
  ## LTX-2.5, FLUX.3 Image Klein and Qwen-Image-2.1 for ComfyUI's own
  ## templates. LTX-2.5 and FLUX.3 Klein are license-gated, so their files
  ## are skipped with a warning until the hfTokenFile account has accepted
  ## the license on each repo's Hugging Face page.
  services.genai-server.comfyui.modelSets = [ "comfy" "h3" "phantom" "ltx25" "flux3" "qwenimage21" ];
  ## SeedVR2, the video restorer, ships disabled in the flake for the same
  ## reason `comfy` and `h3` are opt-in: enabling the node pack is what
  ## fetches its weights, and that is 12GB (a 7B and a 3B restorer plus
  ## their shared VAE) on a box that might never upscale anything. This one
  ## does — it is the finishing pass for clips the LTX and Wan tools make,
  ## and the card has room for the 7B once the generator has let go of it.
  ## Drop this line and the download, the node and its tool all go away
  ## together.
  services.genai-server.comfyui.customNodes."ComfyUI-SeedVR2_VideoUpscaler".enable = true;
  ## (qwen-dense used to be enabled here for its MTP speed. genai-server
  ## retired it on 2026-12-24 with the other Qwen3.6 entries, and the name
  ## is now an alias of qwen38-27b-96k, so there is nothing to enable.)
  ## THE FLASH-NEXT FAMILY RUNS ON STRATA, not on its llama.cpp pins (which
  ## genai-server's catalog carries itself, engines.nix).
  ## Measured 2026-10-09 on the same prompts: the fast tier writes 157-195
  ## tok/s on GSQ-RCO IQ3_XXS where llama.cpp's Q2 did 34-43, -max and -q5
  ## write 61-76 on their own files where llama.cpp did 25-32, and prompts
  ## read 5-14x faster. Same file means same perplexity on both engines.
  ## See genai-server's `strata.enable` for the costs: up to ~69GB of
  ## pinned RAM while a model is loaded, and a young engine.
  ##
  ## ROLLBACK IS THIS LINE SET TO false. Each entry goes back to its
  ## llama.cpp command, file and guide. The pins stay built while
  ## this is on (their retirement checks build them), so going back costs
  ## a rebuild and not a compile.
  ##
  ## Strata needs CUDA 13, which it takes from this channel's
  ## cudaPackages_13. That needed a backport (the buildRedistHook fix) until
  ## nixos-unstable carried it; the backport retired itself 2026-10-09.
  services.genai-server.strata.enable = true;
  ## Claude Code's background slot (titles, small classification calls) on
  ## the CPU instead of pinned to whatever the session is using. Two things
  ## come of it: that traffic stops competing with the conversation for the
  ## model server's shared KV pool, and it becomes distinguishable from the
  ## conversation, which is what makes a context readout stop jumping.
  ##
  ## Costs ~2.5GB of host RAM and no VRAM, and downloads nothing — it is the
  ## same GGUF `voice` serves. Measured on this box: tool calls work, a
  ## ~600-token prompt takes 3.8s, a 4000-token one takes 26s. That last
  ## number is the thing to watch: if Claude Code turns out to send long
  ## prompts to this slot, set claudeBackgroundModel back to "" and it
  ## returns to the main model.

  ## The harnesses' default model is NOT set here — see
  ## hostParams.aiCoding.localModel in lib/host-params.nix, which every
  ## `*-local` harness reads. It was set here once, and that made it a
  ## logistikon-only setting: every laptop runs the same wrappers against
  ## the same server, and they all kept the old default. Anything about
  ## which model the harnesses use belongs to the option, not to the host
  ## that happens to hold the card.
  ##
  ## (Whatever it is, set it there rather than reaching for `/model` in a
  ## session: that only moves the main slot, leaving subagents on the old
  ## model, and two 25GB models alternating makes llama-swap thrash the
  ## card — observed 2026-08-03, qwen-dense and qwen swapping every few
  ## seconds.)

  ## MEASURED INERT, 2026-08-03, and left off for that reason. Claude Code
  ## never called the slot: over three turns llama-swap logged exactly one
  ## line for fast-cpu, its startup health check, and every request the
  ## status line reported — including the small ones — was attributed to
  ## the MAIN model. So the background traffic this was meant to move does
  ## not go through ANTHROPIC_DEFAULT_HAIKU_MODEL at all, and enabling it
  ## only pinned 2.5GB of RAM for a model nothing talks to.
  ##
  ## The entry is still in the catalog and still works; re-enable both
  ## lines if a future Claude Code starts using that slot.
  # services.genai-server.llmModels.fast-cpu.serve.enable = true;
  # hostParams.aiCoding.claudeBackgroundModel = "fast-cpu";
  ## genai group: write access to the shared model store
  ## (/var/lib/genai-models), LoRA store, and training jobs — no sudo needed
  ## for lora-train / lora-add / genai-fetch-media.
  users.users.${config.hostParams.user.username}.extraGroups = [ "genai" ];
  ## Serve on all interfaces (WiFi now, Ethernet later). NOTE: the APIs are
  ## unauthenticated — the whole LAN gets full access. Open WebUI is the
  ## exception since it went up on webui.homefree.host (see webui.auth
  ## below): its port is withheld from this blanket opening and admitted
  ## only from the router.
  services.genai-server.openFirewallGlobally = true;

  ## RSSMonster, ON TRIAL. Built from a local checkout rather than the
  ## published tag: the trusted-header login that lets it sit behind the SSO
  ## gate without a second password is a patch submitted upstream and not yet
  ## released, and the whole point of running it here is to find out whether
  ## that flow — and the reader itself — is worth keeping.
  services.genai-server.rssmonster = {
    enable = true;
    src = "/tmp/claude-1000/-home-erahhal-Code-genai-server/54713dbe-145d-4b9d-8160-2e7bd77e71f6/scratchpad/rssmonster";
  };

  ## This box has a monitor on it, so let it use it: when a render or a
  ## model load starts and nobody has touched the desk for five minutes,
  ## the screen wakes and shows the 3D view until the work finishes.
  ## Touching the keyboard hands it straight back.
  ##
  ## Nothing to configure beyond `enable` here: presence comes from
  ## swayidle over ext-idle-notify-v1, and the daemon probes for niri's own
  ## CLI to drive DPMS — both of which this session provides. `inference`
  ## is deliberately not in the default activity set; with the whole house
  ## chatting to this machine the screen would never be off.
  services.genai-server.kiosk.enable = true;
  ## ...including when the box has locked itself. Nothing can be drawn over
  ## a Wayland session lock, so the only way a locked screen shows the view
  ## is to open the lock: with DMS as the locker (see host-params.nix) the
  ## daemon unlocks when work starts on a machine nobody is at, and re-locks
  ## the instant either the work stops or somebody touches the keyboard.
  ##
  ## THE TRADE: while a render runs unattended this box is unlocked. Anyone
  ## walking up gets the lock screen back on the first keypress, but they
  ## can see the screen until then. That is the right trade for a machine in
  ## a house and the wrong one for a laptop in a café.
  ## Below DMS's own lock timeout (300s), so the screen is claimed a minute
  ## before the shell would lock it: with work running the hold then stops
  ## the lock happening at all, and the unlock path is only needed for a job
  ## that starts after the box had already locked itself.
  services.genai-server.kiosk.idleSeconds = 240;
  ## Plus `inference`, which the default set leaves out. That default is
  ## right for a desktop, where inference means a chat turn and a monitor
  ## waking for each one is a nuisance — but the LLM work on this box is an
  ## agentic coding harness running for many minutes, and without this the
  ## display comes up to show the weights loading and then goes away for
  ## the actual work.
  services.genai-server.kiosk.activities =
    [ "generating-media" "gpu-busy" "loading-model" "inference" ];
  services.genai-server.kiosk.unlockCommand = "dms ipc call lock unlock";
  services.genai-server.kiosk.relockCommand = "dms ipc call lock lock";
  services.genai-server.kiosk.lockedCommand =
    "test \"$(dms ipc call lock isLocked)\" = true";
  ## DMS's own idle inhibit rather than systemd's: DMS is the thing that
  ## locks now, and this is the switch it listens to. Measured earlier —
  ## it stops DMS locking without suppressing the compositor's idle
  ## notifications, so the daemon can still tell when somebody comes back.
  # DMS's inhibit is also its caffeine switch: enabling it wakes the display.
  # That is fine because genai-server only takes this hold while it has the
  # screen — but it is why the hold must never be taken merely because a job
  # is running. Disable on EXIT only; TERM re-raises into it, so trapping
  # both would call the disable twice.
  services.genai-server.kiosk.holdCommand =
    "sh -c 'dms ipc call inhibit enable; "
    + "trap \"dms ipc call inhibit disable\" EXIT; "
    + "trap \"exit 0\" TERM INT; "
    + "sleep infinity & wait'";

  ## THE KIOSK BROWSER RENDERS ON THE GPU THAT SCANS OUT, NOT THE FAST ONE.
  ## Two cards here: the RTX 5090 (pci 01:00.0, renderD129) and the Radeon
  ## iGPU (pci 71:00.0, renderD128). DP-2 hangs off the AMD, so that is
  ## where niri composites and scans out — but libglvnd reads
  ## 10_nvidia.json before 50_mesa.json, so chromium's EGL landed on the
  ## NVIDIA card and every viz frame crossed vendors to reach the screen.
  ## Measured on a live kiosk instance: its GPU process held fds on BOTH
  ## render nodes (7 on renderD128, 3 on renderD129) with libnvidia-glcore
  ## and libgallium both mapped in. A cross-vendor dma-buf hop with
  ## mismatched format modifiers is the standard way to get corruption and
  ## tearing laid over an otherwise-correct image, which is the symptom.
  ##
  ## /run/opengl-driver is the indirection to whatever the CURRENT system's
  ## drivers are, so this does not pin a store path that a rebuild moves.
  ##
  ## To test the other direction instead — everything on the NVIDIA card,
  ## still crossing to the AMD for scanout — swap the two exports for
  ##   export __NV_PRIME_RENDER_OFFLOAD=1
  ##   export __EGL_VENDOR_LIBRARY_FILENAMES=/run/opengl-driver/share/glvnd/egl_vendor.d/10_nvidia.json
  services.genai-server.kiosk.browser =
    pkgs.writeShellScriptBin "chromium-kiosk-igpu" ''
      export DRI_PRIME=pci-0000_71_00_0
      export __EGL_VENDOR_LIBRARY_FILENAMES=/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json
      exec ${pkgs.lib.getExe pkgs.chromium} "$@"
    '';

  ## The gallery's adult-content scan (genai-server-nsfw, which arrives
  ## with the private catalog — see the import list in flake-modules).
  ## Worth the closure on this host: the store predates most of its own
  ## provenance, so a third of it is hidden by the unknown-counts-as-adult
  ## fallback rather than by evidence, and the scan's other direction is
  ## the only thing that can give those back.
  ##
  ## Under `plugins.` because that module owns it. If this host ever stops
  ## importing the module, this line becomes a value nothing reads rather
  ## than an evaluation error — which is what makes trying the box without
  ## it a one-line change instead of an edit across this file.
  services.genai-server.plugins.nsfw.scan = true;

  ## The gallery's content search, for the same reason and then some: this
  ## store predates most of its own provenance, so the prompt search — which
  ## is all there was — cannot reach the entries that recorded no prompt at
  ## all. Those are exactly the oldest ones, and the ones hardest to page
  ## back to. The torch closure is shared with the scan above; this adds
  ## the encoder's 1.5GB of weights and nothing else.
  services.genai-server.portal.semantic.enable = true;

  ## And the other half of "is this already here": the copy scan. Neither
  ## of the two things above reaches it — the gallery pairs renders that
  ## are byte-identical, the search ranks by resemblance, and this store's
  ## duplication is neither, being re-encodes, resizes and remuxes left
  ## behind by tools that rewrote a file on the way past. Costs no weights
  ## and no card: ffmpeg and arithmetic, on the CPU, and a sweep over an
  ## already-fingerprinted store is 30ms.
  services.genai-server.portal.duplicates.enable = true;

  ## ReActor's own gate over the input photos of a face swap, off — it
  ## fires on ordinary photos of adults here, and `swap_face_fast` can only
  ## report the black frame it returns, never work around it. A declared,
  ## reversible patch: drop this line and the next comfyui start puts the
  ## file back.
  services.genai-server.plugins.nsfw.disableReactorGate = true;

  ## Nothing about the other `plugins.nsfw` controls here on purpose. All
  ## three default to the cautious answer in that module — `showDefault`
  ## off, the other two on — which is what this host wants, and each is only
  ## a DEFAULT: the per-person settings on /people are where an exception
  ## belongs, not a line here that would quietly decide for everybody.
  ## `anonymizeVizDefault` in particular is load-bearing on this
  ## host: the kiosk opens http://127.0.0.1:8897/viz with no identity
  ## header, and the portal answers such a request with the BOX default
  ## rather than the owner's own setting — deliberately, so that relaxing
  ## anonymisation for yourself cannot relax it on a screen that wakes
  ## itself in a house for work nobody is sitting in front of. (It said
  ## "renders as no one" here, which was wrong: loopback resolves to the
  ## owner for ownership, and only the POLICY is taken from the box.)

  ## Open WebUI identifies users by the header the router's oauth2-proxy
  ## injects, so each SSO account gets its own chats. Before this it ran
  ## WEBUI_AUTH=False — one implicit `admin@localhost` that every visitor
  ## landed in, which was fine while only this LAN could reach it and
  ## stopped being fine the moment it was published behind SSO.
  ##
  ## trustedProxies is the security boundary, not a nicety: the header is a
  ## bearer token, so this list is exactly who may claim to be anyone. Both
  ## router addresses, because which one Caddy sources from depends on
  ## whether logistikon.lan resolves over the LAN or the tailnet.
  ## Multi-user. The portal reads the identity the router's gate injects,
  ## and scopes renders, deletes and the gallery to it. Same header Open
  ## WebUI uses, from the same source, so one person is one identity across
  ## both.
  ##
  ## trustedProxies is the security boundary: the header is a bearer token,
  ## so this is exactly who may claim to be anyone. Loopback is always
  ## trusted — the box's own services call the portal and have no proxy in
  ## front of them to be labelled by.
  services.genai-server.identity = {
    mode = "trusted-header";
    userHeader = "X-Homefree-Email";
    trustedProxies = [ "10.0.0.1" "100.64.0.2" ];
    ## Everything made before identity existed is stamped with this, once,
    ## on the first start in this mode. It has to be the string the gate
    ## sends, or the whole back catalogue belongs to nobody who logs in.
    owner = config.hostParams.user.email;
    ## May see and delete anyone's, and is the only account that can prune
    ## the store — that walks everything, so it cannot belong to someone
    ## who can only see their own.
    admins = [ config.hostParams.user.email ];
  };

  services.genai-server.webui.auth = {
    mode = "trusted-header";
    trustedProxies = [ "10.0.0.1" "100.64.0.2" ];
    ## Role comes from Zitadel on every sign-in: the router's gate calls
    ## admin-api's /api/auth/role and copies the verdict onto the request,
    ## so holding homefree-admin grants the Open WebUI admin panel and
    ## losing it takes the panel away at the next login.
    roleHeader = "X-Homefree-Role";
    ## Identity and display name come from the directory, not from
    ## oauth2-proxy. Its X-Auth-Request-Email carries whatever
    ## USER_ID_CLAIM picked — `preferred_username` here, so the header
    ## named "email" holds a login handle — and it has no display-name
    ## header at all. admin-api reports both from Zitadel alongside the
    ## role, so accounts here are keyed on a real address and show a real
    ## name.
    emailHeader = "X-Homefree-Email";
    nameHeader = "X-Homefree-Name";
    ## The seeder signs in over loopback with no proxy to label it, so it
    ## asserts this identity itself. Must match what the gate sends —
    ## which is the directory's email — and must be an admin.
    seedIdentity = config.hostParams.user.email;
  };
  ## Resolve our own LAN name to loopback, so nothing on this box depends on
  ## the network to reach services running on this box. Unpinned,
  ## "logistikon.lan" is answered only by the router's DNS and resolves to the
  ## wlan0 address — so a Wi-Fi drop, or a VPN that hijacks DNS and blocks LAN
  ## traffic (Mullvad switched on unconfigured, 2026-07-31), cuts the machine
  ## off from its own portal and models. Same trick the homefree module uses
  ## for *.homefree.lan. Local-only: this file is /etc/hosts on logistikon, so
  ## LAN clients (and the mediaPublicUrl links below) are unaffected.
  ## The CLI harnesses USED to be the main beneficiary — they addressed
  ## :4000 as 127.0.0.1 on this host, which survived even a wedged resolver.
  ## They no longer can: the Anthropic bridge and the MCP gateway are both
  ## controller-scoped, so both live on 10.0.0.1 and there is nothing local
  ## left to loop back to (modules/programs/ai-coding says what that gave
  ## up). This pin still covers everything else on the box that reaches a
  ## service on the box — the portal, the engines, the browser URLs.
  networking.extraHosts = ''
    127.0.0.1 logistikon.lan
  '';
  ## Where each service is actually published now that the stack is fronted
  ## by HomeFree. Without this the portal links to
  ## `http://<host you loaded the portal from>:<port>` — right on a LAN box,
  ## and wrong through the proxy, where it produces ai.homefree.host:3000:
  ## a port nothing listens on there, over a scheme the vhost does not speak.
  ##
  ## Three cases, and the difference is real rather than cosmetic:
  ##   * its own subdomain — the browser-facing UIs
  ##   * behind the portal at /svc/<name> — the stdlib APIs it proxies
  ## Links only. Health probes keep using the real local address, because
  ## "can I reach it" and "where do I send a browser" stop being the same
  ## question behind a proxy.
  ## THE SUBDOMAINS ARE DERIVED, not listed. Which surface is published at
  ## which subdomain is decided by the ingress plugin's `surfaces.nix`, on
  ## the OTHER machine — so a hand-written copy here goes stale the moment
  ## a surface is added, and does it silently: `serviceUrls` is keyed by
  ## card name, a missing key is the fallback rather than an error, and the
  ## health probe keeps using the local address so the card stays green
  ## while its link points at a port nothing serves. That is exactly what
  ## happened to RSSMonster and LibreChat, which were published correctly
  ## and linked to https://ai.homefree.host:8904/.
  ##
  ## The `/svc/*` entries stay written out: those are paths this portal
  ## proxies itself, not subdomains the plugin knows about.
  services.genai-server.portal.serviceUrls =
    let
      svc = s: "https://ai.homefree.host/svc/${s}";
    in
    inputs.genai-server.lib.portalServiceUrls { domain = "homefree.host"; }
    // {
      "Image server"    = svc "image";
      "Media tools"     = svc "media";
      "Search tool"     = svc "search";
      "MCP gateway"     = svc "mcp";
      "Knowledge (RAG)" = svc "rag";
      "Memory"          = svc "memory";
      "Code sandbox"    = svc "code";
      "TTS"             = svc "tts";
      "Segment server"  = svc "segment";
      ## llama-swap, LiteLLM, the Ollama dialect and TTS-HQ used to be
      ## listed here with subdomains of their own, because the portal
      ## proxies neither the OpenAI-dialect endpoints nor Kokoro. They
      ## still have those subdomains — the plugin publishes them, so the
      ## derived map above already carries all four.
    };

  ## Name that resolves for every LAN client (bare "logistikon" doesn't).
  ## Tool-returned images are embedded in chats as ABSOLUTE urls, so this
  ## value has to be fetchable by the browser — not merely by this box.
  ## Pointing it at http://logistikon.lan:8894 stopped working the moment
  ## the chat UI moved behind TLS: a browser refuses http subresources on
  ## an https page (mixed content), so every generated image silently
  ## vanished while uploads kept working, those being served same-origin
  ## through Open WebUI's own /api/v1/files.
  ##
  ## The portal already proxies media at /svc/media, so this is the same
  ## bytes over TLS on a name that resolves anywhere. Cross-subdomain from
  ## webui.homefree.host is fine: the SSO cookie is scoped to
  ## .homefree.host, so the image requests carry it.
  services.genai-server.mediaPublicUrl = "https://ai.homefree.host/svc/media";
  ## LibreChat runs on the HomeFree box, not here — see the librechat app in
  ## homefree-genai. It is the one surface in the stack that wants no GPU and
  ## cannot take an identity from the gate in front of it: its strategies are
  ## openid, saml, ldap and local, so behind SSO it asked for a second login.
  ## Speaking OIDC to Zitadel is the fix, and an OIDC client's id and secret
  ## are minted into the router's own secrets dir — values this machine cannot
  ## be told at evaluation time and that nothing should be hand-copied here.
  ## Run beside the provider, there is nothing to deliver.
  ##
  ## The DEFINITION is still this flake's (`lib.librechat`); only the machine
  ## that renders it changed. Turning this back on would run a second one
  ## against the same fleet.
  services.genai-server.librechat.enable = false;
  ## MagenticLite (:8895) rejects non-localhost Host headers unless listed
  ## (upstream DNS-rebinding defense; the launcher extends the allowlist).
  ## Behind the proxy the Host header is the public name, not this box's,
  ## and MagenticLite rejects anything unlisted with "bad host header".
  services.genai-server.magenticUi.allowedHosts = [
    "logistikon.lan"
    "magentic.homefree.host"
  ];
  ## LAN access in addition to the (not-yet-enabled) tailnet. NOTE: the
  ## other services are still unauthenticated — every device on the LAN
  ## gets full access to them. Open WebUI no longer is (webui.auth above).
  services.genai-server.firewallInterfaces = [ "tailscale0" "wlan0" ];
  ## Civitai API token (shared agenix secret): lets image-server download
  ## the token-gated flux_nsfw checkpoint at startup. Without it those
  ## requests 503 ("checkpoint not downloaded").
  services.genai-server.civitaiTokenFile = config.age.secrets."civitai-token".path;
  ## The model store's second copy, on homefree's pool. Filled 2026-11-17
  ## (2.2TB, file counts verified per category) by
  ## ~/bin/genai-archive-push.sh, and kept current by `backfill` from here on.
  ##
  ## WHY THIS IS ON. The 2026-11-17 catalog sweep found 26 private-catalog
  ## models whose Civitai page AND download endpoint now answer 404 — one
  ## author's account removed, plus a dozen others — and `fluxed-up`, whose
  ## whole model went behind a permanent Buzz paywall. Those entries stay in
  ## the catalog deliberately (the weights are here, and a render record that
  ## names one still names the thing that made it), but until the mirror
  ## existed every one of them was a file with exactly one copy on earth.
  ## Resolution order is store → archive → torrent → catalog url, so this is
  ## also what makes `enable = false` on a model recoverable instead of
  ## final.
  ##
  ## Both halves, and they do different jobs:
  ##   `url`  — read-only HTTP, tried BEFORE the internet on every fetch
  ##            (`remoteStore.url`). Needs the GenAI Archive app enabled on
  ##            the router, with path /mnt/storage/genai-archive and allowed
  ##            10.0.0.66 (its card in the HomeFree admin UI).
  ##            Until that is deployed this is inert rather than slow:
  ##            `curl -fsI -m 15` against a refused port fails at once and the
  ##            fetch falls through to the catalog url.
  ##   `path` — the same archive as a filesystem, which is what `tier =
  ##            "cold"` symlinks into and what the backfill unit writes.
  ##
  ## ITS OWN MOUNT, not a path through /mnt/storage. That share is a hard
  ## mount, which is right for media and wrong here: the router reboots for
  ## updates, and a hard mount makes anything touching the archive in that
  ## window — the portal's health check, a backfill pass — sleep
  ## uninterruptibly until it is back. Soft + a bounded mount means a failed
  ## pass instead (genai-server's remoteStore.path docs ask for exactly
  ## this). The router lets a client mount the subdirectory of its storage
  ## export directly (verified 2026-11-17), and once the GenAI Archive app is
  ## on it exports it on its own, squashed to the same owner as /mnt/storage
  ## (1000:100) — so writes through either door land with one owner, which is
  ## also why serviceUser does not need pinning here.
  fileSystems."/mnt/genai-archive" = {
    device = "10.0.0.1:/mnt/storage/genai-archive";
    fsType = "nfs";
    options = [
      "nfsvers=3" "soft" "timeo=150" "retrans=2" "retry=0"
      "nofail" "noauto" "x-systemd.automount"
      "x-systemd.idle-timeout=600" "x-systemd.mount-timeout=20s"
    ];
  };
  services.genai-server.remoteStore = {
    enable = true;
    url = "http://10.0.0.1:8898";
    path = /mnt/genai-archive;
  };
  ## The open-weight frontier, kept as the vendors released it: the top
  ## three open-weight models on Artificial Analysis' Intelligence Index as
  ## of 2026-12-16 (47, 41, 38; the best closed model was at 65). None of
  ## them runs on this box. They are a backup against a repo disappearing,
  ## and a start for bigger hardware: originals rather than GGUFs because a
  ## GGUF can always be made from these, and Kimi's only near-lossless GGUF
  ## was converted on a fork before llama.cpp merged support.
  ##
  ## Here rather than in genai-server-private, which says model choices are
  ## not host-specific: these are, because `cold` only means something
  ## against THIS host's archive, and 2.7TB is not a default any other host
  ## should inherit. Cold because the local disk cannot hold them (1.1TB
  ## free on 2026-12-16); the store gets a symlink per repo.
  ##
  ## Filled on the router itself on 2026-12-16 (wired, local disk; verified,
  ## complete), so the first genai-repos-prefetch here finds the recorded
  ## listings and only links them.
  services.genai-server.hfRepos = {
    kimi-k3_1-pro = {
      repo = "moonshotai/Kimi-K3.1-Pro";
      # c51ef07 (2026-12-17, #25) over 80aff65: encoding_k3.py merges
      # consecutive text content parts. The weights are unchanged, so the
      # fill re-fetches that one file and reuses every blob.
      rev = "c51ef0766d2cef8b78c972f97710245f9866c939";
      tier = "cold";
      title = "Kimi K3.1 Pro";
      notes = "2.8T total / 104B active MoE, text + image, MXFP4 experts. "
        + "1.56TB. llama.cpp arch kimi-k31 from b12180, vision from b12259. "
        + "Custom licence (kimi-k3.1-pro).";
    };
    deepseek-v4_1-flash-1214 = {
      repo = "deepseek-ai/DeepSeek-V4.1-Flash-1214";
      rev = "1589ebaad349c28fa53ee02584ff0b48c1728522";
      tier = "cold";
      title = "DeepSeek V4.1 Flash (1214)";
      notes = "748B: a 552B MoE backbone (~16B active) plus a 196B Engram "
        + "n-gram table that can stay on SSD. FP8 with FP4 experts, 510GB. "
        + "llama.cpp arch deepseek41 (in b12110). MIT.";
    };
    ergo = {
      repo = "Amazon-FMR/Ergo";
      rev = "6c3135eb42c8ef2ae46eb693e1a503f57432ff26";
      tier = "cold";
      title = "Amazon Ergo";
      notes = "1.1T total / 55B active MoE, MXFP4, 626GB. llama.cpp arch "
        + "ergo from b12938. Amazon Ergo open-weight licence.";
    };

    ## And the best two that would RUN on two DGX Sparks (2x128GB unified,
    ## ~235GB usable): the highest-ranked open models whose vendor release
    ## fits with room left for context. Ranked by the same index on
    ## 2026-12-16 (ties broken by its class rank). Inkling 2 Small (31,
    ## 393GB), Ling 3.2 Flash (33, 574GB) and MiniMax-M3.1-Flash (29,
    ## 252GB, no room for context) score higher or as high and do not fit.
    ernie-5_5-flash-preview = {
      repo = "baidu/ERNIE-5.5-Flash-Preview";
      rev = "32b76b6af10728554292bfc0f53e5dbb827109b4";
      tier = "cold";
      title = "ERNIE 5.5 Flash Preview";
      notes = "Index 31. 280B total / 14B active MoE, 165GB as released, "
        + "1M context. Fits two DGX Sparks as-is with ~70GB for context. "
        + "A preview: Baidu may replace it. Apache-2.0.";
    };
    qwen3_8-flash-next-fp8 = {
      repo = "Qwen/Qwen3.8-Flash-Next-FP8";
      rev = "7fb48d708ca6cd8eeed8f4db0433be18af96984f";
      tier = "cold";
      title = "Qwen3.8-Flash-Next (FP8)";
      notes = "Index 28, ranked just above GLM-5.3-Flash. 176B total / 6B "
        + "active, Qwen's own FP8 release, 185GB, 256k context; fits two "
        + "DGX Sparks. The BF16 original is 360GB and would not. The same "
        + "model this box serves as GGUFs. Qwen Community Licence 1.0.";
    };
    ## A third, tied with Qwen at 28 but ahead on agentic work
    ## (Terminal-Bench 4.1 32.8% vs 24.2%, fewer hallucinations, 1M context).
    ## NVIDIA's NVFP4 build because Z.ai's FP8 release is 328GB. The full
    ## GLM-5.3 (753B, 32, deprecated on the index) fits two Sparks only as
    ## a 1-bit GGUF, and is not kept.
    glm-5_3-flash-nvfp4 = {
      repo = "nvidia/GLM-5.3-Flash-NVFP4";
      rev = "1d00738646cbb0c6d0a9eb403dac5f366f1473a7";
      tier = "cold";
      title = "GLM-5.3-Flash (NVFP4)";
      notes = "Index 28 (Max). 320B total / 18B active, NVIDIA Model "
        + "Optimizer NVFP4 of zai-org/GLM-5.3-Flash, 204GB, 1M context; "
        + "fits two DGX Sparks. MIT.";
    };

    ## An uncensored DeepSeek V4.1 Flash 1214, kept whole (2026-12-24). The
    ## abliteration cannot be re-made from the original above, so it is
    ## its own backup. OrcaRouter's, not huihui/Heretic: it publishes
    ## refusal and capability numbers (MMLU/MMLU-Pro/GSM8K unchanged) and
    ## the KLD of each build against its own unquantized checkpoint, but
    ## no KL against the base model. Gated (auto-approved) on the hub, so
    ## it is fetched with hfTokenFile.
    deepseek-v4_1-flash-1214-abliterated-gguf = {
      repo = "orcarouter/DeepSeek-V4.1-Flash-1214-abliterated-GGUF";
      rev = "5eb4c98642af002456366f559d3b27419d2cc53b";
      tier = "cold";
      title = "DeepSeek V4.1 Flash (1214), abliterated GGUF";
      notes = "Two builds, each with a 110.6GB Engram table read from SSD: "
        + "Mix-256G (346GB, 236GB in memory, KLD 0.054, top-1 93%), for "
        + "two DGX Sparks at the very edge, and Mix-128G (225GB, 114GB in "
        + "memory, PPL +44%, a try-it build). Vision mmproj included. Made "
        + "on llama.cpp b13263 (arch deepseek41). 575GB. MIT.";
    };
    ## And the official model in the same format beside it (2026-12-24).
    ## DeepSeek ships no GGUF of its own; this is llama.cpp's own automated
    ## conversion (ggml-org/convert) of exactly the original kept above
    ## (.src_sha = 1589ebaad3). It could be re-made from that, unlike the
    ## abliteration, so this one is for convenience: ready to run, and paired
    ## with the abliterated one in the same format.
    deepseek-v4_1-flash-1214-gguf = {
      repo = "ggml-org/DeepSeek-V4.1-Flash-1214-GGUF";
      rev = "61663b492029b3c2211d7f978bcd46767ed491b1";
      tier = "cold";
      title = "DeepSeek V4.1 Flash (1214), GGUF";
      notes = "Two builds without an imatrix, sharing one 110.6GB Engram "
        + "shard: Q2_K (334GB, routed down experts kept in MXFP4, 224GB "
        + "without the Engram) and Q2_K_S (298GB, those experts in Q2_K, "
        + "188GB without it). Q8_0 and BF16 vision mmproj, and a DFlash "
        + "speculative-decoding drafter (BF16 8.5GB, MXFP4 7.9GB). Arch "
        + "deepseek41. 651GB listed, ~531GB on disk (shared shards are "
        + "stored once). MIT.";
    };
  };
  ## Hugging Face read token (shared agenix secret): unlocks the
  ## license-gated SAM 3 weights (segment-server / smart_edit), and any
  ## gated hfRepos entry above. The token's account must have accepted the
  ## license at huggingface.co/facebook/sam3 (and each gated repo's page),
  ## or the fetch 403s and skips.
  services.genai-server.hfTokenFile = config.age.secrets."hf-token".path;
  ## Realtime voice on :8901 (portal page at :8897/voice). The chat model
  ## runs on the CPU, so this costs system RAM rather than VRAM and does not
  ## compete with the card. Transcription still uses the GPU-resident `asr`.
  ## NOTE: the browser only grants microphone access in a secure context —
  ## use http://localhost:8897/voice on this box, not the LAN name.
  services.genai-server.voice.enable = true;
  ## The PersonaPlex full-duplex voice demo on :8905. Starts when something
  ## connects and takes ~20GB of the card until it has been idle 10 minutes.
  ## Its weights are license-gated under the same hf-token account. Same
  ## secure-context note as above: http://localhost:8905, or an SSH tunnel.
  services.genai-server.personaplex.enable = true;
  ## The avatar page (:8897/avatar): a talking face on the voice service,
  ## with AVTR-1 and FlashHead Lite/Pro to compare. An engine starts on the
  ## first conversation and takes the card until 5 minutes after the last.
  ## Its conversation is the ROUTER's voice service — voice is a controller
  ## singleton, so the `voice.enable` above is forced off on this node — at
  ## its own default port, which the HomeFree adapter pins there because
  ## this machine dials it (the allocator's next free slot moved it once).
  ## Same secure-context note: use http://localhost:8897/avatar on this
  ## box, or the avatar surface.
  services.genai-server.avatar.enable = true;
  services.genai-server.backends.voice = "http://10.0.0.1:8901";
  ## Wake-word training for the Studio's Wake word tab (the router's Studio
  ## reaches it here through backends.wakeWord). On the CPU, never the card;
  ## about 260 GB under /var/lib/genai-wakeword, which
  ## genai-wakeword-prepare fills after the rebuild.
  services.genai-server.wakeWord.enable = true;
  ## Its conversations are answered by the abliterated `voice`, served here
  ## on the CPU (zero VRAM, so it never competes with the face for the
  ## card); the router's voice service reaches it through its portal.
  services.genai-server.llmModels.voice-uc.serve.enable = true;
  services.genai-server.avatar.chatModel = "voice-uc";

  ## Model choices themselves live in the genai-server-private flake, which
  ## genai-server imports — nothing about them is host-specific, so nothing
  ## about them belongs here.

  ## GPU-inference box: the desktop stack enables power-profiles-daemon,
  ## which defaulted to "balanced" — community-measured ~15% llama.cpp
  ## throughput loss vs performance (found set to balanced 2026-07-20).
  ## ppd persists the profile in /var/lib, but pin it at boot so a fresh
  ## state dir or DE change can't silently regress inference speed.
  systemd.services.power-profile-performance = {
    description = "Pin power-profiles-daemon profile to performance";
    wantedBy = [ "multi-user.target" ];
    after = [ "power-profiles-daemon.service" ];
    requires = [ "power-profiles-daemon.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.power-profiles-daemon}/bin/powerprofilesctl set performance";
    };
  };

  imports =
    [
      ./disk-config-btrfs.nix
      ./steam-fix.nix

      # user specific
      ./user.nix

      # display
      ./kanshi.nix
      ../../desktop/niri/user-window-rules.nix
      ../../desktop/niri/user-overrides.nix
    ];

  networking = {
    networkmanager = {
      enable = true;
    };
  };

  # --------------------------------------------------------------------------------------
  # Boot
  # --------------------------------------------------------------------------------------

  boot.loader = {
    timeout = 5;

    systemd-boot = {
      enable = true;
      configurationLimit = 4;
      consoleMode = "max";
    };

    efi = {
      canTouchEfiVariables = true;
      # assuming /boot is the mount point of the  EFI partition in NixOS (as the installation section recommends).
      efiSysMountPoint = "/boot";
    };

    # grub = {
    #   # despite what the configuration.nix manpage seems to indicate,
    #   # as of release 17.09, setting device to "nodev" will still call
    #   # `grub-install` if efiSupport is true
    #   # (the devices list is not used by the EFI grub install,
    #   # but must be set to some value in order to pass an assert in grub.nix)
    #   devices = [ "nodev" ];
    #   efiSupport = true;
    #   enable = true;
    #   # set $FS_UUID to the UUID of the EFI partition
    #   extraEntries = ''
    #     menuentry "Windows" {
    #       insmod part_gpt
    #       insmod fat
    #       insmod search_fs_uuid
    #       insmod chain
    #       search --fs-uuid --set=root $FS_UUID
    #       chainloader /EFI/Microsoft/Boot/bootmgfw.efi
    #     }
    #   '';
    #   useOSProber = true;
    # };
  };

  ## Settings that supposedly increase gaming perf and prevent HDMI audio dropouts during gaming
  boot.kernelParams = [
    "preempt=full"    # Realitime latency
    "nohz_full=all"   # Reduce latency for realtime apps
    "threadirqs"      # forces most interrupt handlers to run in a threaded context, thus reducing input latency.
    # "video=3840x2160@60"
    # "video=efifb"
  ];

  boot.kernelPackages = pkgs.linuxPackages_latest;

  # --------------------------------------------------------------------------------------
  # Hardware specific
  # --------------------------------------------------------------------------------------

  boot.kernelModules = [ "snd-hda-intel" "kvm-amd" ];

  ## The case power button must only ever power the machine ON. A press on a
  ## running system does nothing: niri hands the key back to logind (see
  ## niri.nix, input.power-key-handling), and logind drops it here rather than
  ## running its default poweroff. Both halves are required — disabling one
  ## just moves the shutdown/suspend to the other handler.
  ## Note this cannot disable the firmware's ~4s force-off override, which
  ## never reaches the OS; that one is a BIOS setting if it bothers you.
  ## The Telink wireless receiver exposes a System Control collection, so the
  ## keyboard can send KEY_POWER/KEY_SLEEP too — the same stray press could
  ## arrive as a suspend key and sail past HandlePowerKey. Drop those as well;
  ## deliberate suspends still go through the Mod+Shift+S dialog.
  services.logind.settings.Login = {
    HandlePowerKey = "ignore";
    HandlePowerKeyLongPress = "ignore";
    HandleSuspendKey = "ignore";
    HandleHibernateKey = "ignore";
  };

  ## Onboard Bluetooth and ASMedia ASM4242 USB4 (previously provided by the laptop module)
  ## THIS BOX DECLARED NO CPU VENDOR AT ALL, and two things were wrong
  ## because of it. AMD microcode updates were not being applied — this is
  ## a Ryzen 7 9700X and `hardware.enableRedistributableFirmware` is on, so
  ## there was nothing stopping them but the missing line. And
  ## `services.thermald` had nothing to gate on: it is Intel's thermal
  ## daemon (Intel P-state, RAPL, DTS), the shared module enables it
  ## fleet-wide, and on AMD it looks for `coretemp`, finds none and exits 1
  ## at init. The sensors are there — k10temp, amdgpu, two nvme, two
  ## spd5118 — they are simply not ones thermald can read.
  ##
  ## The cost was not the daemon. `switch-to-configuration` returns 4 when
  ## any unit fails to start, so EVERY rebuild on this host has exited 4
  ## since it was built, and "that is just thermald" is a sentence nobody
  ## should have to learn: it is how a real unit failure gets waved past.
  hardware.cpu.amd.updateMicrocode = pkgs.lib.mkDefault config.hardware.enableRedistributableFirmware;

  hardware.bluetooth.enable = true;
  services.blueman.enable = true;
  services.hardware.bolt.enable = true;

  ## Experimental

  nix.settings.extra-platforms = [ "i686-linux" ];
  nix.settings.sandbox = true;
  boot.binfmt.emulatedSystems = [ "i686-linux" ];
  # boot.kernel.sysctl."abi.vsyscall32" = 1;
}

