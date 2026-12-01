# Claude Code Notification hook (hooks.Notification in settings.json): one
# desktop notification per event that says which session it is and whether
# Claude is blocked on you or has simply finished.
#
# Claude Code's own terminal notification is switched off
# (preferredNotifChannel = "notifications_disabled"). It is titled just
# "Claude Code", and its most common one, "Claude is waiting for your
# input", is the idle_prompt event: the turn ended and the prompt then sat
# untouched for a minute. It reads like a question, and from several
# sessions there is no telling which one sent it.
#
# Claude Code runs this hook before its own channel, whatever that is set
# to, with the event as JSON on stdin (notification_type, message,
# session_id, cwd, transcript_path). The notification goes out as OSC 99 on
# the session's own terminal, wrapped in tmux's passthrough inside tmux, so
# foot or kitty shows it (Activate focuses that terminal) and it also works
# over ssh. It is skipped when that pane is on screen in a focused tmux
# client. Each event is logged to $XDG_STATE_HOME/claude-notify/events.jsonl.
#
#   CLAUDE_NOTIFY_DRY_RUN=1  print what would be sent instead of sending it

tab=$'\t'
input=$(cat)
field() { jq -r --arg k "$1" '.[$k] // empty' <<<"$input" 2>/dev/null || true; }
type=$(field notification_type)
message=$(field message)
session_id=$(field session_id)
cwd=$(field cwd)
transcript=$(field transcript_path)

cfg=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
shopt -s nullglob

log_event() {
  local dir=${XDG_STATE_HOME:-$HOME/.local/state}/claude-notify
  mkdir -p "$dir" 2>/dev/null || return 0
  local log=$dir/events.jsonl
  jq -cn --arg type "$type" --arg message "$message" --arg sid "$session_id" \
    --arg name "$1" --arg sent "$2" \
    '{at: (now | todate), type: $type, message: $message, session: $sid,
      name: $name, sent: $sent}' >>"$log" 2>/dev/null || return 0
  if (($(wc -l <"$log") > 400)); then
    tail -n 200 "$log" >"$log.tmp" && mv "$log.tmp" "$log"
  fi
}

# The claude process that ran this hook: the nearest ancestor with a
# sessions/<pid>.json, else the live process registered for this session.
claude_pid=
p=$PPID
for _ in 1 2 3 4 5 6 7 8; do
  if ! [[ $p =~ ^[0-9]+$ ]] || ((p <= 1)); then
    break
  fi
  if [[ -e $cfg/sessions/$p.json ]]; then
    claude_pid=$p
    break
  fi
  p=$(awk '/^PPid:/ { print $2 }' "/proc/$p/status" 2>/dev/null) || break
done
if [[ -z $claude_pid && -n $session_id ]]; then
  for f in "$cfg"/sessions/*.json; do
    p=$(jq -r --arg s "$session_id" 'select(.sessionId == $s) | .pid' "$f" 2>/dev/null) || continue
    if [[ $p =~ ^[0-9]+$ && -d /proc/$p ]]; then
      claude_pid=$p
      break
    fi
  done
fi

claude_env() {
  [[ -n $claude_pid ]] || return 0
  tr '\0' '\n' <"/proc/$claude_pid/environ" 2>/dev/null | sed -n "s/^$1=//p" | head -n 1
}
tmux_socket=${TMUX:-$(claude_env TMUX)}
pane=${TMUX_PANE:-$(claude_env TMUX_PANE)}
[[ -n $tmux_socket ]] || pane=
tmux_() { TMUX=$tmux_socket tmux "$@" 2>/dev/null; }

# Name: the title Claude Code gives the terminal (the pane title in tmux,
# minus its status glyph), else its session name, else the directory.
name='' where=''
if [[ -n $pane ]]; then
  title=$(tmux_ display -p -t "$pane" '#{pane_title}') || title=''
  case $title in
    "✳ "* | "◐ "* | "◑ "* | "> "* | "* "*) name=${title#* } ;;
  esac
  win_name='' loc='' panes=''
  IFS=$tab read -r win_name loc panes < <(
    tmux_ display -p -t "$pane" \
      "#{window_name}$tab#{session_name}:#{window_index}$tab#{window_panes}.#{pane_index}"
  ) || true
  if [[ -n $win_name ]]; then
    where="in $win_name ($loc"
    [[ ${panes%%.*} == 1 ]] || where+=".${panes#*.}"
    where+=")"
  fi

  # On screen in a focused client: you're already looking at it.
  while IFS=$tab read -r flags client_pane; do
    if [[ $client_pane == "$pane" && ,$flags, == *,focused,* ]]; then
      log_event "$name" "skipped: pane focused"
      exit 0
    fi
  done < <(tmux_ list-clients -F "#{client_flags}$tab#{pane_id}")
fi
if [[ -z $name && -n $claude_pid ]]; then
  name=$(jq -r '.name // empty' "$cfg/sessions/$claude_pid.json" 2>/dev/null) || name=''
fi
[[ -n $name ]] || name=${cwd##*/}
[[ -n $name ]] || name="Claude Code"
[[ -n $where || -z $cwd ]] || where="in ${cwd/#"$HOME"/\~}"

# jq over the transcript's entries, newest first. Lines that don't parse
# (one still being written) are skipped.
transcript_jq() {
  [[ -r $transcript ]] || return 0
  { tac "$transcript" 2>/dev/null || true; } | jq -Rrn "$1" 2>/dev/null || true
}
main_entries='inputs | fromjson? | select(.type == "assistant" and (.isSidechain | not))'

# Claude's closing words: the last non-empty line of its newest text,
# markdown stripped, cut to its last ~180 characters (where a closing
# question sits).
last_line() {
  local s
  s=$(transcript_jq "first($main_entries | [.message.content[]? | select(.type == \"text\") | .text] | last // empty | select(length > 0))" |
    awk 'NF { l = $0 } END { print l }' |
    sed -E 's/\*\*|`//g; s/^[[:space:]#>*-]+//; s/[[:space:]]+$//')
  if ((${#s} > 180)); then
    s=${s: -180}
    s="…${s#* }"
  fi
  printf '%s' "$s"
}

# The tool call a permission prompt waits on, from the newest assistant
# entry, as "<kind><tab><detail>".
pending_tool() {
  transcript_jq "first($main_entries)"' | [.message.content[]? | select(.type == "tool_use")] | last // empty
    | if .name == "AskUserQuestion" then
        "question\t" + ((.input.questions // [])[0].question // "")
      else
        "tool\t" + .name + (
          (.input.description // .input.command // .input.file_path
            // .input.url // .input.pattern // empty)
          | if type == "string" then ": " + (split("\n")[0])[0:160] else "" end)
      end'
}

state='' detail=$message
case $type in
  idle_prompt)
    state="Finished"
    detail=$(last_line)
    [[ -n $detail ]] || detail="Ready for your next prompt"
    ;;
  permission_prompt)
    state="Needs permission"
    kind='' what=''
    IFS=$tab read -r kind what < <(pending_tool) || true
    if [[ $kind == question ]]; then
      state="Question"
    fi
    [[ -z $what ]] || detail=$what
    ;;
  worker_permission_prompt)
    state="Needs permission"
    ;;
  elicitation_dialog | elicitation_url_dialog | agent_needs_input)
    state="Needs you"
    ;;
esac

title=$name
[[ -z $state ]] || title="$state: $name"
body=$detail
[[ -z $where ]] || body+=$'\n'"$where"

# Control characters out (newlines stay in the body).
title=$(tr -d '\000-\037\177' <<<"$title")
body=$(tr -d '\000-\011\013-\037\177' <<<"$body")

if [[ -n ${CLAUDE_NOTIFY_DRY_RUN:-} ]]; then
  printf 'pid: %s\npane: %s\ntitle: %s\nbody: %s\n' "${claude_pid:-?}" "$pane" "$title" "$body"
  exit 0
fi

# The terminal Claude Code draws on (the pane's pty inside tmux).
tty=''
if [[ -n $claude_pid ]]; then
  tty=$(readlink "/proc/$claude_pid/fd/1" 2>/dev/null) || tty=''
fi
[[ $tty == /dev/pts/* || $tty == /dev/tty* ]] || tty=/dev/tty

osc() {
  local seq=$'\e]99;'$1$'\e\\'
  if [[ -n $pane ]]; then
    seq=$'\ePtmux;'${seq//$'\e'/$'\e\e'}$'\e\\'
  fi
  printf '%s' "$seq"
}
b64() { printf '%s' "$1" | base64 -w0; }
id="claude-notify-$$"

if { osc "i=$id:d=0:e=1:p=title;$(b64 "$title")" &&
  osc "i=$id:d=1:e=1:p=body;$(b64 "$body")"; } 2>/dev/null >"$tty"; then
  log_event "$name" "$tty"
else
  log_event "$name" "failed: $tty"
fi
exit 0
