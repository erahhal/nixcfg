# Battery meter for tmux's status line, run from a #() job:
#
#   tmux-battery-status <bar length> <percentage RRGGBB> <bar colour>...
#
# Stays running and prints a fresh line whenever UPower reports a change; tmux
# shows the latest line, and starts the job again on the next status redraw if
# it ever exits. Bar colours run from empty to full.
#
# Replaces gpakosz's #{battery_*}, whose refresh loop is killed by loading the
# config in any other tmux server, which left the percentage frozen.
length=$1
text_colour=$2
shift 2
colours=("$@")

meter() {
  local dir scope capacity status total=0 count=0 arrow='↑' full i symbol bar=
  for dir in "${POWER_SUPPLY_DIR:-/sys/class/power_supply}"/*; do
    [[ ${dir##*/} == *[Bb][Aa][Tt]* && -r $dir/capacity ]] || continue
    # Batteries of peripherals (mice, headsets)
    scope=
    [[ -r $dir/scope ]] && read -r scope < "$dir/scope"
    [[ $scope == Device ]] && continue
    # The battery can vanish between the test and the read
    read -r capacity 2>/dev/null < "$dir/capacity" || continue
    status=
    read -r status 2>/dev/null < "$dir/status" || true
    [[ $status == Discharging ]] && arrow='↓'
    total=$((total + capacity))
    count=$((count + 1))
  done
  # Always print a line: tmux shows "not ready" for a job that hasn't.
  if [[ $count == 0 ]]; then
    echo
    return
  fi

  capacity=$((total / count))
  if ((capacity > 100)); then capacity=100; fi
  full=$(((capacity * length + 50) / 100))
  for ((i = 0; i < length; i++)); do
    if ((i < full)); then symbol='◼'; else symbol='◻'; fi
    bar+="#[fg=${colours[i * ${#colours[@]} / length]}]$symbol"
  done
  echo "$arrow $bar#[fg=#$text_colour] $capacity%"
}

# gdbus ignores SIGPIPE, so it outlives this script unless killed. tmux ends a
# job with SIGTERM; if the server just dies, the next event's print fails.
exec {events}< <(exec gdbus monitor --system --dest org.freedesktop.UPower)
gdbus=$!
trap 'kill "$gdbus" 2>/dev/null || true' EXIT
trap 'exit 0' TERM HUP INT PIPE

meter

# gdbus, unlike `upower --monitor`, keeps working when the UPower daemon
# restarts.
while read -r -u "$events" _; do
  meter
done
