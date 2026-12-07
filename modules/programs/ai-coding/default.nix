# Personal AI coding harnesses + OpenRouter commands.
#
# OpenRouter lives entirely here (never in nflx-nixcfg). On EVERY host we ship
# `claude-openrouter` and `opencode-openrouter`. They read the OpenRouter key
# from the shared agenix secret `openrouter-api-key` at runtime (never in the
# nix store) and keep their own isolated config dirs, so they never clobber the
# subscription / corp logins:
#
#   - claude-openrouter    -> Claude Code via OpenRouter (~/.claude-openrouter)
#   - opencode-openrouter  -> opencode via OpenRouter (isolated XDG dirs)
#   - opencode-local       -> opencode via the genai-server control plane
#                             (isolated XDG dirs, so it never touches the
#                             default or corp opencode config)
#   - claude-local         -> Claude Code via the genai-server control
#                             plane (~/.claude-local; pre-tuned env, plus
#                             the stack's tools over MCP — see below).
#                             Runs hostParams.aiCoding.localModel and holds
#                             agentReserve tokens of its window back for
#                             background subagents; --no-reserve opts out.
#   - zcode-local          -> ZCode (Z.ai's coding agent, built from source
#                             in pkgs/zcode) via the genai-server control
#                             plane (~/.zcode-local; the same windows,
#                             reserve and compaction point as claude-local,
#                             and the stack's web + knowledge tools)
#
# Hermes AI agent from Nous Research. Configured against the genai-server
# control plane; provides isolated config dirs on other hosts:
#
#   - hermes               -> Hermes CLI, non-Netflix hosts only, with the
#                             same genai-server config as hermes-local
#                             (~/.hermes)
#   - hermes-local         -> Hermes with the genai-server control plane
#                             pre-configured (~/.hermes-local)
#
# Qwen Code (Alibaba's gemini-cli fork):
#
#   - qwen36-35b-a3b                 -> pre-configured against the local genai-server
#                             via a modelProviders catalog in ~/.qwen36-35b-a3b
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
  ## Per-model replacements for that ceiling, as shell case branches.
  claudeCompactCase = lib.concatStringsSep "\n" (lib.mapAttrsToList (n: v:
    "        ${n}) COMPACT_CAP=${toString v}; COMPACT_PER_MODEL=1 ;;")
    config.hostParams.aiCoding.claudeCompactAtModels);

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
  ## itself (logistikon's `qwen-dense`) and excluding any its hardware
  ## floors skip. Off that box the flake's shipped catalog is the truth.
  hostGenaiModels = config.services.genai-server.harnessModels or { };
  genaiModels =
    if hostGenaiModels != { } then hostGenaiModels
    else inputs.genai-server.lib.harnessModels;
  ## 262144 -> "256k". Written the way people say a context window.
  ctxLabel = n: if n >= 1024 then "${toString (n / 1024)}k" else toString n;
  modelLabel = m: "${m.label} (${ctxLabel m.context})";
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

  # Export <var> from the decrypted key file at runtime, if configured.
  openrouterExportKey = var:
    lib.optionalString (apiKeyFile != null) ''
      if [ -r "${apiKeyFile}" ]; then
        export ${var}="$(${pkgs.coreutils}/bin/cat "${apiKeyFile}")"
      fi
    '';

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

  # Claude Code against OpenRouter's Anthropic-compatible endpoint. Its own
  # config dir keeps the OpenRouter API-key session from clobbering the
  # subscription OAuth login that the default `claude` uses. The session's
  # CLAUDE_CODE_OAUTH_TOKEN is dropped too: it ranks below ANTHROPIC_API_KEY,
  # but would be sent to OpenRouter whenever that key is missing or declined.
  claude-openrouter = pkgs.writeShellScriptBin "claude-openrouter" ''
    #!${pkgs.bash}/bin/bash
    unset CLAUDE_CODE_OAUTH_TOKEN
    export CLAUDE_CONFIG_DIR="$HOME/.claude-openrouter"
    export ANTHROPIC_BASE_URL="https://openrouter.ai/api"
    ${openrouterExportKey "ANTHROPIC_API_KEY"}${lib.optionalString (orCfg.model != null) ''export ANTHROPIC_MODEL="${orCfg.model}"
    ''}
    exec ${pkgs.claude-code}/bin/claude "$@"
  '';

  # opencode via OpenRouter. Isolated XDG dirs so it never touches the default
  # or corp opencode config; opencode's builtin openrouter provider reads
  # OPENROUTER_API_KEY from the env, so no in-app key entry is needed.
  opencode-openrouter = pkgs.writeShellScriptBin "opencode-openrouter" ''
    #!${pkgs.bash}/bin/bash
    export XDG_CONFIG_HOME="$HOME/.opencode-openrouter/config"
    export XDG_DATA_HOME="$HOME/.opencode-openrouter/data"
    mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
    ${openrouterExportKey "OPENROUTER_API_KEY"}
    exec ${pkgs.opencode}/bin/opencode "$@"
  '';

  # opencode against the genai-server control plane. Isolated XDG dirs for
  # the same reason as opencode-openrouter above, and one more that is the
  # whole point of this command existing:
  #
  # `opencode` MEANS DIFFERENT THINGS ON DIFFERENT MACHINES. On a work host
  # nflx-nixcfg owns that name and points it at the corp proxy; on a
  # personal one this module used to write the local fleet's provider into
  # the shared ~/.config/opencode/opencode.json. Same command, two servers,
  # decided by which laptop you happened to open — which is a coin-flip
  # about where a prompt goes, and no way to tell from the prompt.
  #
  # So the local one gets its own name and stops touching the default's
  # config at all. `opencode` is now whatever that host says it is,
  # `opencode-local` is this fleet everywhere, and `opencode-openrouter` is
  # OpenRouter — the same trio as claude/claude-local/claude-openrouter.
  # It carries no `pkgs.opencode` on the profile, so it is safe on a work
  # host where that name is already taken.
  opencode-local = pkgs.writeShellScriptBin "opencode-local" ''
    #!${pkgs.bash}/bin/bash
    export XDG_CONFIG_HOME="$HOME/.opencode-local/config"
    export XDG_DATA_HOME="$HOME/.opencode-local/data"
    mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME"
    exec ${pkgs.opencode}/bin/opencode "$@"
  '';

  # Claude Code against the genai-server control plane (its LiteLLM
  # Anthropic bridge). Own config dir so the dummy-token session never
  # clobbers the subscription OAuth login. Env block mirrors the tuning in
  # genai-server's README:
  #  - haiku/background + subagent traffic pinned to the SAME warm model
  #    (anything else 404s on llama-swap or thrashes swaps)
  #  - attribution header off: it mutates the prompt prefix and silently
  #    defeats llama-server's prefix cache (full re-prefill every turn)
  #  - nonessential traffic off: parallel background calls serialize on the
  #    single slot and evict the prompt cache
  #  - thinking models are now SAFE here. The Anthropic bridge used to
  #    drop reasoning_content entirely (it routed /v1/messages through the
  #    OpenAI Responses API); as of 2026-08-03 it routes through
  #    chat-completions and LiteLLM is patched so the streaming adapter
  #    stops dropping each content block's first delta. Verified end to
  #    end against qwen36-27b-128k.
  # WHY THERE IS NO MODEL PICKER. Claude Code's /model list is not a query
  # against the endpoint — it is three alias slots (opus/sonnet/haiku) plus
  # whatever you type. Pointing those at DIFFERENT models breaks on this box:
  # the haiku/background/subagent traffic runs CONCURRENTLY with the main
  # model, so a single-slot llama-swap ends up trying to hold two models at
  # once. On a 32GB card with a 23GB dense model that is not a slowdown, it
  # is a failure to start. Hence all four pinned to one value.
  #
  # So the model is chosen per SESSION instead: `claude-local -m <id>`,
  # or ANTHROPIC_MODEL in the environment. `-l` lists the fleet — generated
  # from genai-server's published catalog, so it cannot drift from the
  # server the way a hand-written list would.
  claudeModelIds = lib.attrNames genaiModels;
  claudeModelHelp = lib.concatMapStringsSep "\n" (n:
    let m = genaiModels.${n}; in
    "  ${n}${lib.fixedWidthString (lib.max 1 (18 - lib.stringLength n)) " " ""}${modelLabel m}")
    claudeModelIds;
  # id -> context, as a shell case. Claude Code has no idea how big a window
  # `qwen36-27b-128k` has: its table covers Anthropic model ids, and for
  # anything else it assumes the stock 200k. That is not cosmetic — it is why
  # a 128k model overflows instead of compacting, because auto-compaction
  # fires against the window Claude Code THINKS it has.
  # ALIASES GET A BRANCH TOO. `-m` takes any name llama-swap resolves, and
  # the catalog hands out aliases deliberately — `dense`, `uncensored`, and
  # `qwen-dense-uc` since that entry was retired onto qwen38-27b-uc-128k. An alias
  # that serves but has no branch here is the worst of both: the request
  # works, so nothing looks wrong, and the window silently reverts to the
  # 200k Claude Code assumes. Shell `case` takes `a|b)`, so one branch
  # covers every name for a model.
  claudeCtxCase = lib.concatMapStringsSep "\n" (n:
    let m = genaiModels.${n}; in
    "      ${lib.concatStringsSep "|" ([ n ] ++ (m.aliases or [ ]))}) CTX=${toString m.context} ;;")
    claudeModelIds;
  claude-local = pkgs.writeShellScriptBin "claude-local" ''
    #!${pkgs.bash}/bin/bash
    # The subscription token has no business on the LAN endpoint.
    unset CLAUDE_CODE_OAUTH_TOKEN
    export CLAUDE_CONFIG_DIR="$HOME/.claude-local"
    export ANTHROPIC_BASE_URL="${genaiBaseUrl}"
    export ANTHROPIC_AUTH_TOKEN=dummy
    export ANTHROPIC_MODEL=''${ANTHROPIC_MODEL:-${localModel}}

    # -m/--model picks the model for this session; -l/--list shows them;
    # --no-reserve gives the conversation the whole window.
    # Consumed here rather than passed through, so they never reach claude.
    #
    # LOOKED FOR ANYWHERE ON THE LINE, not only before the first other
    # flag. The loop used to stop at the first argument it did not know,
    # and `--model` is also claude's own flag, so one written after
    # anything else went straight through: claude ran the model asked for
    # under the window numbers worked out for the default. On 2026-11-15
    # `--dangerously-skip-permissions --model qwen38-125b-a6b-q5 --resume`
    # ran -q5 (262144) told it had -1m's 983040, compacting at 966656, and
    # one turn took it from 92k to 245k: past where it could answer, and
    # past where it could still be compacted. Only `--` ends the scan.
    RESERVE=${toString agentReserve}
    LIST=""
    PASS=()
    while [ $# -gt 0 ]; do
      case "$1" in
        -m|--model)
          if [ $# -lt 2 ]; then
            echo "claude-local: $1 needs a model id (claude-local -l lists them)" >&2
            exit 2
          fi
          ANTHROPIC_MODEL="$2"; shift 2 ;;
        --model=*) ANTHROPIC_MODEL="''${1#--model=}"; shift ;;
        --no-reserve) RESERVE=0; shift ;;
        -l|--list) LIST=1; shift ;;
        --) PASS+=("$@"); break ;;
        *) PASS+=("$1"); shift ;;
      esac
    done
    set -- "''${PASS[@]}"

    # AUTO MODE IS A SECOND INFERENCE PER COMMAND, on a 60-second clock.
    # Before every non-read-only Bash command Claude Code asks a classifier
    # whether to allow it: a ~30k-token system prompt, non-streaming, and
    # the whole call abandoned at 60s. That prompt is sent with
    # `cache_control: ephemeral` because the feature assumes a provider-side
    # prompt cache; llama.cpp only has whatever prefix a slot still holds, so
    # a cold re-prefill on llama.cpp's larger models runs past the deadline
    # and the tool is DENIED — fail-closed, worded as the model being
    # "temporarily unavailable", which reads as transient and is not.
    #
    # Decided per model because it is a per-model race, and off unless
    # `hostParams.aiCoding.claudeAutoModeModels` names it. Matched on
    # the name this session was STARTED with, so an alias has to be named the
    # way it is typed.
    AUTO_OK=""
    for m in ${lib.concatStringsSep " " claudeAutoModeModels}; do
      [ "$m" = "$ANTHROPIC_MODEL" ] && AUTO_OK=1
    done

    # Tell Claude Code the real window for the model it is about to use.
    # CLAUDE_CODE_AUTO_COMPACT_WINDOW is what auto-compaction measures
    # against, and the statusline percentage is re-derived from it too.
    # Unknown ids are left alone rather than guessed at.
    CTX=""
    case "$ANTHROPIC_MODEL" in
${claudeCtxCase}
    esac
    # What llama-server is actually started with, kept so -l can show both
    # numbers: in a wide session the difference between them IS the reserve.
    SERVED="$CTX"
    # Compact with room for the REPLY. The window holds prompt plus
    # generation, so compacting at the full context leaves nowhere to put
    # the answer — llama.cpp clamps rather than erroring, so the symptom
    # would be quietly truncated responses near the limit.
    export CLAUDE_CODE_MAX_OUTPUT_TOKENS=16384

    # HOLD BACK POOL FOR THE OTHER STREAM. The four slots share ONE KV pool
    # the size of the window, so "the model's window" is the budget for
    # EVERYTHING live at once, not for the conversation. Declaring all of it
    # entitles the main loop to eat the whole pool and leaves a background
    # subagent with nothing — which fails as "Context size has been
    # exceeded." on both streams, each re-prefilling first.
    #
    # Subtracting it from $CTX before both exports is the whole mechanism:
    # compaction fires earlier and the difference is pool nothing grows into.
    if [ -n "$CTX" ] && [ "$RESERVE" -gt 0 ]; then
      if [ "$CTX" -gt $(( RESERVE + 2 * CLAUDE_CODE_MAX_OUTPUT_TOKENS )) ]; then
        CTX=$(( CTX - RESERVE ))
      else
        echo "claude-local: agentReserve ($RESERVE) leaves too little of" >&2
        echo "  $ANTHROPIC_MODEL's $CTX-token window; not reserving." >&2
        RESERVE=0
      fi
    fi

    # WHERE COMPACTION FIRES, derived like the two numbers above and then
    # CLAMPED — see hostParams.aiCoding.claudeCompactAt. The derived value is
    # the declared window minus one output budget, which on a 262144 model is
    # ~180k: measured as the point where summarization spends its entire
    # budget on a thinking trace and returns empty content, ending the session
    # with nothing to compact into.
    # hostParams.aiCoding.claudeCompactAtModels replaces the ceiling for a
    # named model; 0 there means unclamped.
    COMPACT_AT=""
    COMPACT_PER_MODEL=""
    if [ -n "$CTX" ]; then
      COMPACT_AT=$(( CTX - CLAUDE_CODE_MAX_OUTPUT_TOKENS ))
      COMPACT_CAP=${toString claudeCompactAt}
      case "$ANTHROPIC_MODEL" in
${claudeCompactCase}
      esac
      if [ "$COMPACT_CAP" -gt 0 ] && [ "$COMPACT_AT" -gt "$COMPACT_CAP" ]; then
        COMPACT_AT="$COMPACT_CAP"
      fi
    fi

    # Deferred from the parse loop, so every number here is the one this
    # session will actually run with.
    if [ -n "$LIST" ]; then
      echo "models served by ${genaiBaseUrl}:"
      echo "${claudeModelHelp}"
      echo
      echo "current: $ANTHROPIC_MODEL   (claude-local -m <id>)"
      if [ -n "$SERVED" ] && [ "$SERVED" != "$CTX" ]; then
        echo "window:  $CTX for this conversation"
        echo "       + $(( SERVED - CTX )) held back for background agents"
        echo "       = $SERVED the model is served with, shared by everything"
        echo "         live at once (the server's slots are one pool, not one"
        echo "         window each)"
      else
        echo "window:  $CTX, all of it this conversation's"
      fi
      if [ -n "$AUTO_OK" ]; then
        echo "auto:    available on this model (measured; a check that lands"
        echo "         while a background agent is replying waits for it)"
      else
        echo "auto:    off on this model — the permission classifier is a"
        echo "         ~30k-token call on a 60s deadline, and this model has"
        echo "         not been measured to win it"
        echo "         (hostParams.aiCoding.claudeAutoModeModels)"
      fi
      if [ -n "$COMPACT_AT" ]; then
        echo "compact: at $COMPACT_AT tokens"
        if [ "$COMPACT_AT" -lt "$(( CTX - CLAUDE_CODE_MAX_OUTPUT_TOKENS ))" ]; then
          echo "         clamped by hostParams.aiCoding.claudeCompactAt; the"
          echo "         derived $(( CTX - CLAUDE_CODE_MAX_OUTPUT_TOKENS )) is late enough that"
          echo "         summarization can spend its whole output budget"
          echo "         thinking and return nothing, which ends the session"
        else
          echo "         derived from the window above, so a shorter model"
          echo "         compacts sooner rather than overflowing"
        fi
        if [ -n "$COMPACT_PER_MODEL" ]; then
          echo "         (this model's ceiling is set by"
          echo "         hostParams.aiCoding.claudeCompactAtModels)"
        fi
      fi
      echo
      echo "      --no-reserve gives the conversation the whole window;"
      echo "      use it only if this session will not delegate."
      exit 0
    fi

    [ -n "$COMPACT_AT" ] && export CLAUDE_CODE_AUTO_COMPACT_WINDOW="$COMPACT_AT"
    # AND THE WINDOW ITSELF, which is a newer requirement than the line
    # above. Claude Code gained an unknown-model check that says out loud
    # that it does not recognise the id and is assuming 200k — true of every
    # model this wrapper serves, since none of them are Anthropic ids. It
    # reads CLAUDE_CODE_MAX_CONTEXT_TOKENS as the real window; AUTO_COMPACT_
    # WINDOW is where compaction fires and does not answer the same
    # question, so setting only that left the warning standing and the
    # assumption with it. This one is the window itself and is never clamped;
    # AUTO_COMPACT_WINDOW is deliberately lower (claudeCompactAt), so read
    # them as window-and-trigger rather than as two copies of one number.
    [ -n "$CTX" ] && export CLAUDE_CODE_MAX_CONTEXT_TOKENS="$CTX"

    # Pinned together by default — see the comment above this wrapper. Two
    # GPU models resident at once is what this card cannot do, and
    # background traffic runs concurrently with the conversation.
    #
    # hostParams.aiCoding.claudeBackgroundModel moves ONLY the background
    # slot, and is only safe pointed at a model that costs no VRAM.
    # CLAUDE_CODE_SUBAGENT_MODEL stays on the main model regardless:
    # subagents do real work.
    BG="${claudeBackgroundModel}"
    [ -z "$BG" ] && BG="$ANTHROPIC_MODEL"
    export ANTHROPIC_DEFAULT_HAIKU_MODEL="$BG"
    export ANTHROPIC_SMALL_FAST_MODEL="$BG"
    export ANTHROPIC_DEFAULT_SONNET_MODEL="$ANTHROPIC_MODEL"
    export ANTHROPIC_DEFAULT_OPUS_MODEL="$ANTHROPIC_MODEL"
    # The fourth alias slot, added after the other three (present in 2.1.289,
    # where it is the target of automatic model-access fallback). No built-in
    # agent names it today; left unset, anything that does would send an
    # Anthropic id the bridge has never heard of.
    export ANTHROPIC_DEFAULT_FABLE_MODEL="$ANTHROPIC_MODEL"
    export CLAUDE_CODE_SUBAGENT_MODEL="$ANTHROPIC_MODEL"
    export CLAUDE_CODE_ATTRIBUTION_HEADER=0
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1

    # Both decisions above the session, as a settings SOURCE rather than as a
    # flag: --settings outranks ~/.claude-local/settings.json and is merged
    # with it, so the rest of that file (allow rules, statusline, theme) is
    # untouched and only these two keys are ours. A --permission-mode passed
    # after this still wins for the mode; disableAutoMode is not overridable
    # by a flag, which is the point of putting it here.
    PERMS=""
    [ -n "${claudePermissionMode}" ] && PERMS="\"defaultMode\":\"${claudePermissionMode}\""
    if [ -z "$AUTO_OK" ]; then
      [ -n "$PERMS" ] && PERMS="$PERMS,"
      PERMS="$PERMS\"disableAutoMode\":\"disable\""
    fi
    exec ${pkgs.claude-code}/bin/claude \
      --settings "{\"permissions\":{$PERMS}}" "$@"
  '';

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

  # Hermes AI agent from Nous Research. Uses stdenv.mkDerivation to
  # pip-install hermes into a venv (bypasses pythonImportsCheck issues
  # since hermes manages its own dependencies via uv).
  hermes = pkgs.callPackage ../../../pkgs/hermes { };

  # Hermes CLI wrapper that configures it to use the local genai-server
  # by default. This provides a hermes command that's pre-configured to
  # use `genaiApiUrl` (the controller's bridge) as the provider endpoint.
  hermes-local = pkgs.writeShellScriptBin "hermes-local" ''
    #!${pkgs.bash}/bin/bash
    export HERMES_HOME="$HOME/.hermes-local"
    mkdir -p "$HERMES_HOME"
    exec ${hermes}/bin/hermes "$@"
  '';

  # Declaratively manage hermes config for the local genai-server provider.
  # Similar to opencode's provider below, this sets up hermes to use
  # the local genai-server (`genaiApiUrl`) as its default provider.
  # The hermes CLI reads its config from ~/.hermes/config.yaml, so we manage
  # that file declaratively.
  hermesConfig = {
    model = {
      default = localModel;
      provider = "local";
    };
    providers = {
      local = {
        name = "litellm";
        base_url = genaiApiUrl;
        api_key = "dummy";
        discover_models = false;
        # EVERY WINDOW WRITTEN DOWN, rather than left to hermes to find. With
        # none declared it probes the endpoint at startup and then falls back
        # to a 256K default, and asked on 2026-11-17 it got three of four
        # right and the one that matters wrong: localModel
        # (qwen38-125b-a6b-q5-1m) resolved to 262144 against a served
        # 1048576, so compression — which fires at a fraction of the window —
        # ran a quarter of the way in. `providers.<p>.models.<id>.
        # context_length` is the override hermes' own startup reads
        # (agent_init.py -> get_custom_provider_context_length), and it beats
        # every probe.
        models = lib.mapAttrs (_: m: { context_length = m.context; }) genaiModels;
      };
    };
    # The stack's tools, from the same gateway claude-local and opencode
    # read. hermes speaks Streamable HTTP when a server entry carries a `url`
    # (stdio is `command`/`args`), and the gateway's `GET /mcp` -> 405 does
    # not trip hermes' content-type preflight — that probe rejects only a 2xx
    # carrying a definitely-non-MCP type, so `skip_preflight` is not needed
    # here.
    #
    # `timeout` is the PER-TOOL-CALL budget IN SECONDS and defaults to 300.
    # That is not enough: a generation tool can unload the chat model and
    # hold the card for longer, which is why the gateway's own ceiling is
    # 900s. Matched to it, so the two agree on when a call has failed rather
    # than hermes giving up on one still running.
    #
    # THIS IS THE HARNESS THAT GETS AN ALLOWLIST, and the note here used to
    # say it could not have one: "hermes has no per-tool filter in 0.19.0
    # (`mcp_servers.<name>.tools` is `{resources, prompts}`, not a name
    # list)". Those two booleans are real but they are siblings, not the
    # whole key. The same version reads `tools.include` (a whitelist) and
    # `tools.exclude`, include winning over exclude, and applies them per
    # tool before registration — `tools/mcp_tool.py`, `_should_register`.
    # Exact names only: it is a set membership test, so no globs.
    #
    # An allowlist is the shape the other two cannot express, and it is
    # better here for the reason written at genaiCodingTools: a tool added
    # to a tool server does not reach a coding session unless somebody adds
    # it. That also settles the video question this note was originally
    # about — turning on `mediaTools.chatWorkflows` no longer reaches this
    # harness, where before there was nothing here to stop it.
    mcp_servers = {
      genai = {
        url = genaiMcpUrl;
        timeout = 900;
        connect_timeout = 60;
        tools.include = genaiCodingTools.keep;
      };
    };
  };

  # ZCode, Z.ai's coding agent, against the genai-server control plane.
  # Upstream ships its CLI only inside the desktop app, so pkgs/zcode builds
  # it from the Apache-2.0 source. Everything below was checked against a
  # stub endpoint that records what ZCode sends (2026-11-17, 0.17.1) — no
  # GPU — rather than read off its documentation.
  zcode = pkgs.callPackage ../../../pkgs/zcode { };

  # TWO CONFIG FILES, AND ONLY ONE OF THEM CAN MOVE. The provider file (which
  # models, which endpoint, each model's window) and everything ZCode
  # stores — sessions, logs, credentials — follow the ZCODE_* variables the
  # wrapper sets, so they live in ~/.zcode-local. The RUNTIME file
  # (~/.zcode/cli/config.json: MCP servers, features) is resolved against
  # homedir() with no variable to redirect it (adapters/src/config/
  # file-config.adapter.ts), so the two keys zcode-local needs there are
  # merged into ZCode's default file. Nothing on these hosts runs a plain
  # `zcode` — this module does not ship one and nflx-nixcfg defines none —
  # so there is nothing for that file to be shared with today.
  zcodeLocalDir = ".zcode-local";
  zcodeProviderId = "local";

  # THE WINDOW IS THE WHOLE JOB, and ZCode's default is the worst one here:
  # its catch-all model rule says 1,000,000 tokens, so every model on this
  # fleet would compact near 966k and overflow long before. Each model gets
  # its window from the catalog instead — and the window DECLARED is chosen
  # so ZCode compacts exactly where claude-local does for the same model.
  #
  # ZCode compacts at contextWindow - min(maxOutputTokens, 21000) - 13000
  # (PREFLIGHT_AUTOCOMPACT_OUTPUT_RESERVE_TOKENS and AUTOCOMPACT_BUFFER_TOKENS,
  # apps/zcode-cli/packages/core/src/compact/policy.ts) and takes no
  # threshold of its own. So the point claude-local compacts at is worked
  # out first — the window less agentReserve (same guard), less its 16384
  # reply budget, clamped by claudeCompactAt or the model's entry — and the
  # window declared is that point plus ZCode's margin, never more than the
  # model is served with. Where the served window is too small for that
  # (the 96k and 64k models) ZCode compacts earlier than claude-local
  # rather than overflow. Both options are read despite their names because
  # what they measure is the MODEL — a shared pool, and a summary that comes
  # back empty past ~180k on this engine — and ZCode summarises on it too.
  zcodeContextWindow = id: m:
    let
      reserve = if m.context > agentReserve + 2 * 16384 then agentReserve else 0;
      derived = m.context - reserve - 16384;
      cap = config.hostParams.aiCoding.claudeCompactAtModels.${id} or claudeCompactAt;
      compactAt = if cap > 0 && derived > cap then cap else derived;
    in
    lib.min m.context (compactAt + lib.min m.output 21000 + 13000);

  # The one fixed level each model is offered at; see reasoningLevel below.
  zcodeReasoningLevel = m:
    if lib.elem "thinking" (m.capabilities or [ ]) then "enabled" else "disabled";

  zcodeProviderManaged = {
    providerId = zcodeProviderId;
    # THE LEVEL IS NOT OPTIONAL. A default with no options.reasoningLevel
    # fails ZCode's validation (`reasoning-level-missing`) and it falls back,
    # silently, to the first model in the list — deepseek4 here, whatever
    # localModel says. Measured against the stub before this line existed.
    defaultSelection = {
      providerId = zcodeProviderId;
      modelId = localModel;
      options.reasoningLevel = zcodeReasoningLevel (genaiModels.${localModel} or { });
    };
    providerRules = [{
      providerId = zcodeProviderId;
      providerName = "Local fleet";
      config = {
        group = "standard-personal";
        access = { type = "api-key"; apiKey = "dummy"; };
        api = { type = "openai-chat-completions"; baseUrl = genaiApiUrl; };
        personalModelIds = lib.attrNames genaiModels;
      };
    }];
    modelRules = lib.mapAttrsToList (id: m: {
      providerId = zcodeProviderId;
      modelId = id;
      config = {
        properties = {
          contextWindow = zcodeContextWindow id m;
          inputFormat.supportsImage = lib.elem "vision" (m.capabilities or [ ]);
        };
        optionSpecs = {
          # The built-in rule sends `max_completion_tokens: 128000`, past
          # the whole window of the smaller models. max_tokens is what
          # qwen-code and opencode send.
          maxOutputTokens = { max = m.output; map = "{'max_tokens': maxOutputTokens}"; };
          # NOTHING ABOUT THINKING IS SENT. The built-in rule for an OpenAI-
          # compatible endpoint sends four spellings of a thinking switch at
          # once (`thinking`, `enable_thinking`, `reasoning_effort` — "high"
          # by default — and `reasoning`), and each model's serve.preset
          # already decides that for every client on the box. One fixed
          # level, named for what the model does, and an empty map.
          reasoningLevel = { values = [ (zcodeReasoningLevel m) ]; map = "{}"; };
        };
      };
    }) genaiModels;
  };

  # ZCode WRITES this file (a /model switch is saved into it), so it is
  # merged, not linked: our provider and its model rules are replaced
  # wholesale, anything else ZCode or a person put there is kept, and a
  # manual rule for one of our models is dropped because ZCode refuses a
  # file that has both kinds for one model. The default model is
  # REASSERTED on every activation, as opencode-local's is: a /model choice
  # lasts until the next rebuild, and localModel is what this fleet codes
  # on until then.
  mergeZcodeProviders = pkgs.writeShellScript "zcode-local-providers-merge" ''
    set -eu
    f="$HOME/${zcodeLocalDir}/.zcode/v2/provider_config.json"
    mkdir -p "$(dirname "$f")"
    [ -s "$f" ] || echo '{"schemaVersion":1,"config":{}}' > "$f"
    tmp=$(mktemp)
    ${pkgs.jq}/bin/jq --argjson m ${lib.escapeShellArg (builtins.toJSON zcodeProviderManaged)} '
      def theirs: .providerId != $m.providerId;
      .schemaVersion //= 1
      | .config.providerConfigRules.providerRules =
          [(.config.providerConfigRules.providerRules // [])[] | select(theirs)] + $m.providerRules
      | .config.modelConfigRules.providerModelRules =
          [(.config.modelConfigRules.providerModelRules // [])[] | select(theirs)] + $m.modelRules
      | .config.modelConfigRules.manualProviderModelRules =
          [(.config.modelConfigRules.manualProviderModelRules // [])[] | select(theirs)]
      | .config.defaultModelSelection = $m.defaultSelection
    ' "$f" > "$tmp"
    mv "$tmp" "$f"
  '';

  zcodeCliManaged = {
    mcp.servers = lib.mapAttrs (_: path: {
      type = "http";
      url = "${genaiMcpUrl}${path}";
      # The gateway's own ceiling; see hermesConfig.
      timeoutMs = 900000;
    }) genaiCodingMcpFamilies;
    # AUTOMATIC MEMORY OFF, for the reason opencode's title agent and
    # qwen-code's follow-up suggestions are: after each turn the TUI starts
    # a background memory-extraction agent (up to five model turns) on the
    # session's own model, a second live stream on a server whose slots
    # share one pool — and on Strata, a queue the next turn waits behind.
    features.memory = false;
  };

  # `*` so a server added with ZCode's own tools survives.
  mergeZcodeCli = pkgs.writeShellScript "zcode-local-cli-merge" ''
    set -eu
    f="$HOME/.zcode/cli/config.json"
    mkdir -p "$(dirname "$f")"
    [ -s "$f" ] || echo '{}' > "$f"
    tmp=$(mktemp)
    ${pkgs.jq}/bin/jq --argjson managed ${lib.escapeShellArg (builtins.toJSON zcodeCliManaged)} \
      '. * $managed' "$f" > "$tmp"
    mv "$tmp" "$f"
  '';

  # ZCode's counterpart of claudeBuiltinsOffForLocal, and its Workflow:
  # the session family starts and drives OTHER WHOLE SESSIONS alongside
  # this one, and ListModels exists to point them at a model ("so another
  # tool can be pointed at one") — on this box a different model is a swap
  # that evicts the conversation. TaskOutput describes itself as
  # DEPRECATED, as Claude Code's does. Agent, SendMessage, TaskStop, Skill
  # and the todo tools stay, for the reasons written at the Claude list.
  #
  # PASSED AS A FLAG, because only the flag REMOVES a tool. The config
  # file's `permission.disallowedTools` refuses the call but leaves the
  # schema in every request; `--disallowed-tools` filters the tool list the
  # model is sent. It is lifted out of argv before subcommand parsing, so it
  # is safe in front of `zcode-local plugins list` too. Exact names only.
  # Measured: 68 tools (~25k tokens) -> 19 (~7k) per request.
  zcodeBuiltinsOffForLocal = [
    "ListSessions" "ReadSession" "CreateSession" "ForkSession" "SendToSession"
    "WaitSessions" "InterruptSession" "RenameSession" "ListModels"
    "TaskOutput"
  ];
  zcodeDisallowed = zcodeBuiltinsOffForLocal
    ++ genaiCodingDropNames (s: t: "mcp__${s}__${t}");

  zcode-local = pkgs.writeShellScriptBin "zcode-local" ''
    #!${pkgs.bash}/bin/bash
    base="$HOME/${zcodeLocalDir}"
    export ZCODE_DATA_BASE_DIR="$base"
    export ZCODE_STORAGE_DIR="$base/.zcode"
    export ZCODE_SESSION_DB_PATH="$base/.zcode/cli/db/db.sqlite"
    export ZCODE_LOG_DIR="$base/.zcode/cli/log"
    export ZCODE_PERSONAL_PROVIDER_CONFIG_FILE="$base/.zcode/v2/provider_config.json"
    # The packaged Built-in file, named explicitly. With both provider files
    # explicit ZCode skips the refresh that would otherwise download a
    # newer Built-in config from z.ai on every launch.
    export ZCODE_BUILTIN_PROVIDER_CONFIG_FILE="${zcode}/lib/zcode/apps/zcode-cli/packages/cli/dist/provider/zcode-builtin.json"
    # Already off unless an OTLP endpoint is set; this says so either way.
    export ZCODE_MODEL_TELEMETRY_ENABLED=0
    unset OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_TRACES_ENDPOINT
    exec ${zcode}/bin/zcode \
      ${lib.escapeShellArg "--disallowed-tools=${lib.concatStringsSep "," zcodeDisallowed}"} "$@"
  '';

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

  # No bug reports to Anthropic, from claude and claude-local alike
  # (2026-12-06), and no feedback survey. Checked against the 2.1.326 binary:
  #   feedbackDrafts = "off": the SendFeedback tool, through which the model
  #     drafts a bug report on its own and queues it for you to send. Read
  #     from user settings; per the schema, "off disables the tool entirely
  #     so drafts are never queued" (the default, "notify", shows a notice
  #     for each draft).
  #   DISABLE_FEEDBACK_COMMAND: /feedback, also called /bug. The older
  #     DISABLE_BUG_COMMAND is still read and does the same thing.
  #   DISABLE_ERROR_REPORTING: automatic crash and error reports. Plain
  #     `claude` didn't set it until now.
  #   CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY: the occasional "How is Claude
  #     doing?" session rating. Not a bug report, but it asks you to send
  #     feedback all the same. Every survey trigger in the binary checks it.
  # recursiveUpdate, not `//`: claudeAgentSettings has an `env` too.
  claudeNoBugReports = {
    feedbackDrafts = "off";
    env = {
      DISABLE_FEEDBACK_COMMAND = "1";
      DISABLE_ERROR_REPORTING = "1";
      CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY = "1";
    };
  };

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

  # genaiCodingTools.drop for every family server, spelled by `name` (server
  # -> tool -> the harness's own tool name).
  genaiCodingDropNames = name:
    lib.concatMap (s: map (t: name s t) genaiCodingTools.drop)
      (lib.attrNames genaiCodingMcpFamilies);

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
  # CLAUDE CODE'S OWN TOOLS, CULLED THE SAME WAY AND FOR THE SAME REASON.
  # The gateway is not where the context goes: of the ~29k tokens of schema
  # on every turn, 16.7k is built-in and 12.3k is the stack's. `Workflow` by
  # itself is 5.5k — a fifth of the whole block, and more than the entire
  # media tool server.
  #
  # This half is claude-local only. opencode and hermes have their own
  # built-in sets and neither is expressed this way; the SHARED list is
  # genaiCodingTools, which is the gateway half.
  #
  # WHAT IS CULLED AND WHY — every one of these is a real capability, so the
  # test applied was "can it work on this box, driven by a 27B", not "is it
  # good":
  #   * Workflow (5.5k) — fans out dozens of subagents. There is one
  #     llama-swap slot behind this endpoint, so they do not run in
  #     parallel, they queue; and the GPU arbiter is what the queue collides
  #     with. The most expensive tool here is also the one this box is
  #     least able to run.
  #   * Cron x3, ScheduleWakeup (2.3k) — scheduling and /loop pacing. A
  #     local harness is started by a human at a terminal.
  #   * EnterWorktree/ExitWorktree (1.7k) — this fleet works in place.
  #   * ReportFindings (0.6k) — a rendering contract for /code-review only.
  #   * NotebookEdit (0.4k) — no Jupyter here.
  #   * TaskOutput (0.4k) — its own description begins "DEPRECATED", and the
  #     path it used to return now comes back from the tool that started the
  #     task. The rest of the Task family is NOT culled; see below.
  #
  # FOUR ARE DELIBERATELY KEPT, and two of them are kept BECAUSE `Agent` is.
  # Subagents stay by choice — a second pass costs time this box has and
  # buys an answer it might not otherwise get — and a kept capability should
  # not be left half-wired:
  #   * TaskCreate/Update/List/Get (2.2k) — the todo tracker, and the one
  #     line here that was culled and then put back deliberately. It is the
  #     harness remembering the plan instead of the model, which is worth
  #     more at 27B than at frontier scale: what it buys is a multi-step job
  #     that survives a compaction. 2.2k against a 96k window is the price
  #     of the model not losing the thread, and that is a good trade until
  #     something measures otherwise.
  #   * SendMessage (0.4k) is the only way to continue a spawned agent with
  #     its context intact. Culling it leaves `Agent` able to start work and
  #     unable to follow it up.
  #   * TaskStop (0.2k) is the off-switch. Agents run in the background by
  #     default, this is a shared GPU, and a runaway one holding the card is
  #     exactly the failure the arbiter exists to make rare — the model
  #     should be able to end its own.
  #   * Skill (0.5k) — slash commands are how the review and init flows are
  #     invoked at all.
  claudeBuiltinsOffForLocal = [
    "Workflow"
    "CronCreate" "CronDelete" "CronList" "ScheduleWakeup"
    "EnterWorktree" "ExitWorktree"
    "ReportFindings" "NotebookEdit"
    "TaskOutput"
  ];

  claudeLocalManagedSettings = builtins.toJSON (lib.recursiveUpdate claudeNoBugReports (claudeTerminalSettings // {
    inherit (builtins.fromJSON claudeStatusBarSettings) statusLine;
    # Telemetry, crash reports and update checks off. THE KEYS ARE ENV
    # VARS, not settings fields — `telemetry`, `error_reporting` and
    # `allow_update_checks` are not in Claude Code's schema at all. Checked
    # against the deployed 2.1.223: "error_reporting" and
    # "allow_update_checks" appear ZERO times in the binary and
    # "telemetry" appears only as the name of a local log directory, so
    # writing those three here would produce a settings file that looks
    # configured and changes nothing. The four below are read.
    #
    # CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC, which the wrapper already
    # exports, is the umbrella over these. They are set explicitly anyway:
    # an umbrella is one release away from covering less than it did, and
    # nothing would announce that.
    env = {
      DISABLE_TELEMETRY = "1";
      DISABLE_ERROR_REPORTING = "1";
      DISABLE_AUTOUPDATER = "1";
      DO_NOT_TRACK = "1";
    };
    # Measured end to end against the stub: 58 tools/~29.0k tokens ->
    # 17 tools/~6.1k, i.e. ~23k of window handed back on every turn.
    permissions.deny =
      [ "WebSearch" ]
      ++ claudeBuiltinsOffForLocal
      ++ genaiCodingDropNames (s: t: "mcp__${s}__${t}");
  }));

  # `*` rather than `+`: `+` replaces a whole top-level object, which would
  # drop any allow rules Claude Code has written next to our deny list.
  mergeClaudeLocalSettings = pkgs.writeShellScript "claude-local-settings-merge" ''
    set -eu
    settings="$HOME/.claude-local/settings.json"
    mkdir -p "$HOME/.claude-local"
    [ -s "$settings" ] || echo '{}' > "$settings"
    tmp=$(mktemp)
    ${pkgs.jq}/bin/jq --argjson managed ${lib.escapeShellArg claudeLocalManagedSettings} \
      '. * $managed' "$settings" > "$tmp"
    mv "$tmp" "$settings"
  '';

  # The genai stack's tools, over MCP: the web and knowledge families only
  # (genaiCodingMcpFamilies), one server each. The gateway turns each tool
  # server's OpenAPI into MCP tools, so a tool added to either family
  # appears here on the gateway's next refresh with nothing to update on
  # this side — and one added to media, memory or code does not appear.
  #
  # WHY THIS IS MERGED IN RATHER THAN PASSED ON THE COMMAND LINE. Claude
  # Code reads MCP servers only from its config dir's `.claude.json`;
  # `settings.json` has no `mcpServers` key (checked on 2.1.223 — a server
  # declared there is silently ignored). The `--mcp-config` flag does work,
  # but it is VARIADIC: `claude --mcp-config f "$@"` eats the wrapper's
  # arguments, and appending it instead breaks every subcommand
  # (`claude-local mcp list`). So it goes in the file, the same way the
  # settings above do, and `*` keeps any server added with `claude mcp add`.
  claudeLocalMcp = builtins.toJSON {
    mcpServers = lib.mapAttrs (_: path: {
      type = "http";
      url = "${genaiMcpUrl}${path}";
    }) genaiCodingMcpFamilies;
  };

  # `del(.mcpServers.genai)` FIRST, because `*` only ever adds: the
  # whole-gateway server this used to declare under that name would
  # otherwise survive every activation beside the two family servers, and
  # bring back exactly the tools they exist to leave out.
  mergeClaudeLocalMcp = pkgs.writeShellScript "claude-local-mcp-merge" ''
    set -eu
    cfg="$HOME/.claude-local/.claude.json"
    mkdir -p "$HOME/.claude-local"
    [ -s "$cfg" ] || echo '{}' > "$cfg"
    tmp=$(mktemp)
    ${pkgs.jq}/bin/jq --argjson managed ${lib.escapeShellArg claudeLocalMcp} \
      'del(.mcpServers.genai) * $managed' "$cfg" > "$tmp"
    mv "$tmp" "$cfg"
  '';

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
  # `context_window_fallbacks` (which does carry qwen38-27b-128k -> qwen36-35b-a3b) never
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

  writeClaudeLocalMemory = pkgs.writeShellScript "claude-local-memory" ''
    set -eu
    dir="$HOME/.claude-local"
    mkdir -p "$dir"
    install -m 644 ${pkgs.writeText claudeLocalMemoryFile claudeLocalMemory} \
      "$dir/${claudeLocalMemoryFile}"
    # The import line, added once. CLAUDE.md itself stays the user's file.
    if [ ! -e "$dir/CLAUDE.md" ] \
       || ! grep -qF "@${claudeLocalMemoryFile}" "$dir/CLAUDE.md"; then
      printf '@%s\n' "${claudeLocalMemoryFile}" >> "$dir/CLAUDE.md"
    fi
  '';

  # opencode provider for the genai-server control plane, at
  # `genaiApiUrl`.
  #
  # THE PROVIDER IS `local`, not the name of the machine the weights happen
  # to sit on. It was held at `logistikon` for one turn on the grounds that
  # the id is half of a model name people type and opencode SAVES, so
  # renaming it invalidates a selection rather than a comment. That reason
  # died with the move to a config dir of its own: `opencode-local` reads
  # ~/.opencode-local, which is new, so there is no saved selection to
  # invalidate and nothing has ever typed `logistikon/` into it.
  #
  # It is also the accurate name now. The bridge addresses each node by its
  # own suffix (`qwen3-coder-80b-a3b@logistikon-eth`) and the bare names fall through
  # the fleet, so a provider standing for "the bare names" is standing for
  # the fleet rather than for one box.
  #
  # That is the LiteLLM bridge (`controllerLitellmPort`), whose
  # context_window_fallbacks silently continue an overflowing session on a
  # larger-window model — and which now forwards to each NODE's portal by
  # name, so `<model>@<node>` addresses one machine and the bare name falls
  # through the fleet. apiKey is required by the AI SDK client but ignored
  # server-side.
  #
  # limit.context MUST match each model's real `-c` in genai-server's
  # module.nix — opencode otherwise assumes a huge window, blows past the
  # server's cap mid-session, and the session dies instead of compacting.
  # limit.output bounds a single response, not the window.
  #
  # Per-model `options` are spread raw into the request body (source-
  # verified in opencode 1.17/1.18 + @ai-sdk/openai-compatible), and they
  # matter: opencode sends NO temperature for custom models, but it DOES
  # force top_p=1.0 for any model id containing "qwen36-35b-a3b" — the explicit
  # options pin vendor sampling and neutralize that. The NUMBERS come from
  # each catalog entry (`temperature`/`topP`), never from here — a pair
  # written into this comment goes stale the moment the server retunes an
  # entry, and this one had said "temp 0.6, precise coding mode" for a while
  # after the catalog moved to 1.0/0.95. Read the entry, not this sentence.
  # Deliberately NOT set: small_model (titles already run on the
  # session's model; pinning one would *create* llama-swap churn),
  # interleaved (the SDK already round-trips reasoning_content, which
  # llama.cpp's preserve_thinking consumes), top_k/min_p (server-side
  # flags; LiteLLM may drop top_k).
  #
  # THE DEFAULT MODEL IS NOT DECIDED HERE any more. opencode held `qwen3-coder-80b-a3b`
  # as the control arm of an A/B against `qwen38-27b-96k` on claude-local — but an
  # A/B whose result nobody reads is not an experiment, it is two harnesses
  # disagreeing about what this fleet codes on, and it survived a month past
  # the point where anyone was comparing. All three now read
  # hostParams.aiCoding.localModel, which carries the argument for whichever
  # model is current.
  #
  # Claude Code can drive thinking models — the bridge preserves
  # reasoning_content as of 2026-08-03, which is what made a thinking model
  # eligible for any of these at all.
  opencodeConfig = {
    "$schema" = "https://opencode.ai/config.json";
    # Binary is nix-managed; opencode must not self-update.
    autoupdate = false;
    # Drop old tool outputs before compacting — defers compaction, which
    # costs a full re-prefill on the local server.
    compaction.prune = true;
    # The title agent fires a concurrent request at session start, and a
    # concurrent request is the expensive kind here. llama-server takes
    # n_slots = 4 (`-np` is unset) and those slots SHARE one KV pool the
    # size of the window, so a second live stream does not get a window of
    # its own — it takes cells out of this one. Cheap case: it evicts the
    # session's prefix and titles become timestamps. Expensive case: the
    # two no longer fit and llama.cpp answers 500 "Context size has been
    # exceeded." after re-prefilling the whole prompt. Measured on
    # claude-local 2026-08-18; see claudeLocalMemory above.
    agent.title.disable = true;
    provider.local = {
      npm = "@ai-sdk/openai-compatible";
      name = "Local fleet";
      options = {
        baseURL = genaiApiUrl;
        apiKey = "dummy";
      };
      models = lib.mapAttrs (_: m: {
        name = modelLabel m;
        limit = { inherit (m) context output; };
        # Sampling mirrors each model's serve.preset on the box, so picking a
        # model here cannot silently sample it differently from every other
        # client talking to the same server.
        options = { temperature = m.temperature; top_p = m.topP; };
      }) genaiModels;
    };
    # The same tools claude-local and zcode-local get: the gateway's web and
    # knowledge families, one server each (genaiCodingMcpFamilies). opencode
    # registers an MCP server's tools as `<server>_<tool>`, so these arrive
    # as `genai-web_web_search`, `genai-knowledge_search_documents` and so on.
    #
    # TIMEOUT IS NOT OPTIONAL HERE. opencode's default for an MCP request is
    # 5 SECONDS, and a search or a page fetch through the controller can
    # take longer than that; the gateway's own ceiling is 900s. At the
    # default the failure looks like a broken tool rather than a clock.
    mcp = lib.mapAttrs (_: path: {
      type = "remote";
      url = "${genaiMcpUrl}${path}";
      enabled = true;
      timeout = 900000;
    }) genaiCodingMcpFamilies;
    # The SAME LIST claude-local and zcode-local deny, from the same
    # binding, so the harnesses cannot end up carrying different tool
    # budgets against the same gateway — today that is the knowledge
    # writes. Exact names rather than globs: glob POSITIONS were verified
    # on Claude Code and nothing here has verified opencode's.
    #
    # No WebSearch equivalent to deny — opencode has no Anthropic web search
    # to break. Its own `webfetch` is the counterpart of the one Claude Code
    # keeps.
    tools = lib.listToAttrs
      (genaiCodingDropNames (s: t: lib.nameValuePair "${s}_${t}" false));
    # UNCONDITIONAL now, where it used to be logistikon-only. That gate was
    # right while this config was the SHARED one: a default model pointed at
    # a server the machine may be nowhere near would have hijacked
    # `opencode` on a laptop that had its own providers set up. In a config
    # dir of its own there are no other providers to hijack — leaving it
    # unset would just mean `opencode-local` starts with no model anywhere
    # but logistikon, which is a broken command rather than a polite one.
    #
    # The model itself comes from the same option claude-local and
    # hermes-local read, so the three cannot disagree about what this fleet
    # codes on.
    model = "local/${localModel}";
  };

  # Qwen Code (Alibaba's gemini-cli fork) against the local genai-server,
  # declared through its modelProviders catalog (the /model picker). Every
  # entry pins the LiteLLM bridge as baseUrl and reads the (server-ignored)
  # key from LOGISTIKON_API_KEY, which settings-level `env` exports at
  # startup — no secret, no wrapper script needed. The Qwen OAuth free tier
  # was discontinued 2026-04, so there's no login to protect and the plain
  # `qwen36-35b-a3b` command can default to the local fleet outright.
  #
  # contextWindowSize / max_tokens mirror opencodeConfig above and MUST
  # likewise match each model's real `-c` in genai-server's module.nix;
  # samplingParams pin the same vendor sampling (a provider entry's
  # generationConfig is atomic — unset fields don't inherit, so sampling
  # and limits both live here). The OpenAI pipeline round-trips
  # reasoning_content, so the thinking models are safe from qwen-code
  # (unlike the Anthropic bridge). timeout is generous: a llama-swap model
  # load plus a 256k prefill can take minutes.
  #
  # Followup suggestions are disabled — they fire extra concurrent requests
  # that compete for the server's shared KV pool (same reason opencode's title
  # agent is off). fastModel stays unset so side calls run on the session's
  # model instead of forcing llama-swap churn (tool-use summaries then
  # no-op). gitCoAuthor off: no AI-attribution trailers, ever.
  qwenSettings = {
    general.enableAutoUpdate = false; # binary is nix-managed
    general.gitCoAuthor = { commit = false; pr = false; };
    privacy.usageStatisticsEnabled = false;
    ui.enableFollowupSuggestions = false;
    security.auth.selectedType = "openai";
    env.LOGISTIKON_API_KEY = "dummy";
    modelProviders.openai = map (m: {
      inherit (m) id name;
      envKey = "LOGISTIKON_API_KEY";
      baseUrl = genaiApiUrl;
      generationConfig = {
        timeout = 600000;
        contextWindowSize = m.context;
        samplingParams = { temperature = m.temperature; top_p = m.top_p; max_tokens = m.output; };
      };
    }) (lib.mapAttrsToList (_: m: {
      inherit (m) id context output temperature;
      name = modelLabel m;
      top_p = m.topP;
    }) genaiModels);
  };

  # ~/.qwen36-35b-a3b/settings.json must stay mutable (/model and /auth persist the
  # active selection back into it), so like the Claude settings above the
  # managed keys are jq-merged in at activation instead of symlinked from
  # the store. `*` deep-merges objects but replaces arrays, keeping our
  # modelProviders list authoritative while preserving anything else
  # qwen-code has written. model.name is only defaulted when absent so a
  # /model switch survives rebuilds.
  mergeQwenSettings = pkgs.writeShellScript "qwen-settings-merge" ''
    set -eu
    settings="$HOME/.qwen36-35b-a3b/settings.json"
    mkdir -p "$HOME/.qwen36-35b-a3b"
    [ -s "$settings" ] || echo '{}' > "$settings"
    tmp=$(mktemp)
    ${pkgs.jq}/bin/jq --argjson managed ${lib.escapeShellArg (builtins.toJSON qwenSettings)} \
      '. * $managed | .model.name //= "qwen3-coder-80b-a3b"' "$settings" > "$tmp"
    mv "$tmp" "$settings"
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

in
{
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
      claude-openrouter
      opencode-openrouter
      opencode-local
      claude-local
      claude-statusbar
      hermes-local
      zcode-local
      pkgs.qwen-code
    ]
    # ONLY THE UNSUFFIXED NAMES ARE EVER GATED, and that is the rule rather
    # than a fact about these two. `opencode` and `hermes` collide with
    # nflx-nixcfg's own commands of those names on a work host, so they ship
    # elsewhere only. Everything above is `<tool>-local` or
    # `<tool>-openrouter`, which nflx-nixcfg does not use and never has —
    # checked, not assumed: it defines claude, hermes, codex, genai, pi,
    # agent-beach, newt and the `*-vanilla` variants, and mentions no
    # `-local` anywhere.
    #
    # So the local harnesses are on EVERY host, including the work one, and
    # a future gate here must not reach them. Each also execs its underlying
    # binary by store path rather than off PATH, so `hermes-local` runs OUR
    # hermes on a machine where `hermes` is the corp gateway. That is the
    # property that makes shipping them everywhere safe, and it is worth
    # keeping when any of these wrappers is touched.
    ++ lib.optionals (!userParams.nflxHost) [ pkgs.opencode hermes ]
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

    home.activation.claudeLocalSettings = lib.hm.dag.entryAfter [ "aiHarnessDirs" ] ''
      run ${mergeClaudeLocalSettings}
    '';

    home.activation.claudeLocalMcp = lib.hm.dag.entryAfter [ "aiHarnessDirs" ] ''
      run ${mergeClaudeLocalMcp}
    '';

    home.activation.claudeLocalMemory = lib.hm.dag.entryAfter [ "aiHarnessDirs" ] ''
      run ${writeClaudeLocalMemory}
    '';

    home.activation.qwenSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${mergeQwenSettings}
    '';

    home.activation.zcodeLocalProviders = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${mergeZcodeProviders}
    '';

    home.activation.zcodeLocalCli = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${mergeZcodeCli}
    '';

    # The local fleet's provider, in `opencode-local`'s OWN config dir.
    #
    # It used to be written to xdg.configFile."opencode/opencode.json" — the
    # DEFAULT one — on non-Netflix hosts, which is what made `opencode` mean
    # the local fleet here and the corp proxy at work. Nothing writes the
    # default's config now, on any host: `opencode` is whatever that machine
    # says it is, and this fleet has a command of its own everywhere.
    #
    # Removing the old entry is enough to clean up after it. It was a
    # home-manager symlink, so the next activation takes exactly what it put
    # there and leaves the rest of ~/.config/opencode alone — including any
    # sessions and auth that were never ours.
    home.file.".opencode-local/config/opencode/opencode.json" = {
      text = builtins.toJSON opencodeConfig;
    };

    # Default config for the plain `hermes` command (reads ~/.hermes/config.yaml).
    # Non-Netflix hosts only: on Netflix, nflx-nixcfg owns `hermes` and writes
    # ~/.hermes/config.yaml itself, so we must not also manage it here.
    home.file.".hermes/config.yaml" = lib.mkIf (!userParams.nflxHost) {
      text = lib.generators.toYAML { } hermesConfig;
    };

    # Separate config for hermes-local wrapper (isolated config dir).
    home.file.".hermes-local/config.yaml" = {
      text = lib.generators.toYAML { } hermesConfig;
    };

  };
}
