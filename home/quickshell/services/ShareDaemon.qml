import QtQuick
import Quickshell
import Quickshell.Io

// The real share backend: coel-shared (modules/share) over its Unix socket, one
// JSON object per line. systemd starts the daemon on the first connection.
Scope {
  id: daemon
  readonly property bool demo: false
  signal event(var msg)

  property var socket: null
  property bool up: false

  function request(msg) {
    if (!up) return;
    socket.write(JSON.stringify(msg) + "\n");
    socket.flush();
  }

  // A Socket whose connection failed doesn't try again, so each attempt is a
  // new one.
  function reconnect() {
    if (socket) socket.destroy();
    socket = socketComponent.createObject(daemon);
    socket.connected = true;
  }

  function changed(s) {
    if (s !== socket || s.connected === up) return;
    up = s.connected;
    if (up) {
      event({ ev: "reset" });
      request({ op: "hello" });
    } else event({ ev: "offline" });
  }

  Component {
    id: socketComponent
    Socket {
      id: s
      path: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/coel-share.sock"
      parser: SplitParser {
        onRead: line => {
          let msg;
          try { msg = JSON.parse(line); } catch (e) { return; }
          daemon.event(msg);
        }
      }
      onConnectionStateChanged: daemon.changed(s)
    }
  }
  Timer {
    interval: 3000
    repeat: true
    running: !daemon.up
    onTriggered: daemon.reconnect()
  }
  // Told after a moment, so a daemon that is there never flashes as offline.
  Timer { interval: 1000; running: true; onTriggered: if (!daemon.up) daemon.event({ ev: "offline" }) }
  Component.onCompleted: reconnect()
}
