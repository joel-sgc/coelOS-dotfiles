# coel-phone: the only thing the phone's SSH key may run here (a forced command, see default.nix).
# The launcher asks for one verb; sshd hands it over in SSH_ORIGINAL_COMMAND.
#   status  battery|charging|cpu|network|locked|uptime, one line (battery is empty on a desktop)
#   lock    lock this session
#   ring    play a sound a few times, so the laptop can be found
#   clip    the clipboard as base64 on one line (empty when there is none)
# COEL_PHONE_* variables let the tests point it at fake files and tools.
set -u

verb=${SSH_ORIGINAL_COMMAND:-${1:-status}}
sysfs=${COEL_PHONE_SYSFS:-/sys/class/power_supply}
proc=${COEL_PHONE_PROC:-/proc}
sound=${COEL_PHONE_SOUND:-/run/current-system/sw/share/sounds/freedesktop/stereo/phone-incoming-call.oga}
user=$(id -un)
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}

session() { loginctl show-user "$user" -p Display --value 2>/dev/null; }

status() {
  local bat="" chg=0 d st
  for d in "$sysfs"/BAT*; do
    [ -r "$d/capacity" ] || continue
    bat=$(cat "$d/capacity")
    st=$(cat "$d/status" 2>/dev/null)
    case $st in Charging | Full) chg=1 ;; esac
    break
  done

  local u1 n1 s1 i1 u2 n2 s2 i2 t1 t2 cpu=0
  read -r _ u1 n1 s1 i1 _ <"$proc/stat"
  sleep "${COEL_PHONE_SAMPLE:-0.3}"
  read -r _ u2 n2 s2 i2 _ <"$proc/stat"
  t1=$((u1 + n1 + s1 + i1)); t2=$((u2 + n2 + s2 + i2))
  if [ "$t2" -gt "$t1" ]; then cpu=$((100 - (100 * (i2 - i1)) / (t2 - t1))); fi

  local net lock=0 up
  net=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | sed -n 's/^yes://p' | head -1 | tr -d '|\n')
  if [ "$(loginctl show-session "$(session)" -p LockedHint --value 2>/dev/null)" = yes ]; then lock=1; fi
  up=$(cut -d' ' -f1 "$proc/uptime" | cut -d. -f1)
  echo "$bat|$chg|$cpu|$net|$lock|$up"
}

case $verb in
  status) status ;;
  lock) loginctl lock-session "$(session)" ;;
  ring)
    # detached, so the sound goes on after the connection closes ($BASH: the forced command's PATH has no bash)
    setsid -f "$BASH" -c 'for _ in 1 2 3; do paplay "$1"; done' _ "$sound" >/dev/null 2>&1
    ;;
  clip)
    for s in "$XDG_RUNTIME_DIR"/wayland-*; do
      case $s in *.lock) ;; *) export WAYLAND_DISPLAY=${s##*/}; break ;; esac
    done
    wl-paste --no-newline 2>/dev/null | head -c 20000 | base64 -w0
    echo
    ;;
  *) echo "coel-phone: unknown request: $verb" >&2; exit 2 ;;
esac
