import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Lan.js" as L

// ===== NETWORK MAP (modal, super+shift+N) =====
// example/Network Scan.dc.html. State is services/NetScan's; the scan and the
// names are modules/lan's coel-lan.
//   ipc call netscan toggle|open|close|scan
Scope {
  id: scope

  // See ShareModal.qml's own copy of this comment -- same lazy-create +
  // close-grace pattern, so NetScan's PanelWindow only exists while open.
  property bool alive: false
  function sync() {
    if (NetScan.open) { closeTimer.stop(); alive = true; }
    else closeTimer.restart();
  }
  Timer { id: closeTimer; interval: 180; onTriggered: scope.alive = false }
  Connections { target: NetScan; function onOpenChanged() { scope.sync(); } }
  Component.onCompleted: scope.sync()

  IpcHandler {
    target: "netscan"
    function toggle(): void { NetScan.toggle(); }
    function open(): void { NetScan.openModal(); }
    function close(): void { NetScan.close(); }
    function scan(): void { NetScan.scan(); }
  }

  LazyLoader {
    active: scope.alive

  PanelWindow {
    id: win
    readonly property bool candy: !Globals.eyeCandyOff
    // Out of the way of the Polkit dialog.
    readonly property bool shown: NetScan.open && !Globals.polkitActive
    visible: shown || dialog.opacity > 0
    onShownChanged: if (shown) keys.forceActiveFocus()
    // First open after being lazily (re)created: the Connections below only
    // fires on a *change* of NetScan.open, which it already missed.
    Component.onCompleted: {
      const m = Hyprland.focusedMonitor;
      win.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
      keys.forceActiveFocus();
    }

    Connections {
      target: NetScan
      function onOpenChanged() {
        if (!NetScan.open) return;
        const m = Hyprland.focusedMonitor;
        win.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
        keys.forceActiveFocus();
      }
    }

    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "coel-netscan"

    Item {
      id: keys
      anchors.fill: parent
      focus: true

      function typeInto(e, field, max) {
        if (e.key === Qt.Key_Backspace) NetScan[field] = NetScan[field].slice(0, -1);
        else if (e.text.length === 1 && e.text >= " " && NetScan[field].length < max) NetScan[field] += e.text;
      }

      function nameKey(e) {
        if (e.key === Qt.Key_Escape) NetScan.naming = false;
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) NetScan.saveName();
        else typeInto(e, "draft", 24);
        return true;
      }

      function filterKey(e) {
        if (e.key === Qt.Key_Escape) { NetScan.filtering = false; NetScan.filter = ""; }
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
          NetScan.filtering = false;
          if (NetScan.shown.length) NetScan.sel = NetScan.shown[0].mac;
        } else typeInto(e, "filter", 40);
        return true;
      }

      function guardKey(e) {
        const enter = e.key === Qt.Key_Return || e.key === Qt.Key_Enter;
        if (e.key === Qt.Key_Escape) { if (NetScan.guardAsk) NetScan.guardAsk = false; else NetScan.close(); }
        else if (enter && !e.isAutoRepeat) { if (NetScan.guardAsk) NetScan.scanOnce(); else NetScan.guardAsk = true; }
        else if (e.text === "t") NetScan.trust();
        else return false;
        return true;
      }

      function mapKey(e) {
        if (e.text === "j" || e.text === "l" || e.key === Qt.Key_Down || e.key === Qt.Key_Right) NetScan.move(1);
        else if (e.text === "k" || e.text === "h" || e.key === Qt.Key_Up || e.key === Qt.Key_Left) NetScan.move(-1);
        else if (e.text === "c") NetScan.copyIp();
        else if (e.text === "m") NetScan.copyMac();
        else if (e.text === "n") NetScan.startName();
        else if (e.text === "w") NetScan.wake();
        else if (e.text === "x") NetScan.forget();
        else if (e.text === "r") NetScan.scan();
        else if (e.text === "/") NetScan.filtering = true;
        else if (e.key === Qt.Key_Escape) { if (NetScan.filter) NetScan.filter = ""; else NetScan.close(); }
        else if (e.text === "q") NetScan.close();
        else return false;
        return true;
      }

      Keys.onPressed: (e) => {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        if (NetScan.naming) e.accepted = nameKey(e);
        else if (NetScan.filtering) e.accepted = filterKey(e);
        else if (NetScan.mode === "guard") e.accepted = guardKey(e);
        else if (NetScan.mode === "offline") { if (e.key === Qt.Key_Escape || e.text === "q") { NetScan.close(); e.accepted = true; } }
        else e.accepted = mapKey(e);
      }

      Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Pal.scrim, 0.45)
        opacity: dialog.opacity
        MouseArea { anchors.fill: parent; onClicked: NetScan.close() }
      }

      Rectangle {
        id: dialog
        width: Math.min(1400, win.width - 48)
        height: Math.min(900, win.height - 64)
        x: Math.round((win.width - width) / 2)
        y: Math.max(48, Math.round((win.height - height) / 2))
        radius: Globals.eyeCandyOff ? 0 : 16
        color: Pal.base
        border.width: 1
        border.color: Pal.surface2
        clip: true

        opacity: win.shown ? 1 : 0
        scale: win.shown || !win.candy ? 1 : 0.97
        Behavior on opacity { enabled: win.candy; NumberAnimation { duration: win.shown ? 220 : 160; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? [0.2, 0, 0, 1, 1, 1] : [0.4, 0, 1, 1, 1, 1] } }
        Behavior on scale { enabled: win.candy; NumberAnimation { duration: win.shown ? 220 : 160; easing.type: Easing.BezierSpline; easing.bezierCurve: win.shown ? [0.2, 0, 0, 1, 1, 1] : [0.4, 0, 1, 1, 1, 1] } }

        MouseArea { anchors.fill: parent; onClicked: keys.forceActiveFocus() }

        ColumnLayout {
          anchors { fill: parent; topMargin: 6; bottomMargin: 12; leftMargin: 16; rightMargin: 16 }
          spacing: 6

          RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            spacing: 8
            PhIcon { name: "graph"; color: Pal.blue; font.pixelSize: 16 }
            Mono { text: "network"; color: Pal.blue; font.weight: Font.Medium }
            Mono {
              textFormat: Text.PlainText
              color: Pal.overlay1
              text: "─ " + (NetScan.mode === "offline" ? "not connected"
                : NetScan.mode === "guard" ? NetScan.net.name + " · " + NetScan.net.iface
                : NetScan.net.name + " · " + NetScan.net.iface + " · " + NetScan.net.cidr) + " ─"
            }
            Row {
              visible: NetScan.mode === "map"
              spacing: 6
              PhIcon {
                visible: NetScan.scanning
                anchors.verticalCenter: parent.verticalCenter
                name: "circle-notch"
                color: Pal.blue
                font.pixelSize: 11
                RotationAnimation on rotation { running: NetScan.scanning && win.candy; from: 0; to: 360; duration: 1100; loops: Animation.Infinite }
              }
              Mono {
                color: NetScan.scanning ? Pal.blue : Pal.overlay1
                text: NetScan.scanning ? "arp-scan · " + Math.round(NetScan.arm / 360 * (NetScan.net ? NetScan.net.size : 254)) + " / " + (NetScan.net ? NetScan.net.size : 254)
                  : NetScan.upCount + " up" + (NetScan.newCount ? " · " : "") + (NetScan.newCount ? NetScan.newCount + " new" : "") + " · " + L.ago(NetScan.scanned, NetScan.now)
              }
            }
            Item { Layout.fillWidth: true }
            Row {
              visible: NetScan.mode === "map"
              Mono { text: "["; color: Pal.subtext1 }
              Mono { text: "r"; color: Pal.yellow }
              Mono { text: "]escan"; color: Pal.subtext1 }
              TapHandler { onTapped: NetScan.scan() }
            }
            Mono {
              text: "[×]"
              color: Pal.overlay1
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: NetScan.close() }
            }
          }

          RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.topMargin: 6
            spacing: 18

            Item {
              Layout.preferredWidth: 940
              Layout.fillHeight: true
              NetMap { visible: NetScan.mode === "map"; anchors.top: parent.top }
              GuardView { visible: NetScan.mode !== "map"; width: 940; height: 800 }
            }

            ColumnLayout {
              Layout.fillWidth: true
              Layout.fillHeight: true
              Layout.topMargin: -12
              spacing: 12
              DeviceCard { visible: NetScan.mode === "map" && !!NetScan.current; Layout.fillWidth: true; Layout.topMargin: 12 }
              DeviceList { visible: NetScan.mode === "map"; Layout.fillWidth: true }
              Box {
                visible: NetScan.mode === "guard"
                Layout.fillWidth: true
                Layout.topMargin: 12
                legend: "known without asking"
                legendColor: Pal.peach
                padSide: 6
                padBottom: 8
                Repeater {
                  model: NetScan.net ? NetScan.net.known : []
                  Mono {
                    required property var modelData
                    Layout.preferredHeight: 24
                    leftPadding: 8
                    verticalAlignment: Text.AlignVCenter
                    textFormat: Text.PlainText
                    text: modelData.ip + (NetScan.net && modelData.ip === NetScan.net.gw ? " · gateway" : " · " + modelData.mac)
                  }
                }
              }
              Item { Layout.fillHeight: true }
            }
          }

          Hints {
            Layout.fillWidth: true
            items: NetScan.naming ? [["type", "a name"], ["⏎", "save"], ["esc", "cancel"]]
              : NetScan.filtering ? [["type", "name, address, vendor or mac"], ["⏎", "keep"], ["esc", "clear"]]
              : NetScan.mode === "guard" ? [["⏎", "scan anyway"], ["t", "this is my network"], ["esc", "close"]]
              : NetScan.mode === "offline" ? [["esc", "close"]]
              : [["j k", "device"], ["c", "copy ip"], ["m", "copy mac"], ["n", "name"], ["w", "wake"], ["x", "forget"], ["r", "rescan"], ["/", "filter"], ["esc", "close"]]
          }
        }

        Rectangle {
          visible: !!NetScan.toast
          anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: 58 }
          width: Math.min(toastRow.implicitWidth + 32, parent.width - 40)
          height: 34
          radius: Globals.eyeCandyOff ? 0 : 10
          color: Pal.base
          border.width: 1
          border.color: Pal.surface2
          RowLayout {
            id: toastRow
            anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
            spacing: 10
            PhIcon { name: NetScan.toast ? NetScan.toast.icon : "info"; color: NetScan.toast ? Pal[NetScan.toast.color] : Pal.subtext1; font.pixelSize: 14 }
            Mono { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: NetScan.toast ? NetScan.toast.text : "" }
          }
        }
      }
    }
  }
  }
}
