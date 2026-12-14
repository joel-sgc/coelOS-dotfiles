{ pkgs }:

# Restarts the panel -- F4 and the login autostart (home/hyprland.nix),
# coel-netwatch (after NetworkManager restarts), and coel-theme-switch
# (home/theme-cache.nix). Kills the previous instance by PID, not by
# command line: Quickshell rewrites its own argv after startup (confirmed
# live -- a running instance's /proc/<pid>/cmdline no longer carries the
# `-c <path>` it was launched with), so a `pkill -f` pattern stops matching
# once the panel's been up for a bit, silently leaving the old instance
# running and starting a second one next to it. Two instances fight over
# the one Polkit.qml AuthenticationAgent a session may register
# (Quickshell.Services.Polkit allows only one); when either dies, polkit is
# left with no live agent and every pkexec call -- coel-job's rebuild/purge
# included -- fails instantly with "not authorized", no prompt. `exec`
# keeps the PID the pidfile just recorded, so this is accurate even though
# argv isn't.
pkgs.writeShellApplication {
  name = "coel-restart-quickshell";
  runtimeInputs = [ pkgs.quickshell ];
  text = ''
    pidfile="$XDG_RUNTIME_DIR/coel-quickshell.pid"
    if old=$(cat "$pidfile" 2>/dev/null) && [ -n "$old" ]; then
      # writeShellApplication's wrapper runs with set -e, unlike the plain
      # writeShellScript this used to be -- kill on an already-dead PID
      # (stale pidfile, e.g. a crashed previous instance) exits non-zero
      # and would abort the whole script right here, before it ever reaches
      # the exec below, with no relaunch and no error either. `|| true`
      # keeps that failure non-fatal the way the bare script's lack of -e
      # used to.
      kill "$old" 2>/dev/null || true
      for _ in $(seq 1 20); do
        kill -0 "$old" 2>/dev/null || break
        sleep 0.1
      done
      kill -9 "$old" 2>/dev/null || true
    fi
    echo $$ > "$pidfile"
    QML_DISABLE_DISK_CACHE=1 exec quickshell -c ~/.nixos/home/quickshell
  '';
}
