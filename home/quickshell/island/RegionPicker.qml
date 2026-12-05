import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "Parts.js" as P

// ctrl+super+A: dim below the bar, drag a box, its size in purple underneath
// (example/Pill Prototype.dc.html, the rg* values). Replies to
// coel-ask-screen by writing "x,y WxH" (layout coordinates, for grim -g) to the
// file it named; empty = cancelled (esc or right click).
Scope {
  id: picker

  property string replyPath: ""
  property int barHeight: 36
  readonly property bool active: replyPath !== ""
  signal cancelled()

  // ---- colours: edit and save, the shell reloads by itself ----
  // "#RRGGBB" is solid; "#AARRGGBB" puts the opacity first: 00 clear,
  // 40 = 25 %, 80 = 50 %, bf = 75 %, ff solid. P.C.* are the theme's colours
  // (Parts.js). The defaults are the prototype's.
  property string colorName: "purple"         // set per call by color=NAME
  property color dimColor: P.dimColor(colorName)   // over the screen, below the bar
  property color accent: P.accent(colorName)
  property color fillColor: P.fillColor(colorName)   // inside the box
  property color borderColor: accent          // the box's ring
  property int borderWidth: 1
  property color labelColor: accent          // size label background
  property color labelTextColor: P.C.bg

  function start(path, color) { colorName = color; replyPath = path; }
  function stop() { replyPath = ""; }
  function reply(geometry) {
    const path = replyPath;
    stop();   // unmap first, so the capture doesn't see the overlay
    Quickshell.execDetached(["sh", "-c", 'printf %s "$1" >"$2.tmp" && mv "$2.tmp" "$2"', "sh", geometry, path]);
    if (geometry === "") cancelled();
  }

  Variants {
    model: picker.active ? Quickshell.screens : []

    delegate: Component {
      PanelWindow {
        id: win
        required property var modelData
        screen: modelData

        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "coel-region-picker"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        anchors { top: true; bottom: true; left: true; right: true }

        property real x0: 0
        property real y0: 0
        property real x1: 0
        property real y1: 0
        readonly property real rx: Math.round(Math.min(x0, x1))
        readonly property real ry: Math.round(Math.min(y0, y1))
        readonly property real rw: Math.round(Math.abs(x1 - x0))
        readonly property real rh: Math.round(Math.abs(y1 - y0))
        readonly property var monitor: Hyprland.monitorFor(modelData)
        readonly property real pixelScale: monitor ? monitor.scale : 1

        Rectangle {
          y: picker.barHeight
          width: parent.width
          height: parent.height - y
          color: picker.dimColor
        }
        Rectangle {   // fill
          x: win.rx; y: win.ry; width: win.rw; height: win.rh
          visible: win.rw > 0 && win.rh > 0
          color: picker.fillColor
        }
        Rectangle {   // ring outside the box
          x: win.rx - picker.borderWidth; y: win.ry - picker.borderWidth
          width: win.rw + 2 * picker.borderWidth; height: win.rh + 2 * picker.borderWidth
          visible: win.rw > 0 && win.rh > 0
          color: "transparent"
          border.width: picker.borderWidth
          border.color: picker.borderColor
        }
        Rectangle {   // size label
          visible: win.rw > 4
          x: Math.min(win.rx, win.width - width)
          y: win.ry + win.rh + 8 + height > win.height ? win.ry - height - 8 : win.ry + win.rh + 8
          width: size.implicitWidth + 16
          height: size.implicitHeight + 4
          radius: 4
          color: picker.labelColor
          Text {
            id: size
            anchors.centerIn: parent
            text: Math.round(win.rw * win.pixelScale) + " × " + Math.round(win.rh * win.pixelScale)
            color: picker.labelTextColor
            font.family: "JetBrains Mono"
            font.pixelSize: 12
          }
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.CrossCursor
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onPressed: (e) => {
            if (e.button === Qt.RightButton) { picker.reply(""); return; }
            win.x0 = win.x1 = e.x;
            win.y0 = win.y1 = e.y;
          }
          onPositionChanged: (e) => {
            if (!(pressedButtons & Qt.LeftButton)) return;
            win.x1 = Math.max(0, Math.min(e.x, win.width));
            win.y1 = Math.max(0, Math.min(e.y, win.height));
          }
          // A bare click picks nothing; keep waiting for a drag.
          onReleased: (e) => {
            if (e.button === Qt.LeftButton && win.rw > 4 && win.rh > 4)
              picker.reply((win.screen.x + win.rx) + "," + (win.screen.y + win.ry) + " " + win.rw + "x" + win.rh);
          }
        }
        Item {
          focus: true
          Keys.onEscapePressed: picker.reply("")
        }
      }
    }
  }
}
