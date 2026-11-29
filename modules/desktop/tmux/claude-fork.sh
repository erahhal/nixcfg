# tmux-claude-fork: fork the Claude Code session running in a tmux pane into
# a new split, as if `claude --resume <id> --fork-session` had been typed in a
# split with the same flags and environment the original was started with.
#
#   tmux-claude-fork split <pane-id> [split-window flags...]   (key binding)
#   tmux-claude-fork exec  <claude-pid> <session-id>           (the new pane)
#
# Finding the session: every running Claude Code writes
# $CLAUDE_CONFIG_DIR/sessions/<pid>.json (default ~/.claude) holding its
# current sessionId and cwd, so walk the pane's process tree for the first
# process with such a file. CLAUDE_CONFIG_DIR is read from that process's
# own environment, so claude-local / claude-openrouter sessions resolve too.

# Claude Code options, by how many arguments follow them. Needed to tell an
# option's value apart from a positional prompt, which must NOT be replayed
# into the fork. (From `claude --help`, 2.1.x.)
value_opts=" --agent --agents --append-system-prompt --append-system-prompt-file
  --autocompact --debug-file --effort --environment --fallback-model
  --input-format --json-schema --max-budget-usd --model --output-format
  --permission-mode --permission-prompts --permission-prompt-tool --plugin-dir
  --plugin-url --remote-control-session-name-prefix --setting-sources
  --settings --system-prompt --system-prompt-file --system-prompt-snapshot "
optional_opts=" -d --debug --prompt-suggestions --remote-control "
variadic_opts=" --add-dir --allowedTools --allowed-tools --betas
  --disallowedTools --disallowed-tools --file --mcp-config --tools "
# Session selection and one-shot modes: replaced by --resume/--fork-session.
drop_flags=" -c --continue --fork-session -p --print --bg --background --tmux "
drop_optional=" -r --resume --from-pr --teleport --cloud -w --worktree "
drop_value=" --session-id -n --name "

has() { [[ ${1//[$'\n']/ } == *" $2 "* ]]; }

# fork_args <array-name> <original args...>: the original's arguments minus
# session selection and positional prompt text.
fork_args() {
  local -n fork_out_=$1
  shift
  local fork_arg_
  while (($#)); do
    fork_arg_=$1
    shift
    if [[ $fork_arg_ == -- ]]; then
      break # everything after is positional
    elif [[ $fork_arg_ == --*=* ]]; then
      if ! has "$drop_optional$drop_value$drop_flags" "${fork_arg_%%=*}"; then fork_out_+=("$fork_arg_"); fi
    elif has "$drop_flags" "$fork_arg_"; then
      :
    elif has "$drop_optional" "$fork_arg_"; then
      if [[ $# -gt 0 && $1 != -* ]]; then shift; fi
    elif has "$drop_value" "$fork_arg_"; then
      if (($#)); then shift; fi
    elif has "$value_opts" "$fork_arg_"; then
      fork_out_+=("$fork_arg_")
      if (($#)); then fork_out_+=("$1"); shift; fi
    elif has "$optional_opts" "$fork_arg_"; then
      fork_out_+=("$fork_arg_")
      if [[ $# -gt 0 && $1 != -* ]]; then fork_out_+=("$1"); shift; fi
    elif has "$variadic_opts" "$fork_arg_"; then
      fork_out_+=("$fork_arg_")
      while [[ $# -gt 0 && $1 != -* ]]; do fork_out_+=("$1"); shift; done
    elif [[ $fork_arg_ == -* ]]; then
      fork_out_+=("$fork_arg_") # boolean flag
    fi            # else: positional prompt text, dropped
  done
  return 0
}

config_dir_of() {
  local d
  d=$(tr '\0' '\n' <"/proc/$1/environ" 2>/dev/null | sed -n 's/^CLAUDE_CONFIG_DIR=//p' | head -n1) || true
  printf '%s\n' "${d:-$HOME/.claude}"
}

# find_claude <root-pid>: print "<pid>\t<session-json>" for the shallowest
# Claude Code process under root.
find_claude() {
  local -a queue=("$1") kids
  local pid f started recorded
  while ((${#queue[@]})); do
    pid=${queue[0]}
    queue=("${queue[@]:1}")
    f="$(config_dir_of "$pid")/sessions/$pid.json"
    if [[ -r $f ]]; then
      # A file left behind by a dead process whose PID was recycled has a
      # different procStart (field 22 of /proc/<pid>/stat).
      started=$(sed 's/.*) //' "/proc/$pid/stat" 2>/dev/null | awk '{print $20}') || true
      recorded=$(jq -r '.procStart // ""' "$f" 2>/dev/null) || true
      if [[ -z $recorded || $recorded == "$started" ]]; then
        printf '%s\t%s\n' "$pid" "$f"
        return 0
      fi
    fi
    mapfile -t kids < <(pgrep -P "$pid" || true)
    queue+=("${kids[@]}")
  done
  return 1
}

cmd_split() {
  local pane=$1
  shift
  local root pid json sid cwd cfg
  local -a transcripts=()
  root=$(tmux display-message -p -t "$pane" '#{pane_pid}')
  if ! IFS=$'\t' read -r pid json < <(find_claude "$root"); then
    tmux display-message -t "$pane" "No Claude Code session in this pane"
    return 0
  fi
  sid=$(jq -r '.sessionId // ""' "$json")
  cwd=$(jq -r '.cwd // ""' "$json")
  cfg=${json%/sessions/*}
  # (No compgen: the non-interactive bash Nix scripts run under lacks it.)
  if [[ -n $sid ]]; then
    shopt -s nullglob
    transcripts=("$cfg"/projects/*/"$sid".jsonl)
    shopt -u nullglob
  fi
  if ((${#transcripts[@]} == 0)); then
    tmux display-message -t "$pane" "Nothing to fork yet: this Claude session has no messages"
    return 0
  fi
  [[ -d $cwd ]] || cwd=$(tmux display-message -p -t "$pane" '#{pane_current_path}')
  # A plain sh runs the fork as a child, then leaves the pane at a normal
  # login shell, like any other split. That shell gets the pane's own
  # environment, untouched by this script's PATH or the fork's copied env.
  # tmux also gives a new pane the PATH of the client that asked for it,
  # which is this script, so drop the tool prefix Nix put in front
  # (fork_path_prefix is set by the Nix wrapper; empty when run by hand).
  local tmux_bin
  tmux_bin=$(command -v tmux)
  # shellcheck disable=SC2016 # expanded by that sh, not here
  PATH=${PATH#"${fork_path_prefix:-}:"} "$tmux_bin" split-window "$@" -t "$pane" -c "$cwd" -- \
    /bin/sh -c '"$0" exec "$1" "$2"; exec "${SHELL:-/bin/sh}" -l' "$0" "$pid" "$sid"
}

cmd_exec() {
  local pid=$1 sid=$2
  local -a argv=() envv=() args=() pane_vars=()
  local kv name exe=""
  mapfile -d '' -t argv 2>/dev/null <"/proc/$pid/cmdline" || true
  mapfile -d '' -t envv 2>/dev/null <"/proc/$pid/environ" || true
  if ((${#argv[@]})); then
    fork_args args "${argv[@]:1}"
  else
    echo "tmux-claude-fork: process $pid is gone; forking with plain claude" >&2
  fi
  if ((${#envv[@]})); then
    # Same environment the original started with (wrappers such as
    # claude-local set CLAUDE_CONFIG_DIR, ANTHROPIC_*, and unset the OAuth
    # token), except the variables that describe this pane and the client
    # attached to it, which tmux keeps current.
    mapfile -t pane_vars < <(printf '%s\n' TMUX TMUX_PANE TERM; tmux show-options -gv update-environment)
    local -A keep=()
    for name in "${pane_vars[@]}"; do
      if [[ -v $name ]]; then keep[$name]=${!name}; fi
    done
    while IFS= read -r -d '' kv; do unset "${kv%%=*}" 2>/dev/null || true; done < <(env -0)
    for kv in "${envv[@]}"; do
      name=${kv%%=*}
      if [[ $name =~ ^[A-Za-z_][A-Za-z0-9_]*$ && ! -v keep[$name] ]]; then
        export "${kv?}" 2>/dev/null || true
      fi
    done
    for name in "${!keep[@]}"; do export "$name=${keep[$name]}"; done
  fi
  if ((${#argv[@]})); then
    if [[ ${argv[0]} == */* && -x ${argv[0]} ]] || command -v "${argv[0]}" >/dev/null; then
      exe=${argv[0]}
    fi
  fi
  exec "${exe:-claude}" "${args[@]}" --resume "$sid" --fork-session
}

case ${1:-} in
  split) shift; cmd_split "$@" ;;
  exec) shift; cmd_exec "$@" ;;
  *)
    echo "usage: tmux-claude-fork split <pane-id> [split-window flags...]" >&2
    echo "       tmux-claude-fork exec <claude-pid> <session-id>" >&2
    exit 2
    ;;
esac
