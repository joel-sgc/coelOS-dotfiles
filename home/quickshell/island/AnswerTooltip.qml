import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import "Parts.js" as P

// The assistant's full answer, following the pointer (super+shift+A), for
// reading without looking up at the bar. The pill still shows its own states.
// Clicks pass through and it never takes focus; esc closes it (a non-consuming
// bind in hyprland.lua on the global shortcut below), otherwise it goes after 30 s.
Scope {
  id: tip

  property string answer: ""
  property var target: null
  property int px: 0
  property int py: 0
  property color accent: P.C.pu

  // x, y are Hyprland layout coordinates.
  function move(x, y) {
    const s = Quickshell.screens.find(m => x >= m.x && x < m.x + m.width && y >= m.y && y < m.y + m.height);
    if (!s) return;
    target = s;
    px = x - s.x;
    py = y - s.y;
  }
  function show(text, x, y, color) {
    accent = P.accent(color);
    target = Quickshell.screens[0];
    move(x, y);
    answer = text.trim();
    timer.restart();
  }
  function close() {
    timer.stop();
    answer = "";
  }

  // A global shortcut, so that Esc does not start a process on every press.
  GlobalShortcut {
    name: "hideAnswer"
    description: "Close the assistant's answer tooltip"
    onPressed: tip.close()
  }

  Timer { id: timer; interval: 30000; onTriggered: tip.close() }

  // A click-through surface gets no pointer events, so ask Hyprland where the
  // pointer is while the answer is up. One connection per request.
  Socket {
    id: cursor
    path: Hyprland.requestSocketPath
    onConnectedChanged: {
      if (!connected) return;
      write("cursorpos");
      flush();
    }
    parser: SplitParser {
      splitMarker: ""
      onRead: (data) => {
        const at = data.split(",").map(Number);
        if (at.length === 2 && at.every(Number.isFinite)) tip.move(at[0], at[1]);
        cursor.connected = false;
      }
    }
  }
  Timer {
    interval: 16
    repeat: true
    running: tip.answer !== ""
    onTriggered: cursor.connected = true
  }

  LazyLoader {
    active: tip.answer !== ""

    PanelWindow {
      id: win
      screen: tip.target
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.namespace: "coel-answer-tooltip"
      // Covers the screen and takes no input; only the box inside moves.
      anchors { top: true; bottom: true; left: true; right: true }
      mask: Region {}

      Rectangle {
        id: box
        // Below and right of the pointer, flipped or clamped to stay on screen.
        x: Math.max(8, Math.min(tip.px + 16, win.width - width - 8))
        y: Math.max(8, tip.py + 20 + height > win.height - 8 ? tip.py - height - 12 : tip.py + 20)
        width: column.width + 16
        height: column.height + 8
        radius: 0
        color: P.C.bg
        border.width: 1
        border.color: tip.accent

        Column {
          id: column
          x: 8
          y: 4

          Text {
            width: Math.min(implicitWidth, 520)
            text: tip.answer
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 18
            elide: Text.ElideRight
            color: "#ffffff"
            font.family: "JetBrains Mono"
            font.pixelSize: 12
          }
        }
      }
    }
  }
}
