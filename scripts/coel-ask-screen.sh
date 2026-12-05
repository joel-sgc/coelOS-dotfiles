# coel-ask-screen [region] [tooltip] [color=NAME] (default: purple)
#
# Screenshots the whole screen (or a dragged region), has headless `claude -p`
# answer what is on it, copies the answer, and reports progress to the bar
# (IpcHandler "assistant", sysPanel/Panel.qml). `tooltip` also shows the answer
# beside the pointer. Running it again while a run is in flight cancels it.

STATE_DIR="${XDG_RUNTIME_DIR:-/tmp}/coel-ask-screen"
QS_PATH="$HOME/.nixos/home/quickshell"
MODEL="${COEL_ASK_MODEL:-}"
# Forward proxy on jsgc-server (tinyproxy, Tailscale-only, Anthropic hosts
# only -- see server-dotfiles/home/claude-proxy.nix). Applied to the claude
# process alone. COEL_ASK_PROXY="" forces a direct connection.
PROXY="${COEL_ASK_PROXY-@askProxy@}"
REGION="" TOOLTIP="" COLOR=purple
for arg in "$@"; do
  case "$arg" in
    region) REGION=1 ;;
    tooltip) TOOLTIP=1 ;;
    color=*) COLOR="${arg#color=}" ;;
  esac
done
# Screenshots may contain secrets: keep them private and short-lived.
mkdir -p "$STATE_DIR" && chmod 700 "$STATE_DIR"

bar() {
  [[ "$COLOR" == "low_contrast" && "$1" != "tooltip" ]] && return 0
  quickshell ipc -p "$QS_PATH" call assistant "$@" >/dev/null 2>&1 || true
}

# Re-press = cancel. The children are listed first and killed after the script,
# so that it cannot go on to report a failure for the child it lost.
PIDFILE="$STATE_DIR/pid"
if [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
  old=$(cat "$PIDFILE")
  kids=$(pgrep -P "$old" || true)
  kill "$old" 2>/dev/null || true
  for kid in $kids; do kill "$kid" 2>/dev/null || true; done
  rm -f "$PIDFILE"
  bar clear
  exit 0
fi
echo $$ >"$PIDFILE"

IMG="$STATE_DIR/screen.png" OUT="$STATE_DIR/answer.txt"
trap 'rm -f "$IMG" "$PIDFILE"' EXIT

# The picker (island/RegionPicker.qml) writes "x,y WxH" to $SEL, or nothing when
# cancelled. Wait up to 60 s for it.
grab=() subject="my entire screen"
if [[ -n "$REGION" ]]; then
  SEL="$STATE_DIR/selection"
  rm -f "$SEL"
  quickshell ipc -p "$QS_PATH" call assistant regionLC -- "$SEL" "$COLOR" >/dev/null 2>&1 || exit 1
  for ((i = 0; i < 1200; i++)); do [[ -f "$SEL" ]] && break; sleep 0.05; done
  selection=$(cat "$SEL" 2>/dev/null || true)
  rm -f "$SEL"
  [[ -z "$selection" ]] && { bar clear; exit 0; }
  grab=(-g "$selection") subject="a part of my screen"
fi

bar working
sleep 0.1
grim "${grab[@]}" "$IMG" || { bar fail "screenshot failed"; exit 1; }

PROMPT="The file $IMG is a screenshot of $subject. Read it with the Read tool, find the question(s) or problem(s) on screen, and solve them.
Reply with the SHORTEST possible answer, nothing else: no preamble, no explanation, no restating the question, no markdown.
- Multiple choice: only the chosen letters/numbers, in on-screen order, comma separated (e.g. A, C, B). One per question.
- Numeric/short answer: just the value (with unit only if needed).
- Code or a command: just the minimal fix or command, no commentary.
- If there is no problem on screen, reply: nothing found"

args=(-p "$PROMPT" --tools Read --allowedTools Read --add-dir "$STATE_DIR" --no-session-persistence)
[[ -n "$MODEL" ]] && args+=(--model "$MODEL")

# Use the proxy only if it answers within 2s; otherwise go direct so the
# keybind never fails just because the server is down or Tailscale is off.
envs=()
if [[ -n "$PROXY" ]]; then
  hostport="${PROXY#*://}"
  timeout 2 bash -c "exec 3<>/dev/tcp/${hostport%%:*}/${hostport##*:}" 2>/dev/null && envs=("HTTPS_PROXY=$PROXY" "https_proxy=$PROXY")
fi

# Run from the state dir so no project CLAUDE.md gets pulled in. `exec` makes
# claude the direct child, so cancelling kills it.
if (cd "$STATE_DIR" && exec env "${envs[@]}" claude "${args[@]}" >"$OUT" 2>"$STATE_DIR/err.txt") && [[ -s "$OUT" ]]; then
  wl-copy <"$OUT"
  bar "done" -- "$(grep -m1 -v '^[[:space:]]*$' "$OUT" | tr -s '[:space:]' ' ' | cut -c1-60)"
  # An `if`, not `&&`: as the last command that made a run without it exit 1.
  if [[ -n "$TOOLTIP" ]] && pos=$(hyprctl cursorpos); then
    bar tooltip -- "$(<"$OUT")" "${pos%,*}" "${pos##* }" "$COLOR"
  fi
else
  bar fail "claude failed (see $STATE_DIR/err.txt)"
  exit 1
fi