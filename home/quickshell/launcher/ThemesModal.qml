import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"

// ===== THEMES (modal) =====
// Browse and switch the color palette, opened from the launcher's system
// tab. Swatches are drawn straight from Themes.qml's own per-theme data,
// never Pal.*, so browsing never touches the live palette -- only Apply
// (coel-theme-switch, home/theme-cache.nix) actually changes anything.
// No live whole-desktop preview (see example/Themes.dc.html's mockup for
// that fuller idea) -- there's no safe way to provisionally swap the real
// Pal singleton without actually applying and restarting the panel.
PanelWindow {
  id: root

  property bool shown: false
  property int selIndex: 0
  // Which Themes.all[] entry matches what's actually live right now,
  // found by matching two fields against the real Pal singleton (Pal.qml
  // always reflects whatever was last applied, by rebuild or by
  // coel-theme-switch) -- avoids a separate "what's active" round trip.
  property int activeIdx: 0
  property bool applying: false
  property string appliedName: ""

  function findActive() {
    const all = Themes.all;
    // Pal.base/Pal.blue are QML `color` values, not strings -- comparing
    // them to Themes.qml's plain hex strings with === always fails (never
    // equal regardless of which theme is active), which is why this
    // always fell through to index 0 before. .toString() renders a color
    // as "#rrggbb", matching Themes.qml's own format exactly.
    for (let i = 0; i < all.length; i++) {
      if (all[i].base === Pal.base.toString() && all[i].blue === Pal.blue.toString()) return i;
    }
    return 0;
  }
  function open() {
    const mon = Hyprland.focusedMonitor;
    if (mon) for (const s of Quickshell.screens) if (s.name === mon.name) root.screen = s;
    activeIdx = findActive();
    selIndex = activeIdx;
    applying = false;
    appliedName = "";
    shown = true;
    Qt.callLater(() => keys.forceActiveFocus());
  }
  function close() {
    if (applying) return;
    shown = false;
  }
  function move(delta) {
    const n = Themes.all.length;
    selIndex = (selIndex + delta + n) % n;
  }
  function apply() {
    if (applying) return;
    applying = true;
    appliedName = Themes.all[selIndex].name;
    // Straight to a plain file, not console.log -- that lands in
    // quickshell's own internal qslog, interleaved with its binary
    // window-tracking telemetry and no more readable than the journal
    // console.log was tried against first (neither captured this
    // output at all). Truncated every run so it only ever holds the
    // latest attempt.
    applyProc.command = ["sh", "-c",
      "exec coel-theme-switch \"$1\" >\"$HOME/.cache/coel-theme-switch.log\" 2>&1", "sh", appliedName];
    applyProc.running = true;
  }

  Process {
    id: applyProc
    onExited: {
      root.applying = false;
      root.activeIdx = root.findActive();
    }
  }

  visible: shown
  onVisibleChanged: if (visible) Qt.callLater(() => keys.forceActiveFocus())
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  WlrLayershell.namespace: "coel-themes"

  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(Pal.scrim, 0.62)
    MouseArea { anchors.fill: parent }
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true
    Keys.onPressed: (e) => {
      e.accepted = true;
      if (e.key === Qt.Key_Escape) { root.close(); return; }
      if (root.applying) return;
      const enter = e.key === Qt.Key_Return || e.key === Qt.Key_Enter;
      if (e.key === Qt.Key_Up || e.key === Qt.Key_K) root.move(-1);
      else if (e.key === Qt.Key_Down || e.key === Qt.Key_J) root.move(1);
      else if (enter && !e.isAutoRepeat) root.apply();
      else e.accepted = false;
    }
  }

  Rectangle {
    id: dialog
    width: Math.min(520, root.width - 32)
    x: (root.width - width) / 2
    y: Math.max(24, (root.height - height) / 2)
    height: body.implicitHeight + 20
    radius: Globals.eyeCandyOff ? 0 : 16
    color: Pal.base
    border.width: 1
    border.color: Pal.surface2

    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 16; rightMargin: 16; topMargin: 10 }
      spacing: 4

      RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 8
        spacing: 8
        PhIcon { name: "palette"; font.pixelSize: 15; color: Pal.blue }
        Mono { text: "themes"; font.weight: Font.Medium; color: Pal.blue }
        Mono { text: "─ coelOS ─"; color: Pal.overlay1 }
        Item { Layout.fillWidth: true }
        TextButton {
          onClicked: root.close()
          Mono { text: "[×]"; color: parent.parent.hovered ? Pal.red : Pal.overlay1 }
        }
      }

      Repeater {
        model: Themes.all
        delegate: Rectangle {
          id: row
          required property var modelData
          required property int index
          Layout.fillWidth: true
          height: 36
          radius: Globals.eyeCandyOff ? 0 : 6
          color: row.index === root.selIndex ? Pal.surface2 : "transparent"

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: { root.selIndex = row.index; root.apply(); }
          }

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            spacing: 10

            Row {
              spacing: 3
              Repeater {
                model: ["base", "surface2", "red", "yellow", "green", "blue", "mauve"]
                delegate: Rectangle {
                  required property string modelData
                  width: 13
                  height: 13
                  radius: 2
                  color: row.modelData[modelData]
                  border.width: 1
                  border.color: Pal.surface2
                }
              }
            }

            Mono { text: row.modelData.name; color: row.index === root.selIndex ? Pal.text : Pal.subtext1 }
            Item { Layout.fillWidth: true }
            Mono { visible: row.index === root.activeIdx; text: "in use"; color: Pal.green }
          }
        }
      }

      Mono {
        Layout.topMargin: 2
        Layout.bottomMargin: 4
        visible: root.applying
        text: "applying " + root.appliedName + "..."
        color: Pal.yellow
      }

      RowLayout {
        Layout.topMargin: 4
        Layout.bottomMargin: 2
        spacing: 14
        Mono { text: "j k"; color: Pal.yellow }
        Mono { text: "theme"; color: Pal.overlay1 }
        Mono { text: "⏎"; color: Pal.yellow }
        Mono { text: "apply"; color: Pal.overlay1 }
        Mono { text: "esc"; color: Pal.yellow }
        Mono { text: "close"; color: Pal.overlay1 }
      }
    }
  }
}
