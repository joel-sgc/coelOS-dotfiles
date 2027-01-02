# coel-openconnect-luc-run: root-side half of the openconnect backend.
# Invoked by systemd as `openconnect-luc@<uid>.service`'s ExecStart ("%i" is
# the instance -- the uid of the user who authenticated). Reads the session
# file that coel-vpn-connect's unprivileged authenticate phase wrote to that
# user's own runtime dir, feeds the cookie to openconnect on stdin (never on
# argv -- argv is visible to any user via /proc or `systemctl status`), and
# execs into it so systemd tracks the real openconnect PID.
#
# $HIP_WRAPPER is exported by the Nix wrapper around this script -- the
# store path of coel-openconnect-hipreport (modules/globalprotect-openconnect.nix).
#
# The session file belongs to the user and this unit starts without a prompt, so
# everything in it is untrusted: never source it, and check each value before it
# reaches root's openconnect, which would run a program named in an option.
#
# Env: GP_IFACE         tunnel interface name (default gpd0, matches vpn-routes.sh)
#      GP_SESSION_FILE  for the tests

uid="${1:?usage: coel-openconnect-luc-run <uid>}"
session_file="${GP_SESSION_FILE:-/run/user/$uid/coel-openconnect-luc-session}"
iface="${GP_IFACE:-gpd0}"

# A device named $iface can be left behind persistent (survives its owning
# process dying -- confirmed via `ip -d link show gpd0` showing `persist
# on`) by the vendor client, or by a previous openconnect run that crashed
# after creating the tun but before this process exited. Either way,
# openconnect's own TUNSETIFF then fails with "Device or resource busy"
# trying to create a device under the same name. We run as root here, so
# clear it unconditionally before every attempt; harmless if it's already
# gone.
ip link delete dev "$iface" >/dev/null 2>&1 || true

if [ ! -r "$session_file" ]; then
  echo "coel-openconnect-luc-run: no session file at $session_file" >&2
  exit 1
fi

session=$(head -c 65536 -- "$session_file" | tr -d '\0')
rm -f -- "$session_file"

# field NAME PATTERN: the value of a NAME='value' line, as the .exp file's shq
# wrote it. Empty if there is none; stops here if it does not match PATTERN.
field() {
  local line value=""
  while IFS= read -r line; do
    case "$line" in
      "$1='"*"'") value="${line#"$1='"}"; value="${value%"'"}" ;;
    esac
  done <<<"$session"
  value="${value//"'\\''"/"'"}"
  if [ -n "$value" ] && ! [[ "$value" =~ ^($2)$ ]]; then
    echo "coel-openconnect-luc-run: unexpected $1 in the session file" >&2
    return 1
  fi
  printf '%s' "$value"
}

host_re='[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?'
COOKIE=$(field COOKIE '.*') || exit 1
CONNECT_URL=$(field CONNECT_URL "(https://)?$host_re(/[A-Za-z0-9._~%/?=&:+-]*)?") || exit 1
HOST=$(field HOST "$host_re") || exit 1
FINGERPRINT=$(field FINGERPRINT '[A-Za-z0-9:+/=-]+') || exit 1
RESOLVE=$(field RESOLVE '[][A-Za-z0-9.:-]+') || exit 1

: "${COOKIE:?session file had no COOKIE}"
target="${CONNECT_URL:-${HOST:?session file had neither CONNECT_URL nor HOST}}"

args=(
  --protocol=gp
  --interface="$iface"
  --csd-wrapper="$HIP_WRAPPER"
  --cookie-on-stdin
  --pid-file=/run/openconnect-luc.pid
)
[ -n "${FINGERPRINT:-}" ] && args+=(--servercert="$FINGERPRINT")
[ -n "${RESOLVE:-}" ] && args+=(--resolve="$RESOLVE")

exec openconnect "${args[@]}" "$target" <<< "$COOKIE"
