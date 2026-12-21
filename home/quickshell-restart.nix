{ pkgs }:

# Restarts the panel -- F4, login autostart, coel-netwatch, coel-theme-switch.
# Kills the previous instance by PID, not by command line: Quickshell
# rewrites its own argv after startup, so a `pkill -f` pattern stops
# matching once the panel's been up a while, leaving the old instance
# running and starting a second one next to it. Two instances fight over
# the one Polkit.qml AuthenticationAgent a session may register; when
# either dies, every pkexec call fails instantly with no prompt. `exec`
# keeps the PID the pidfile just recorded, so that stays accurate even
# though argv isn't.
pkgs.writeShellApplication {
  name = "coel-restart-quickshell";
  runtimeInputs = [ pkgs.quickshell ];
  text = ''
    pidfile="$XDG_RUNTIME_DIR/coel-quickshell.pid"
    if old=$(cat "$pidfile" 2>/dev/null) && [ -n "$old" ]; then
      # writeShellApplication's wrapper runs with set -e: kill on an
      # already-dead PID (stale pidfile) would abort the script here with
      # no relaunch and no error. `|| true` keeps that non-fatal.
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
