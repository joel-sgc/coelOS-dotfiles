import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Share.js" as Share

// ===== SHARE (modal) =====
// example/Share.dc.html: one dialog over every share network, send and receive
// tabs. All state is ShareHub's; progress carries on in the pill once closed.
//   ipc call share open|clipboard|screenshot|files|close
//   ipc call share demo incoming|airdrop|own|no-airdrop   (demo backend only)
Scope {
  id: scope

  // Built only while open, plus a 180 ms grace period past close so the
  // dialog's own 160 ms fade-out (below) finishes before the LazyLoader
  // tears the window down -- same reasoning as Overview.qml's LazyLoader.
  property bool alive: false
  function sync() {
    if (ShareHub.open) { closeTimer.stop(); alive = true; }
    else closeTimer.restart();
  }
  Timer { id: closeTimer; interval: 180; onTriggered: scope.alive = false }
  Connections { target: ShareHub; function onOpenChanged() { scope.sync(); } }
  Component.onCompleted: scope.sync()

  IpcHandler {
    target: "share"
    function open(): void { ShareHub.openModal("", ""); }
    function clipboard(): void { ShareHub.openModal("clipboard", ""); }
    function screenshot(): void { ShareHub.openModal("shot", ""); }
    function files(): void { ShareHub.openModal("files", ""); }
    function close(): void { ShareHub.close(); }
    function demo(what: string): void { if (ShareHub.demo) ShareHub.backend.trigger(what); }
  }

  LazyLoader {
    active: scope.alive

  PanelWindow {
    id: win
    readonly property bool candy: !Globals.eyeCandyOff
    // Gets out of the way while a file chooser is up.
    readonly property bool shown: ShareHub.open && !ShareHub.picking
    // Stays mapped while the 160 ms exit plays.
    visible: shown || dialog.opacity > 0
    onShownChanged: if (shown) keys.forceActiveFocus()

    function onOpened() {
      const m = Hyprland.focusedMonitor;
      win.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
      win.closeMenu();
      keys.forceActiveFocus();
    }
    // The Connections below only fires on a *change* of ShareHub.open, which
    // it won't see for the very first open after being lazily (re)created --
    // by then ShareHub.open was already true. Component.onCompleted covers
    // that creation case; the Connections covers it staying alive across a
    // second real open (closed then reopened within the 180 ms grace window).
    Component.onCompleted: win.onOpened()

    Connections {
      target: ShareHub
      function onOpenChanged() { if (ShareHub.open) win.onOpened(); }
      function onTabChanged() { win.closeMenu(); }
    }

    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "coel-share"

    // ---- network menu ----
    property string menuFor: ""
    function openMenu(tile) {
      const d = ShareHub.device(tile.deviceId);
      if (!d || Share.reachable(d, ShareHub.off).length === 0) return;
      const p = tile.mapToItem(dialog, tile.width / 2, tile.height - 8);
      menu.x = Math.max(8, Math.min(dialog.width - menu.width - 8, p.x - menu.width / 2));
      menu.anchorY = p.y;
      menuFor = tile.deviceId;
    }
    function closeMenu() { menuFor = ""; }

    function applyFix(p) { for (const net of p.nets) ShareHub.fix(net); }

    // ---- keyboard ----
    Item {
      id: keys
      anchors.fill: parent
      focus: true
      Keys.onPressed: (e) => {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        e.accepted = true;
        if (e.key === Qt.Key_Escape) { if (win.menuFor) win.closeMenu(); else ShareHub.close(); return; }
        if (e.text === "1") { ShareHub.tab = "send"; return; }
        if (e.text === "2") { ShareHub.tab = "receive"; return; }
        if (e.text === "c") { const p = Share.prompts(ShareHub.fixes)[0]; if (p) win.applyFix(p); return; }
        if (ShareHub.tab !== "send") return;
        if (e.key === Qt.Key_Tab || e.key === Qt.Key_Backtab) { win.closeMenu(); ShareHub.cycleVia(ShareHub.sel); return; }
        if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
          win.closeMenu();
          const s = ShareHub.status[ShareHub.sel];
          if (e.modifiers & Qt.ShiftModifier) ShareHub.togglePick(ShareHub.sel);
          else if (s && (s.st === "failed" || s.st === "declined")) ShareHub.send([ShareHub.sel]);   // retry
          else ShareHub.send();
          return;
        }
        const dir = e.key === Qt.Key_Left || e.text === "h" ? "left" : e.key === Qt.Key_Right || e.text === "l" ? "right"
          : e.key === Qt.Key_Up || e.text === "k" ? "up" : e.key === Qt.Key_Down || e.text === "j" ? "down" : "";
        if (!dir) { e.accepted = false; return; }
        win.closeMenu();
        ShareHub.sel = Share.move(ShareHub.ownDevices.map(d => d.id), ShareHub.nearDevices.map(d => d.id), ShareHub.sel, dir);
      }
    }

    // ---- scrim ----
    Rectangle {
      anchors.fill: parent
      color: Qt.alpha(Pal.scrim, 0.62)
      opacity: dialog.opacity
      MouseArea { anchors.fill: parent; onClicked: ShareHub.close() }
    }

    // ---- dialog ----
    Rectangle {
      id: dialog
      width: Math.min(640, win.width - 32)
      height: Math.min(content.implicitHeight + 20, win.height - 32)
      x: Math.round((win.width - width) / 2)
      y: Math.max(16, Math.round((win.height - height) / 2))
      radius: Globals.eyeCandyOff ? 0 : 16
      color: Pal.base
      border.width: 1
      border.color: Pal.surface2

      opacity: win.shown ? 1 : 0
      scale: win.shown || !win.candy ? 1 : 0.97
      Behavior on opacity { enabled: win.candy; NumberAnimation { duration: win.shown ? 220 : 160; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? [0.2, 0, 0, 1, 1, 1] : [0.4, 0, 1, 1, 1, 1] } }
      Behavior on scale { enabled: win.candy; NumberAnimation { duration: win.shown ? 220 : 160; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? [0.2, 0, 0, 1, 1, 1] : [0.4, 0, 1, 1, 1, 1] } }

      MouseArea { anchors.fill: parent; onClicked: { win.closeMenu(); keys.forceActiveFocus(); } }

      Flickable {
        anchors.fill: parent
        anchors.topMargin: 6
        anchors.bottomMargin: 14
        anchors.leftMargin: 16
        anchors.rightMargin: 16
        contentHeight: content.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        ColumnLayout {
          id: content
          width: parent.width
          spacing: 0

          RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            Layout.bottomMargin: 8
            spacing: 8
            PhIcon { name: "share-fat"; font.pixelSize: 15; color: Pal.blue }
            Mono { text: "share"; color: Pal.blue; font.weight: Font.Medium }
            Mono {
              textFormat: Text.PlainText
              color: Pal.overlay1
              text: "─ " + (ShareHub.tab === "receive" ? "receiving" : ShareHub.payload ? ShareHub.payload.title : "") + " ─"
            }
            Mono { visible: ShareHub.demo; text: "demo · nothing is sent"; color: Pal.yellow; font.pixelSize: 11 }
            Item { Layout.fillWidth: true }
            Repeater {
              model: [["send", "1"], ["receive", "2"]]
              Rectangle {
                required property var modelData
                readonly property bool on: ShareHub.tab === modelData[0]
                implicitWidth: tabRow.implicitWidth + 16
                implicitHeight: 22
                radius: Globals.eyeCandyOff ? 0 : 5
                color: on ? Pal.surface1 : "transparent"
                Row {
                  id: tabRow
                  anchors.centerIn: parent
                  spacing: 6
                  Rectangle {
                    visible: modelData[0] === "receive"
                    anchors.verticalCenter: parent.verticalCenter
                    width: 5; height: 5; radius: 2.5
                    color: ["airdrop", "quickshare", "localsend"].some(n => ShareHub.visibility[n] !== "off") ? Pal.green : Pal.overlay0
                  }
                  Mono { text: modelData[0]; color: parent.parent.on ? Pal.subtext1 : Pal.overlay1 }
                  Mono { text: modelData[1]; color: parent.parent.on ? Pal.yellow : Pal.overlay0 }
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ShareHub.tab = parent.modelData[0] }
              }
            }
            TextButton { hPad: 4; onClicked: ShareHub.close(); Mono { text: "[×]"; color: Pal.overlay1 } }
          }

          // Loaded only while up, so tiles fade in again on the next open.
          Loader {
            Layout.fillWidth: true
            active: win.visible
            sourceComponent: ShareHub.tab === "receive" ? receiveTab : sendTab
          }
          Component { id: sendTab; SendTab { onMenuRequested: (tile) => win.openMenu(tile) } }
          Component { id: receiveTab; ReceiveTab {} }

          // Whatever a network needs that only you should decide on.
          Repeater {
            model: Share.prompts(ShareHub.fixes)
            Rectangle {
              id: fixRow
              required property var modelData
              required property int index
              Layout.fillWidth: true
              Layout.topMargin: 10
              implicitHeight: 30
              radius: Globals.eyeCandyOff ? 0 : 6
              color: fixArea.containsMouse ? Pal.track : "transparent"
              border.width: 1
              border.color: Pal.yellow
              Row {
                anchors.centerIn: parent
                spacing: 8
                // `c` takes the first; the others are a click away.
                Mono { visible: fixRow.index === 0; text: "c"; color: Pal.yellow }
                Mono { text: fixRow.modelData.label; textFormat: Text.PlainText }
                Mono { visible: text !== ""; text: fixRow.modelData.note ? "· " + fixRow.modelData.note : ""; color: Pal.overlay1 }
              }
              MouseArea {
                id: fixArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: win.applyFix(fixRow.modelData)
              }
            }
          }
        }
      }

      ViaMenu {
        id: menu
        property real anchorY: 0
        visible: win.menuFor !== ""
        dev: win.menuFor ? ShareHub.device(win.menuFor) : null
        y: anchorY + height > dialog.height - 8 ? anchorY - height - 80 : anchorY
        onPicked: win.closeMenu()
      }
    }
  }
  }
}
