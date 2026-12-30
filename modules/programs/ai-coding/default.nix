# Personal AI coding harnesses + OpenRouter commands.
#
# THE HARNESSES ARE genai-dev's (programs.genai-dev, ~/Code/genai-dev). This
# module decides what they point at — the profiles, from hostParams.aiCoding
# and genai-server's published catalog — and keeps the host policy genai-dev
# has no business knowing: the subscription `claude` (claude-auth, Remote
# Control), its managed settings and notify hook, the genai gateway's tool
# lists, the fleet memory text, and the egress deny firewall. Every command
# below has its own config dir, so none clobbers the subscription / corp
# logins:
#
#   - claude-local         -> Claude Code via the genai-server control
#                             plane (~/.claude-local; pre-tuned env, plus
#                             the stack's tools over MCP). Runs
#                             hostParams.aiCoding.localModel and holds
#                             agentReserve tokens of its window back for
#                             background subagents; --no-reserve opts out.
#   - opencode-local       -> opencode via the control plane (~/.opencode-local)
#   - hermes-local         -> Hermes via the control plane (~/.hermes-local);
#     hermes                  plain `hermes` with the same config, non-Netflix
#                             hosts only (~/.hermes)
#   - zcode-local          -> ZCode (Z.ai's coding agent, built from source
#                             in genai-dev's pkgs/zcode) via the control plane
#                             (~/.zcode-local; the same windows, reserve and
#                             compaction point as claude-local)
#   - qwen                 -> Qwen Code (Alibaba's gemini-cli fork) with the
#                             fleet as its modelProviders catalog (~/.qwen)
#
# OpenRouter lives entirely here (never in nflx-nixcfg). On EVERY host:
#
#   - claude-openrouter    -> Claude Code via OpenRouter (~/.claude-openrouter)
#   - opencode-openrouter  -> opencode via OpenRouter (~/.opencode-openrouter)
#
# both reading the key from the shared agenix secret `openrouter-api-key` at
# run time (never in the nix store).
#
# The default `claude` (subscription) comes from base-user's claude-code on
# every host, behind the claude-auth wrapper here everywhere but a Netflix
# host (nflx-nixcfg defines its own `claude` there). The default `opencode` package is installed here only on
# non-Netflix hosts; on Netflix nflx-nixcfg provides it (and its `*-vanilla`
# personal-login variants). NOTHING HERE CONFIGURES THAT COMMAND any more —
# it is whatever the host it is on says it is, and the local fleet is
# `opencode-local` on every host including the ones where the plain name is
# already spoken for.
#
# CLAUDE_CODE_OAUTH_TOKEN comes from the shared agenix secret
# `claude-code-oauth-token` (see claudeOauthTokenFile). The claude-auth
# wrapper sets or clears it each time `claude` starts, per
# hostParams.aiCoding.claudeRemoteControl; only a Netflix host still exports
# it into the whole session. The claude-openrouter / claude-local wrappers
# unset it.
{ config, pkgs, lib, inputs, ... }:

let
  userParams = config.hostParams.user;
  genaiDevLib = inputs.genai-dev.lib;

  ## Claude Code's BACKGROUND slot (titles, small classification calls).
  ## Empty pins it to the session's main model, which is the historical
  ## behaviour. Named for Claude Code specifically because qwen-code has an
  ## unrelated `fastModel` setting of its own further down.
  claudeBackgroundModel = config.hostParams.aiCoding.claudeBackgroundModel;

  ## Claude Code's AUTO MODE, which is a different slot and a different
  ## question — see the options. The classifier runs on the SONNET slot, not
  ## the background one, and its 60s deadline is what a slow prefill loses.
  claudeAutoModeModels = config.hostParams.aiCoding.claudeAutoModeModels;
  claudePermissionMode = config.hostParams.aiCoding.claudePermissionMode;
  claudeRemoteControl = config.hostParams.aiCoding.claudeRemoteControl;

  ## What every *-local harness defaults to. One option, read in three
  ## places, so they cannot drift apart the way they did.
  localModel = config.hostParams.aiCoding.localModel;

  ## the conversation split it rather than getting one each.

  ## Pool held back from the conversation so a background subagent has
  ## somewhere to run. See the option: the server's slots share ONE pool the
  ## size of the window, so the window is not the conversation's budget.
  agentReserve = config.hostParams.aiCoding.agentReserve;
  claudeCompactAt = config.hostParams.aiCoding.claudeCompactAt;

  ## The model list comes from the genai-server flake, not from a copy here.
  ##
  ## It used to be written out three times — opencode, qwen-code, hermes —
  ## and adding a model to the server did not add it to any of them. MiniMax
  ## sat unreachable in all three that way. genai-server publishes the list
  ## instead, with the sampling and window each model is served with, and
  ## updating the flake input is now the whole update.
  ##
  ## Read it from the FLAKE INPUT, which every host has. It used to read
  ## `config.services.genai-server.harnessModels`, and that is a NixOS
  ## option — it exists only on the one host that imports and enables the
  ## module. Everywhere else it silently evaluated to `{ }`, which is not
  ## "no models" in any useful sense: this module ships the harnesses on
  ## every host and they all point at the same fleet. The damage
  ## was worst in claude-local, where an empty list means no context
  ## table, so CLAUDE_CODE_AUTO_COMPACT_WINDOW went unset and Claude Code
  ## fell back to assuming 200k against a 128k model.
  ##
  ## The option still wins where it exists: on the box that runs the fleet
  ## it is the exact served set, including models that host enables for
  ## itself and excluding any its hardware
  ## floors skip. Off that box the flake's shipped catalog is the truth.
  hostGenaiModels = config.services.genai-server.harnessModels or { };
  ##
  ## Plus what only the veritons run. "The exact served set" of the box in
  ## front of you is not the fleet's: DeepSeek V4.1 takes both of them, so
  ## logistikon's own list leaves it out though the controller routes to it.
  genaiModels =
    if hostGenaiModels != { }
    then lib.getAttrs [ "deepseek41-748b-a16b" "deepseek41-748b-a16b-uc" ]
           inputs.genai-server.lib.harnessModels
         // hostGenaiModels
    else inputs.genai-server.lib.harnessModels;
  orCfg = userParams.openrouter;
  username = userParams.username;

  # THE CONTROL PLANE, not a node. Both endpoints below are
  # controller-scoped in genai-server's `serviceScope`, so this is the only
  # address either of them has ever had an answer at.
  #
  # It used to be `logistikon.lan`, from when that box was the whole
  # deployment, and the move to a control plane did not take these with it.
  # The models kept working, which is why nobody looked: genai-server ran a
  # LiteLLM on every machine (it was the one service missing from the role
  # table) so the node answered :4000 anyway. The MCP half did not and never
  # had — no node listens on the gateway's port — so all three harnesses
  # here spent weeks configured with a tool endpoint that refused every
  # connection, while the sessions themselves looked perfectly healthy.
  # genai-server scopes LiteLLM to the controller as of 2026-08-18, which
  # removes the copy that was covering for the stale address.
  #
  # WHAT THIS GIVES UP, said plainly because it was won by an outage. The
  # old arrangement pinned logistikon to loopback so that a hijacked
  # resolver or a VPN kill-switch could not strand the machine that hosted
  # the models (Mullvad's default "block local network sharing" did exactly
  # that on 2026-07-31). Loopback is not available any more — a node runs no
  # bridge to loop back to — so the route to the controller is now on the
  # path for every host including this one. An ADDRESS rather than a name
  # keeps the resolver off it, which is the half that can still be removed;
  # see hostParams.aiCoding.controllerHost.
  genaiHost = config.hostParams.aiCoding.controllerHost;
  genaiBaseUrl =
    "http://${genaiHost}:${toString config.hostParams.aiCoding.controllerLitellmPort}";
  genaiApiUrl = "${genaiBaseUrl}/v1";
  # The stack's MCP gateway (genai-server's `ports.mcpGateway`), a generic
  # OpenAPI->MCP bridge over its tool servers. Not remapped by the platform
  # hosting the controller, so unlike the bridge's port this is the stack's
  # own number.
  genaiMcpUrl = "http://${genaiHost}:8899/mcp";

  # Key file: explicit option wins; otherwise auto-detect the conventional
  # shared agenix secret `openrouter-api-key` if it's declared.
  apiKeyFile =
    if orCfg.apiKeyFile != null then orCfg.apiKeyFile
    else if config.age.secrets ? "openrouter-api-key"
    then config.age.secrets."openrouter-api-key".path
    else null;

  # Claude subscription token (`claude setup-token`) from the shared agenix
  # secret `claude-code-oauth-token`, if it's declared. Read at run time by
  # claude-auth below (or, on a Netflix host, at session login, see
  # home.sessionVariablesExtra), so it never lands in the nix store.
  claudeOauthTokenFile =
    if config.age.secrets ? "claude-code-oauth-token"
    then config.age.secrets."claude-code-oauth-token".path
    else null;

  # The plain `claude`, ahead of base-user's claude-code on PATH (hiPrio in
  # home.packages). It picks the login method each time Claude starts, from
  # hostParams.aiCoding.claudeRemoteControl, instead of trusting what the
  # desktop session exported when you logged in:
  #   - Remote Control host: drop CLAUDE_CODE_OAUTH_TOKEN so the host's own
  #     /login is used. An inherited token makes Remote Control fail with
  #     "Claude.ai login was rejected", and /login only rescues the session
  #     it's typed in. Seen 2026-12-01: tmux restarted under a niri started
  #     before antikythera's switch, so every new session had the token back.
  #   - token host: read the token from the secret now. It's no longer in
  #     the whole session's environment, only Claude's, and switching the
  #     option takes effect at the next launch after a rebuild, without
  #     logging out of the desktop.
  # Not on a Netflix host: nflx-nixcfg ships its own `claude` there.
  # `exec -a claude` keeps argv[0] the plain `claude` it always was, so
  # tmux-claude-fork, which re-runs argv[0] off PATH, comes back through here.
  claudeAuthWrapped = !userParams.nflxHost
    && (claudeRemoteControl || claudeOauthTokenFile != null);
  claude-auth = pkgs.writeShellScriptBin "claude" (
    (if claudeRemoteControl then ''
      unset CLAUDE_CODE_OAUTH_TOKEN
    '' else lib.optionalString (claudeOauthTokenFile != null) ''
      if [ -r "${claudeOauthTokenFile}" ]; then
        export CLAUDE_CODE_OAUTH_TOKEN="$(${pkgs.coreutils}/bin/cat "${claudeOauthTokenFile}")"
      fi
    '') + ''
      exec -a claude ${pkgs.claude-code}/bin/claude "$@"
    '');

  # Statusline for Claude Code showing 5h/7d rate-limit usage. Built from
  # the claude-statusbar flake input, so `nix flake update` pulls latest.
  claude-statusbar = pkgs.callPackage ../../../pkgs/claude-statusbar {
    src = inputs.claude-statusbar;
  };

  # StatusLine config shared by both claude and claude-local.
  claudeStatusBarSettings = builtins.toJSON {
    statusLine = {
      type = "command";
      command = "/etc/profiles/per-user/${username}/bin/cs render";
      refreshInterval = 1;
    };
  };

  # Claude Code reads these only from the mutable ~/.claude/settings.json
  # (no managed/system scope carries them), so declare them by merging the
  # keys in at activation time and leaving the rest of the file to Claude
  # Code. includeCoAuthoredBy=false: no "Co-Authored-By: Claude" trailers in
  # commit messages. statusLine points at the claude-statusbar flake's `cs`
  # binary (see home.packages); on Netflix hosts nflx-nixcfg merges the same
  # `cs render` into ~/.claude and ~/.claude-vanilla.
  claudeManagedSettings = builtins.toJSON (lib.recursiveUpdate claudeNoBugReports ({
    includeCoAuthoredBy = false;
    statusLine = (builtins.fromJSON claudeStatusBarSettings).statusLine;
  } // claudeTerminalSettings // claudeAgentSettings
    # See hostParams.aiCoding.claudeRemoteControl. The two push toggles are
    # /config's "Push when actions required" / "Push when Claude decides";
    # they only reach the phone through a Remote Control session.
    // lib.optionalAttrs claudeRemoteControl {
      remoteControlAtStartup = true;
      inputNeededNotifEnabled = true;
      agentPushNotifEnabled = true;
    }));

  # No bug reports to Anthropic and no feedback survey, from claude and every
  # claude-<profile> alike (2026-12-06). What each key does, and the binary
  # it was checked against, is in genai-dev's lib/claude.nix.
  claudeNoBugReports = genaiDevLib.claude.noBugReports;


  # Claude Code's own multi-agent features, picked over the third-party
  # managers (2026-11-29). Agent view (`claude --bg`, `claude agents`,
  # `claude attach`) is on by default and needs nothing here; tmux needs
  # the alternate screen for it (see the zsh `claude` wrapper in
  # modules/desktop/tmux). Agent teams are experimental and off unless
  # this env var is set; teammateMode "auto" opens each teammate as a tmux
  # split pane when the lead runs inside tmux, in-process elsewhere.
  # Teammates inherit the lead's permission mode, bypass included. Plain
  # `claude` only: claude-local culls its tools to save context, and a team
  # there would just queue on one GPU slot.
  claudeAgentSettings = {
    env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1";
    teammateMode = "auto";
  };

  # How claude and claude-local behave in the terminal. Both run inside
  # tmux (modules/desktop/tmux), in foot or kitty.
  #   tui = "default": the classic renderer, drawn in the normal screen, so
  #     the conversation lands in tmux's scrollback. "fullscreen" draws on
  #     the alternate screen, which that tmux config turns off
  #     (alternate-screen off), so its frames were painted over the normal
  #     screen and left behind. tmux 3.7+ passes synchronized output
  #     through, which is what used to make the classic renderer flicker.
  #   hooks.Notification = claude-notify, preferredNotifChannel =
  #     "notifications_disabled": desktop notifications come from the hook
  #     (claude-notify.sh), titled with the session's name and what it is
  #     waiting for ("Finished", "Needs permission", "Question"). Claude
  #     Code's own just say "Claude Code", and its idle one, "Claude is
  #     waiting for your input", reads like a question. Claude Code runs the
  #     hook before its channel whatever the channel is, so turning the
  #     channel off only drops the duplicate. None of the built-in channels
  #     fit foot anyway: "auto" only recognises Ghostty, iTerm2 and kitty,
  #     so under foot it sent nothing, and "kitty" sends OSC 99 in three
  #     chunks (title d=0, body with d left at its default of 1, then an
  #     empty a=focus chunk). The body already ends the notification, so
  #     foot shows the empty chunk as a second, blank one (osc.c
  #     kitty_notification, foot 1.28). The hook sends OSC 99 as two chunks
  #     on the session's terminal, through tmux's DCS passthrough, so tmux
  #     needs allow-passthrough, and foot needs
  #     desktop-notifications.inhibit-when-focused=no to show one from an
  #     agent in a background tmux window (modules/desktop/foot); the hook
  #     itself skips a pane that is on screen in a focused client.
  claudeTerminalSettings = {
    tui = "default";
    preferredNotifChannel = "notifications_disabled";
    hooks.Notification = [
      { hooks = [ { type = "command"; command = lib.getExe claudeNotify; } ]; }
    ];
  };

  claudeNotify = pkgs.writeShellApplication {
    name = "claude-notify";
    runtimeInputs = with pkgs; [ coreutils gawk gnused jq tmux ];
    text = builtins.readFile ./claude-notify.sh;
  };

  mergeClaudeSettings = pkgs.writeShellScript "claude-settings-merge" ''
    set -eu
    settings="$HOME/.claude/settings.json"
    mkdir -p "$HOME/.claude"
    [ -s "$settings" ] || echo '{}' > "$settings"
    tmp=$(mktemp)
    # Deep merge (`*`, as claude-local's does): `env` is an object, and a
    # shallow `+` would drop any variable added to it by hand.
    ${pkgs.jq}/bin/jq --argjson managed ${lib.escapeShellArg claudeManagedSettings} \
      '. * $managed' "$settings" > "$tmp"
    mv "$tmp" "$settings"
  '';

  # THE GENAI TOOLS A CODING SESSION WILL NEVER CALL, and what carrying
  # them costs. One list, rendered into every harness that can express it
  # (Claude Code's deny rules, opencode's `tools` map, ZCode's
  # --disallowed-tools), because the
  # judgement is about the tools and not about the client.
  #
  # MEASURED 2026-08-18 against a stub endpoint — the method the workflow_
  # rule below already used, and no GPU: point a harness at a server that
  # records the request and answers once, then read the tool block it sent.
  # Claude Code 2.1.223 sends 58 tools, ~116k chars ~= 29k tokens, on EVERY
  # turn. That is 30% of qwen38-27b-96k's 96k window and 23% of qwen38-27b-128k's 128k
  # spent before a file is read. 34 of those tools (~12.3k tokens) are the
  # gateway's.
  #
  # Grouped by the gateway's own upstreams — `curl <controller>:8899/tools`
  # prints name -> upstream, which is how to re-derive this list rather than
  # trusting it:
  #
  #   media  19 tools ~10.8k tok   image generation and editing, faces, TTS, STT
  #   rag     7 tools  ~1.0k tok   four of them writes
  #   memory  6 tools  ~0.9k tok
  #   code    1 tool   ~0.4k tok   sandbox VM that cannot see this checkout
  #   search  1 tool   ~0.1k tok   web_search, the reason any of this is here
  #
  # KEPT: `web_search` and the three READ tools of the knowledge
  # collections. The call is per FAMILY rather than per tool, because a
  # family is what a tool server is:
  #   * media — a coding harness does not render pictures, and this is the
  #     whole 10.8k.
  #   * memory — Claude Code has its own memory and its own CLAUDE.md. A
  #     second store that only one of the two ever writes is worse than
  #     neither, because it looks like the box remembers.
  #   * rag writes and `drop_collection` — a coding session has no business
  #     mutating the box's collections, and dropping one is destructive
  #     enough that genai-server confirm-gates it.
  #   * `run_code` — Bash is right here. The sandbox is an ephemeral VM that
  #     cannot reach this machine, so the only code it can run is code this
  #     session has no interest in.
  #
  # BOTH HALVES ARE WRITTEN OUT because the harnesses need opposite ones:
  # hermes takes a whitelist, Claude Code and opencode can only be told what
  # to leave out. Together they are the gateway's inventory partitioned, and
  # `keep` is the half that survives a tool server gaining a tool — which is
  # the standing cost of the other two: something added to media-tools
  # arrives in a coding session ENABLED and unnamed, and the only thing that
  # notices is the window. The gateway's own comment celebrates precisely
  # that ("a tool added to a tool server appears here on the next refresh,
  # with nothing to update on this side"), and it is right, for chat.
  #
  # So: re-run the curl after adding a tool server, and expect `drop` to
  # need a line. `keep` will not.
  genaiCodingTools = {
    keep = [
      "web_search"
      # The READ side of the knowledge collections, ~440 tokens for all
      # three: looking something up in the box's own documents mid-task is
      # a plausible thing for a coding session to want.
      "list_collections" "list_documents" "search_documents"
    ];
    drop = [
      # media
      "create_mask" "edit_image" "face_frame_from_video" "generate_image"
      "generate_image_with_face" "group_faces_in_folder" "inpaint_image"
      "list_people" "list_regions" "photo_of_person" "portrait_from_video"
      "reimagine_image" "smart_edit" "swap_face" "swap_face_fast"
      "swap_face_full" "text_to_speech" "transcribe_audio" "who_is_this"
      # memory
      "consolidate_memories" "forget" "list_memories" "observe_conversation"
      "recall" "remember"
      # rag: the writes and the destructive one
      "drop_collection" "ingest_path" "ingest_text" "ingest_url"
      # sandbox
      "run_code"
    ];
  };

  # THE GATEWAY'S FAMILY ENDPOINTS, not /mcp, for every harness that can
  # only be told what to leave out — claude-local, opencode-local and
  # zcode-local. hermes takes the allowlist above and is the one exception.
  #
  # A list of what to leave out goes stale the day the gateway grows a
  # tool, and it did: on 2026-12-03 claude-local, still on /mcp, was handed
  # 15 gateway tools of which 11 (start_workflow, run_template,
  # combine_images, job_status, fetch_url and six more) were in neither
  # half of genaiCodingTools — measured by capturing the request against a
  # stub endpoint. Asking for the two families a coding session uses means
  # a tool added to media, memory or code never arrives here at all, which
  # is the property hermes gets from its allowlist. `drop` still applies,
  # to each server, for the knowledge writes; its media, memory and sandbox
  # names now match nothing and cost nothing.
  #
  # The attribute names ARE the server names, so they are also the prefix
  # of every tool name a harness derives (`mcp__genai-web__web_search` in
  # Claude Code and ZCode, `genai-web_web_search` in opencode).
  genaiCodingMcpFamilies = { genai-web = "/web"; genai-knowledge = "/knowledge"; };

  # Everything claude-local gets that plain `claude` does not, beyond
  # the wrapper's env: the statusline (shared) plus the tool exclusions
  # below.
  #
  # WEBSEARCH IS DENIED BECAUSE IT CANNOT WORK HERE, and this is the one
  # rule that is about correctness rather than context. Claude Code sends it
  # as an ordinary client tool — verified in the same capture, no
  # server-side `type` on it — so the model can call it and does; what it
  # cannot do is answer, because the search behind it is Anthropic's and
  # this harness talks to the controller's bridge. The failure lands
  # mid-task as a tool error instead of arriving as "this harness has no
  # web", which is the worse of the two.
  #
  # `mcp__genai-web__web_search` is the replacement and was already on the
  # gateway: SearXNG on the controller, 473 chars of schema against
  # WebSearch's 877. Denying the built-in is also what stops a model
  # choosing the broken one when both are offered.
  #
  # WEBFETCH IS DELIBERATELY KEPT. It fetches the URL from THIS machine and
  # answers a prompt against it with the endpoint's own small-fast model,
  # which the wrapper pins to the local fleet — so it works, and nothing on
  # the gateway replaces it (`ingest_url` files a URL into a collection,
  # which is a different act, and is denied above).
  #
  # NO VIDEO RULE ANY MORE. There used to be an `mcp__genai__workflow_*`
  # deny here, to keep the curated ComfyUI graphs out if genai-server's
  # `mediaTools.chatWorkflows` were ever turned on for Open WebUI's sake.
  # Those graphs live on the gateway's media family, which this harness no
  # longer connects to (genaiCodingMcpFamilies), so the rule would name
  # tools that cannot arrive.
  #
  # A deny rule whose tool name is a bare glob REMOVES the tool from the
  # model's context rather than merely refusing the call, which is what
  # makes it worth writing at the client at all (verified on Claude Code
  # 2.1.223 against a stub endpoint). A name matching nothing is not a
  # startup warning — names containing `_` or `*` are exempt from that
  # check — so the drop list's media and memory names cost nothing.
  #
  # The culled BUILT-IN tools are genai-dev's builtinsOffForSingleSlot (see
  # lib/claude.nix there for each one and why); the gateway half of the deny
  # list, genaiCodingTools.drop for each family server, is appended by
  # genai-dev from the profile's mcpServers.<name>.exclude, so it is spelled
  # once for every harness. Measured end to end against the stub: 58
  # tools/~29.0k tokens -> 17 tools/~6.1k, ~23k of window back every turn.
  claudeLocalManagedSettings = lib.recursiveUpdate claudeNoBugReports (claudeTerminalSettings // {
    inherit (builtins.fromJSON claudeStatusBarSettings) statusLine;
    env = genaiDevLib.claude.noTelemetryEnv;
    permissions.deny = [ "WebSearch" ] ++ genaiDevLib.claude.builtinsOffForSingleSlot;
  });

  # A managed CLAUDE.md for claude-local, and the one thing it has to say:
  # DELEGATE SYNCHRONOUSLY.
  #
  # `Agent` runs in the background by default — 2.1.223's own wording is
  # "Subagents run in the background by default ... Pass
  # `run_in_background: false` for a synchronous run" — which puts the
  # conversation and the agent on the card AT THE SAME TIME. Here that is
  # the expensive kind of concurrency: llama-server takes n_slots = 4
  # (`-np` is unset) and the slots share ONE KV pool the size of the
  # model's window, so two live streams split the window instead of each
  # getting one.
  #
  # Measured 2026-08-18 on qwen38-27b-128k: a 63,761-token conversation plus a
  # 32,730-token background subagent exhausted the 131,072 pool, and both
  # then retried for twenty minutes at 100% GPU without completing
  # anything — each attempt re-prefilling ~90k tokens for 73s before
  # llama.cpp returned 500 "Context size has been exceeded.". LiteLLM
  # cannot rescue that: it classifies a 500 as an InternalServerError, so
  # `context_window_fallbacks` (which does carry qwen38-27b-128k -> qwen38-27b-224k) never
  # applies and the ladder is not consulted.
  #
  # NOT the same problem as ANTHROPIC_DEFAULT_HAIKU_MODEL, which was
  # measured INERT on this box on 2026-08-03 — see logistikon's config.
  # Background traffic does not go through that slot; subagents do go
  # through this one.
  #
  # It is written to a file of its own with CLAUDE.md importing it, rather
  # than into CLAUDE.md directly, for the same reason the settings above
  # are a jq merge and not a write: this half is managed and gets
  # overwritten, anything put beside it by hand survives.
  claudeLocalMemoryFile = "genai-fleet.md";
  claudeLocalMemory = ''
    # Running on the local fleet

    This session reaches ONE shared GPU through `claude-local`. Other
    people, and image and video work, share that card.

    ## Background agents are fine here, within a budget

    The default model (the 125B family, on the Strata engine) answers ONE
    request at a time: a background agent's turns wait for yours and yours
    for its, so delegating buys a second context, not parallel speed. Each
    stream's state stays in RAM between turns, so taking turns does not
    re-read either prompt.

    On the other models the slots do NOT get a context window each: they
    share ONE pool the size of the model's window. Your conversation and
    any background agent spend the same budget, and two streams that no
    longer fit it BOTH fail with `Context size has been exceeded.`, after
    re-prefilling their whole prompt first. Each failed attempt costs about
    a minute and retrying does not help.

    This session holds ${toString agentReserve} tokens of that pool back
    from the conversation: the window you were told about is already the
    served window minus the reserve, so the room is there and nothing you
    do will compact into it. Use `Agent` normally, background included.

    The reserve is a floor, not a licence. The budget is
    `sum(context + max_tokens) < window` across everything live at once,
    and ${toString agentReserve} tokens holds about two agents at the size
    these usually run. Half a dozen at once will still exhaust it.

    Run `claude-local -l` to see both numbers. If they are the same, the
    session was started with `--no-reserve` and you should pass
    `run_in_background: false` when you delegate — that parks the parent so
    only one stream is live at a time.

    ## Retrieval and memory cost a model swap

    The embedding, rerank and speech-to-text models cannot share the card
    with ANY chat model. They still work — a call unloads the chat model —
    but loading it back is a cold start plus a FULL re-prefill of this
    conversation: a hybrid cannot rewind recurrent state, and the state the
    engine kept goes with the process. On a long session that is a minute or more,
    so batch retrieval (`search_documents`) rather than interleaving it.
    Web search does not use them and costs nothing of the kind.
  '';

  # ~/.claude-logistikon -> ~/.claude-local, and the same for hermes.
  #
  # A RENAME OF A DIRECTORY THAT HOLDS DATA IS A MIGRATION, never a new
  # default. These hold session history, MCP approvals and whatever Claude
  # Code has written next to the keys this module manages; a wrapper that
  # simply started pointing somewhere else would come up looking healthy
  # with an empty history, which is the failure that reports nothing.
  #
  # ENTRY BY ENTRY rather than `mv` of the whole directory, because home-
  # manager may already have created the new one (it manages
  # `.hermes-local/config.yaml`), and a whole-directory move that declines
  # when the target exists would then silently never run. Anything already
  # present on the new side wins and the old copy is LEFT — this never
  # overwrites and never deletes, so a partial migration is inspectable
  # rather than lost.
  migrateHarnessDirs = pkgs.writeShellScript "ai-harness-dirs-migrate" ''
    set -eu
    migrate() {
      old="$HOME/$1"; new="$HOME/$2"
      [ -d "$old" ] || return 0
      mkdir -p "$new"
      moved=0 kept=0
      for f in "$old"/* "$old"/.[!.]*; do
        [ -e "$f" ] || continue
        base=$(basename "$f")
        if [ -e "$new/$base" ]; then kept=$((kept + 1)); continue; fi
        mv "$f" "$new/$base"; moved=$((moved + 1))
      done
      if rmdir "$old" 2>/dev/null; then
        # Not `[ ... ] && echo`: under `set -e` a bare && list whose test
        # fails IS the statement's exit status, so the nothing-to-do case
        # would abort activation.
        if [ "$moved" -gt 0 ]; then
          echo "moved $moved entries from $1 to $2"
        fi
      else
        echo "$1 still holds $kept entr(ies) that $2 already has; left alone"
      fi
      return 0
    }
    migrate .claude-logistikon .claude-local
    migrate .hermes-logistikon .hermes-local
  '';

  ## THE SERVER'S DENY LIST, AS THIS MACHINE'S FIREWALL. See
  ## hostParams.aiCoding.egressDeny. Read from the flake input like the model
  ## list above, so a refresh there (`nix run .#update-egress-deny`) is a lock
  ## bump here rather than a second copy to keep in step.
  ##
  ## Its own nftables table, loaded by a oneshot rather than through
  ## `networking.nftables`, because this host's firewall is the iptables one
  ## and Mullvad keeps its own table: a reject in ANY table is final, so this
  ## holds inside the tunnel without touching either. Reject rather than
  ## drop, so a harness's curl fails at once instead of waiting out SYN
  ## retries. `nft list table inet genai_egress_deny` shows the counters.
  egressDenyOn = config.hostParams.aiCoding.egressDeny;
  ## `or { }` so a lock that predates the list still builds — and the
  ## warning below says nothing is being refused, rather than the build
  ## failing on a host somebody only meant to update.
  egressDenyCidrs = lib.unique (lib.concatMap (s: s.cidrs)
    (lib.attrValues (inputs.genai-server.lib.egressDeny or { })));
  egressDenyV6 = lib.filter (lib.hasInfix ":") egressDenyCidrs;
  egressDenyV4 = lib.filter (c: !lib.hasInfix ":" c) egressDenyCidrs;
  egressDenySet = name: type: cidrs: lib.optionalString (cidrs != [ ]) ''
    set ${name} {
      type ${type}
      flags interval
      auto-merge
      elements = { ${lib.concatStringsSep ", " cidrs} }
    }
  '';
  egressDenyRules = pkgs.writeText "genai-egress-deny.nft" ''
    table inet genai_egress_deny
    delete table inet genai_egress_deny
    table inet genai_egress_deny {
      ${egressDenySet "v4" "ipv4_addr" egressDenyV4}
      ${egressDenySet "v6" "ipv6_addr" egressDenyV6}
      chain output {
        type filter hook output priority filter; policy accept;
        ${lib.optionalString (egressDenyV4 != [ ])
          "ip daddr @v4 counter reject with icmpx type admin-prohibited"}
        ${lib.optionalString (egressDenyV6 != [ ])
          "ip6 daddr @v6 counter reject with icmpx type admin-prohibited"}
      }
    }
  '';


  ## THE MODEL GATEWAY (genai-dev, Bifrost), hostParams.aiCoding.gateway.
  ##
  ## Every cloud provider it can reach is one line here: the provider's
  ## Bifrost type, the agenix secret holding its key, and which of its
  ## models (from genai-dev's pinned catalogs, `nix run .#update-catalogs`
  ## there) the harness pickers show. A provider whose secret is not
  ## declared on this host is simply left out, so adding the secret to
  ## nixcfg-secrets is the whole of turning one on. Any model the provider
  ## serves still works by name (`claude-gw -m openai/<id>`); `pick` is only
  ## what the pickers list with a known window.
  ## Run one here (solo), or use a shared one (genai-dev's HomeFree app)
  ## through `remote`; either way the `gw` profile points at it.
  gatewayCfg = config.hostParams.aiCoding.gateway;
  gatewayLocal = gatewayCfg.enable;
  gatewayRemote = gatewayCfg.remote.url != null;
  gatewayOn = gatewayLocal || gatewayRemote;
  gatewayCloud = {
    anthropic = {
      type = "anthropic";
      secret = "anthropic-api-key";
      pick = [ "claude-opus-5-5" "claude-sonnet-5-5" "claude-haiku-5-5" "claude-fable-5-2" ];
    };
    openai = {
      type = "openai";
      secret = "openai-api-key";
      pick = [ "gpt-6.3-astra" "gpt-6.2-sol" ];
    };
    gemini = {
      type = "gemini";
      secret = "gemini-api-key";
      pick = [ "gemini-pro-latest" "gemini-flash-latest" ];
    };
    # The open-weight models no direct provider here serves.
    openrouter = {
      type = "openrouter";
      secret = "openrouter-api-key";
      pick = [
        "deepseek/deepseek-v4-pro" "z-ai/glm-5.4" "moonshotai/kimi-k3.1-pro"
        "qwen/qwen4-max" "minimax/minimax-m4" "x-ai/grok-4.7"
      ];
    };
  };
  ## Locally: the providers whose key secret this host has. Remote: the ones
  ## the shared gateway is said to serve (its keys live there).
  gatewayCloudOn =
    if gatewayRemote then lib.filterAttrs (n: _: lib.elem n gatewayCfg.remote.providers) gatewayCloud
    else lib.filterAttrs (_: p: config.age.secrets ? ${p.secret}) gatewayCloud;
  gatewayUrl = if gatewayRemote then gatewayCfg.remote.url else config.services.genai-dev.gateway.url;

  ## What the gw profile offers: the local fleet as `local/<id>` (with the
  ## windows and sampling genai-server publishes) and each enabled cloud
  ## provider's picks as `<provider>/<id>`.
  gatewayModels =
    genaiDevLib.catalog.prefix "local" (genaiDevLib.adapters.fromHarnessModels genaiModels)
    // lib.concatMapAttrs (n: p:
      genaiDevLib.catalog.prefix n (genaiDevLib.catalog.pick n genaiDevLib.catalogs.${n} p.pick))
      gatewayCloudOn;
  gatewayHasClaude = gatewayCloudOn ? anthropic;

in
{
  services.genai-dev.gateway = lib.mkIf gatewayLocal {
    enable = true;
    mode = "solo";
    providers = lib.mapAttrs (_: p: {
      inherit (p) type;
      apiKeyFile = config.age.secrets.${p.secret}.path;
    }) gatewayCloudOn // {
      # The fleet, Anthropic requests passed straight through to the bridge,
      # which has its own handling of thinking blocks for these models.
      local = { type = "anthropic-compatible"; baseUrl = genaiBaseUrl; };
    };
  };

  systemd.services.genai-egress-deny = lib.mkIf (egressDenyOn && egressDenyCidrs != [ ]) {
    description = "Refuse genai-server's egress deny sets on this machine";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-pre.target" ];
    before = [ "network-pre.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.nftables}/bin/nft -f ${egressDenyRules}";
      ExecStop = "${pkgs.nftables}/bin/nft delete table inet genai_egress_deny";
    };
  };

  ## networking.nftables flushes the WHOLE ruleset on every reload, which
  ## would delete the table above without a word. Nothing here enables it
  ## today; this says so the day something does.
  warnings = lib.optional (egressDenyOn && config.networking.nftables.enable)
    ("hostParams.aiCoding.egressDeny: networking.nftables is on and flushes"
      + " the ruleset on reload, which removes genai_egress_deny. Move it into"
      + " networking.nftables.tables.")
  ++ lib.optional (egressDenyOn && egressDenyCidrs == [ ])
    ("hostParams.aiCoding.egressDeny: the genai-server input publishes no"
      + " lib.egressDeny address ranges, so this machine refuses nothing."
      + " Update the input.");

  # localModel is the one name every harness resolves, and the 3.8 entries
  # carry genai-server's b10434 engine floor — below it they are dropped from
  # the catalog entirely, so a stale engine pin surfaces here as a build
  # failure that names the cause rather than as a 404 inside a session.
  assertions = [
    {
      assertion = !(gatewayLocal && gatewayRemote);
      message = "hostParams.aiCoding.gateway: set enable (run one here) or remote.url (use a shared one), not both.";
    }
    {
      assertion = gatewayRemote -> gatewayCfg.remote.keyFile != null;
      message = "hostParams.aiCoding.gateway.remote.url needs remote.keyFile: the shared gateway refuses calls without a virtual key.";
    }
    {
      assertion = builtins.hasAttr localModel genaiModels;
      message = "hostParams.aiCoding.localModel = \"${localModel}\" names no model this fleet serves."
        + " The 3.8 entries declare a llama.cpp floor of b10434 and genai-server drops them below it,"
        + " so check this host's engine pin before the spelling. Known: "
        + lib.concatStringsSep ", " (lib.attrNames genaiModels);
    }
    # A reserve the model cannot spare degrades at runtime, where the warning
    # goes to a session nobody is reading rather than to a build.
    {
      assertion = agentReserve == 0 || !(builtins.hasAttr localModel genaiModels)
        || agentReserve + 32768 < genaiModels.${localModel}.context;
      message = "hostParams.aiCoding.agentReserve (${toString agentReserve}) leaves too little of"
        + " localModel (\"${localModel}\"). It is subtracted from the served window before Claude Code"
        + " is told what it has, so it must leave room for a conversation plus two 16384-token replies.";
    }
  ];

  # Function form so `lib` is home-manager's extended lib (lib.hm.*).
  home-manager.users.${username} = { lib, ... }: {
    home.packages = [
      claude-statusbar
    ]
    # ONLY THE UNSUFFIXED NAMES ARE EVER GATED, and that is the rule rather
    # than a fact about these two. `opencode` and `hermes` collide with
    # nflx-nixcfg's own commands of those names on a work host, so they ship
    # elsewhere only. Everything genai-dev makes is `<tool>-<profile>`
    # (`claude-local`, `opencode-openrouter`, ...), which nflx-nixcfg does
    # not use and never has — checked, not assumed: it defines claude,
    # hermes, codex, genai, pi, agent-beach, newt and the `*-vanilla`
    # variants, and mentions no `-local` anywhere.
    #
    # So the profile commands are on EVERY host, including the work one, and
    # a future gate here must not reach them. Each also execs its underlying
    # binary by store path rather than off PATH, so `hermes-local` runs OUR
    # hermes on a machine where `hermes` is the corp gateway. That is the
    # property that makes shipping them everywhere safe.
    ++ lib.optionals (!userParams.nflxHost) [ pkgs.opencode ]
    # Must beat base-user's claude-code, which has the same bin/claude.
    ++ lib.optional claudeAuthWrapped (lib.hiPrio claude-auth);

    # Only on a Netflix host, where nflx-nixcfg's `claude` and `*-vanilla`
    # variants expect CLAUDE_CODE_OAUTH_TOKEN in the session; everywhere else
    # claude-auth sets it per launch. Read from the decrypted secret when the
    # desktop session starts. It ranks below ANTHROPIC_AUTH_TOKEN,
    # ANTHROPIC_API_KEY and apiKeyHelper, so the corp `claude` (apiKeyHelper)
    # keeps its gateway auth; it outranks /login, so `claude-vanilla` uses it.
    # Not on a claudeRemoteControl host, which uses its own /login instead
    # (see that option for why the two can't coexist).
    home.sessionVariablesExtra = lib.mkIf (userParams.nflxHost && claudeOauthTokenFile != null && !claudeRemoteControl) ''
      if [ -r "${claudeOauthTokenFile}" ]; then
        export CLAUDE_CODE_OAUTH_TOKEN="$(${pkgs.coreutils}/bin/cat "${claudeOauthTokenFile}")"
      fi
    '';

    # First: the merges below mkdir the new directories, so a migration
    # ordered after them would find a target that already exists and move
    # nothing.
    home.activation.aiHarnessDirs = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${migrateHarnessDirs}
    '';

    home.activation.claudeSettings = lib.hm.dag.entryAfter [ "aiHarnessDirs" ] ''
      run ${mergeClaudeSettings}
    '';

    # THE HARNESSES, through genai-dev. Each profile is an endpoint; each
    # harness enabled on it is a command and a config dir of its own:
    #
    #   local       genai-server's control plane (its LiteLLM bridge): the
    #               fleet's models from genai-server's lib.harnessModels,
    #               tuned for one shared GPU slot.
    #                 claude-local, opencode-local, hermes-local (and plain
    #                 `hermes` off Netflix), zcode-local, plain `qwen`
    #   openrouter  OpenRouter, key from the agenix secret.
    #                 claude-openrouter, opencode-openrouter
    programs.genai-dev = {
      enable = true;
      # After the old-dir migration, for the reason given at aiHarnessDirs.
      activationAfter = [ "aiHarnessDirs" ];

      profiles.local = {
        label = "Local fleet";
        # THE PROVIDER IS `local`, not the name of the machine the weights
        # sit on: the bridge addresses each node by its own suffix
        # (`<model>@<node>`) and the bare names fall through the fleet.
        providerId = "local";
        endpoint = {
          openai = genaiApiUrl;
          anthropic = genaiBaseUrl;
        };
        # Required by every client, checked by nothing on the bridge.
        apiKey = "dummy";
        models = genaiDevLib.adapters.fromHarnessModels genaiModels;
        defaultModel = localModel;
        # The gateway's web and knowledge families, one server each, minus
        # the knowledge writes (genaiCodingTools.drop).
        mcpServers = lib.mapAttrs (_: path: {
          url = "${genaiMcpUrl}${path}";
          exclude = genaiCodingTools.drop;
        }) genaiCodingMcpFamilies;
        tuning = {
          singleSlot = true;
          inherit agentReserve;
          maxOutputTokens = 16384;
          compactAt = claudeCompactAt;
          compactAtModels = config.hostParams.aiCoding.claudeCompactAtModels;
          autoModeModels = claudeAutoModeModels;
          permissionMode = if claudePermissionMode == "" then null else claudePermissionMode;
          backgroundModel = if claudeBackgroundModel == "" then null else claudeBackgroundModel;
        };
        hints = {
          autoModeModels = "hostParams.aiCoding.claudeAutoModeModels";
          compactAt = "hostParams.aiCoding.claudeCompactAt";
          compactAtModels = "hostParams.aiCoding.claudeCompactAtModels";
        };
      };

      profiles.openrouter = {
        label = "OpenRouter";
        endpoint = {
          openai = "https://openrouter.ai/api/v1";
          anthropic = "https://openrouter.ai/api";
        };
        apiKeyFile = apiKeyFile;
        defaultModel = orCfg.model;
      };

      harnesses.claude-code.profiles = {
        local = {
          settings = claudeLocalManagedSettings;
          # The whole-gateway server this used to declare under `genai`
          # would otherwise survive every activation beside the two family
          # servers, and bring back exactly the tools they leave out.
          removeMcpServers = [ "genai" ];
          memory = { name = claudeLocalMemoryFile; text = claudeLocalMemory; };
        };
        # OpenRouter's Anthropic endpoint wants x-api-key.
        openrouter.authVar = "ANTHROPIC_API_KEY";
        gw = lib.mkIf gatewayOn {
          gateway = true;
          roles = lib.optionalAttrs gatewayHasClaude {
            opus = "anthropic/claude-opus-5-5";
            sonnet = "anthropic/claude-sonnet-5-5";
            haiku = "anthropic/claude-haiku-5-5";
          };
        };
      };

      harnesses.opencode.profiles = {
        local = { };
        # opencode's builtin openrouter provider reads OPENROUTER_API_KEY, so
        # no config is written and no in-app key entry is needed.
        openrouter = {
          builtinProvider = "openrouter";
          keyEnv = "OPENROUTER_API_KEY";
        };
        gw = lib.mkIf gatewayOn { };
      };

      harnesses.hermes = {
        # Plain `hermes` with the same config, off Netflix only: there
        # nflx-nixcfg owns `hermes` and writes ~/.hermes/config.yaml itself.
        plainProfile = if userParams.nflxHost then null else "local";
        profiles.local = {
          providerName = "litellm";
          # THIS IS THE HARNESS THAT GETS AN ALLOWLIST: hermes reads
          # `tools.include` per MCP server (tools/mcp_tool.py,
          # _should_register), so it takes the WHOLE gateway and keeps only
          # what genaiCodingTools.keep names. A tool added to a tool server
          # does not reach it unless somebody adds it here.
          mcpServers.genai = {
            url = genaiMcpUrl;
            include = genaiCodingTools.keep;
          };
        };
        profiles.gw = lib.mkIf gatewayOn {
          mcpServers.genai = {
            url = genaiMcpUrl;
            include = genaiCodingTools.keep;
          };
        };
      };

      # The gateway profile: every model the gateway reaches, from any of
      # these harnesses. Claude Code's opus/sonnet/haiku slots go to Claude
      # through the gateway when the Anthropic key is there, and otherwise
      # follow the session's model.
      profiles.gw = lib.mkIf gatewayOn {
        label = "Gateway";
        providerId = "gw";
        endpoint = {
          openai = "${gatewayUrl}/v1";
          anthropic = "${gatewayUrl}/anthropic";
          gemini = "${gatewayUrl}/genai";
        };
        # Solo: loopback, no key checked (clients still want one). Shared:
        # this machine's virtual key.
        apiKey = if gatewayRemote then null else "dummy";
        apiKeyFile = if gatewayRemote then gatewayCfg.remote.keyFile else null;
        models = gatewayModels;
        defaultModel = if gatewayHasClaude then "anthropic/claude-sonnet-5-5" else "local/${localModel}";
        # The same genai tool families as the local profile.
        mcpServers = lib.mapAttrs (_: path: {
          url = "${genaiMcpUrl}${path}";
          exclude = genaiCodingTools.drop;
        }) genaiCodingMcpFamilies;
      };

      harnesses.zcode.profiles.local = { };

      harnesses.qwen-code = {
        enable = true;
        profile = "local";
      };

      # The rest of the harnesses, on the gateway profile: any model the
      # gateway reaches, from each. pi-gw, crush-gw, codex-gw; gemini-gw
      # only with a Gemini key (Gemini CLI can reach Gemini models only);
      # and Continue's ~/.continue/config.yaml for VS Code.
      harnesses.pi.profiles.gw = lib.mkIf gatewayOn { };
      harnesses.crush.profiles.gw = lib.mkIf gatewayOn {
        # No AI trailers in commits, as for claude and qwen.
        settings.options.attribution = { trailer_style = "none"; generated_with = false; };
      };
      harnesses.codex.profiles.gw = lib.mkIf gatewayOn { };
      harnesses.gemini-cli.profiles.gw = lib.mkIf (gatewayOn && gatewayCloudOn ? gemini) {
        model = "gemini-pro-latest";
      };
      # Continue's config takes a literal key, so only the solo gateway.
      harnesses.continue.profiles = lib.optional gatewayLocal "gw";

      # `ai <harness> -m <model>`: the gateway first (it has everything).
      ai.preferredProfiles = lib.optional gatewayOn "gw" ++ [ "local" ];
    };
  };
}
