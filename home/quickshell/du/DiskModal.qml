import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// ===== DISK USAGE (modal, super+D) =====
// example/Disk Usage.dc.html. All state is services/DiskUsage's; a scan carries
// on in the pill once closed. ncdu's keys work, except that d asks to Trash and
// permanent delete is D behind a typed confirmation.
//   ipc call diskusage toggle|open|close|cleanup · scan <folder>
Scope {
  id: scope

  // See ShareModal.qml's own copy of this comment -- same lazy-create +
  // close-grace pattern, so DiskUsage's PanelWindow only exists while open.
  property bool alive: false
  function sync() {
    if (DiskUsage.open) { closeTimer.stop(); alive = true; }
    else closeTimer.restart();
  }
  Timer { id: closeTimer; interval: 180; onTriggered: scope.alive = false }
  Connections { target: DiskUsage; function onOpenChanged() { scope.sync(); } }
  Component.onCompleted: scope.sync()

  IpcHandler {
    target: "diskusage"
    function toggle(): void { DiskUsage.toggle(); }
    function open(): void { DiskUsage.openModal(); }
    function close(): void { DiskUsage.close(); }
    function scan(folder: string): void { DiskUsage.analyze(folder); }
    function cleanup(): void { DiskUsage.openModal(); DiskUsage.phase = "browse"; DiskUsage.setTab("cleanup"); }
  }

  LazyLoader {
    active: scope.alive

  PanelWindow {
    id: win
    readonly property bool candy: !Globals.eyeCandyOff
    // Out of the way of the Polkit dialog and the file chooser.
    readonly property bool shown: DiskUsage.open && !DiskUsage.picking && !Globals.polkitActive
    visible: shown || dialog.opacity > 0
    onShownChanged: if (shown) focusKeys()
    // First open after being lazily (re)created: the Connections below only
    // fires on a *change* of DiskUsage.open, which it already missed (open
    // was true before this window existed to hear it).
    Component.onCompleted: {
      const m = Hyprland.focusedMonitor;
      win.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
      win.focusKeys();
    }

    function focusKeys() {
      if (DiskUsage.phase === "pick" && DiskUsage.custom) pickView.focusField();
      else keys.forceActiveFocus();
    }

    Connections {
      target: DiskUsage
      function onOpenChanged() {
        if (!DiskUsage.open) return;
        const m = Hyprland.focusedMonitor;
        win.screen = Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
        win.focusKeys();
      }
      function onCustomChanged() { Qt.callLater(win.focusKeys); }
      function onPhaseChanged() { Qt.callLater(win.focusKeys); }
    }

    anchors { top: true; bottom: true; left: true; right: true }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    WlrLayershell.namespace: "coel-diskusage"

    Item {
      id: keys
      anchors.fill: parent
      focus: true

      // -> handled
      function overlayKey(e) {
        const kind = DiskUsage.overlay;
        const enter = e.key === Qt.Key_Return || e.key === Qt.Key_Enter;
        if (e.key === Qt.Key_Escape) DiskUsage.overlay = "";
        else if (kind === "delete") {
          if (enter) DiskUsage.remove();
          else if (e.key === Qt.Key_Backspace) DiskUsage.typed = DiskUsage.typed.slice(0, -1);
          else if (e.text.length === 1 && e.text >= " ") DiskUsage.typed += e.text;
        } else if (kind === "trash") {
          if (enter && !e.isAutoRepeat) DiskUsage.remove();
          else if (e.text === " ") DiskUsage.emptyAfter = !DiskUsage.emptyAfter;
          else if (e.text === "q") DiskUsage.overlay = "";
        } else if (kind === "clean") {
          if (enter && !e.isAutoRepeat) DiskUsage.confirmClean();
          else if (e.text === "q") DiskUsage.overlay = "";
        } else if (enter || e.text === "q") DiskUsage.overlay = "";
        return true;
      }

      function pickKey(e) {
        const cards = DiskUsage.targets.length + 1;
        const n = parseInt(e.text);
        if (n >= 1 && n <= cards) DiskUsage.pick = n - 1;
        else if (e.key === Qt.Key_Right || e.text === "l" || e.key === Qt.Key_Tab) DiskUsage.pick = (DiskUsage.pick + 1) % cards;
        else if (e.key === Qt.Key_Left || e.text === "h" || e.key === Qt.Key_Backtab) DiskUsage.pick = (DiskUsage.pick + cards - 1) % cards;
        else if (e.key === Qt.Key_Down || e.text === "j") DiskUsage.pick = Math.min(cards - 1, DiskUsage.pick + 3);
        else if (e.key === Qt.Key_Up || e.text === "k") DiskUsage.pick = Math.max(0, DiskUsage.pick - 3);
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) DiskUsage.pickTarget(DiskUsage.pick);
        else if (e.text === "o") DiskUsage.openLast();
        else if (e.key === Qt.Key_Escape || e.text === "q") DiskUsage.close();
        else return false;
        return true;
      }

      function browseKey(e) {
        if (e.text === "1") DiskUsage.setTab("browse");
        else if (e.text === "2") DiskUsage.setTab("cleanup");
        else if (e.key === Qt.Key_Escape || e.text === "q") DiskUsage.close();
        else if (DiskUsage.tab === "cleanup") {
          const last = DiskUsage.cleanRows.length - 1;
          if (e.text === "j" || e.key === Qt.Key_Down) DiskUsage.cleanSel = Math.max(0, Math.min(last, DiskUsage.cleanSel + 1));
          else if (e.text === "k" || e.key === Qt.Key_Up) DiskUsage.cleanSel = Math.max(0, DiskUsage.cleanSel - 1);
          else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && !e.isAutoRepeat) DiskUsage.runClean(DiskUsage.cleanRows[DiskUsage.cleanSel]);
          else return false;
        }
        else if (e.text === "j" || e.key === Qt.Key_Down) DiskUsage.step(1);
        else if (e.text === "k" || e.key === Qt.Key_Up) DiskUsage.step(-1);
        else if (e.key === Qt.Key_PageDown) DiskUsage.step(15);
        else if (e.key === Qt.Key_PageUp) DiskUsage.step(-15);
        else if (e.key === Qt.Key_Home) DiskUsage.step(-100000);
        else if (e.key === Qt.Key_End) DiskUsage.step(100000);
        else if (e.text === "l" || e.key === Qt.Key_Right || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) DiskUsage.enter();
        else if (e.text === "h" || e.text === "<" || e.key === Qt.Key_Left || e.key === Qt.Key_Backspace) DiskUsage.goUp();
        // Not on key repeat: a held key must not queue up removals.
        else if (e.text === "d") { if (!e.isAutoRepeat) DiskUsage.askRemove(false); }
        else if (e.text === "D") { if (!e.isAutoRepeat) DiskUsage.askRemove(true); }
        else if (e.text === " ") DiskUsage.toggleMark();
        else if (e.text === "s") DiskUsage.setSort("size");
        else if (e.text === "n") DiskUsage.setSort("name");
        else if (e.text === "C") DiskUsage.setSort("items");
        else if (e.text === "a") DiskUsage.toggleApparent();
        else if (e.text === "i") DiskUsage.showInfo();
        else if (e.text === "o") DiskUsage.openInFiles();
        else if (e.text === "b") DiskUsage.openShell();
        else if (e.text === "r") DiskUsage.rescan();
        else return false;
        return true;
      }

      Keys.onPressed: (e) => {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return;
        if (DiskUsage.overlay) e.accepted = overlayKey(e);
        else if (DiskUsage.phase === "pick") e.accepted = pickKey(e);
        else if (DiskUsage.phase === "scan") {
          if (e.key === Qt.Key_Escape || e.text === "q") { DiskUsage.close(); e.accepted = true; }
        } else e.accepted = browseKey(e);
      }

      // ---- scrim ----
      Rectangle {
        anchors.fill: parent
        color: Qt.alpha(Pal.scrim, 0.45)
        opacity: dialog.opacity
        MouseArea { anchors.fill: parent; onClicked: DiskUsage.close() }
      }

      // ---- dialog ----
      Rectangle {
        id: dialog
        width: Math.min(DiskUsage.phase === "browse" ? 1400 : 1100, win.width - 48)
        height: Math.min(DiskUsage.phase === "pick" ? (DiskUsage.custom ? 540 : 470) : DiskUsage.phase === "scan" ? 540 : 900, win.height - 64)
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

        MouseArea { anchors.fill: parent; onClicked: win.focusKeys() }

        ColumnLayout {
          anchors { fill: parent; topMargin: 6; bottomMargin: 12; leftMargin: 16; rightMargin: 16 }
          spacing: 6

          RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            spacing: 8
            Row {
              spacing: 8
              PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "chart-pie-slice"; color: Pal.blue; font.pixelSize: 16 }
              Mono { anchors.verticalCenter: parent.verticalCenter; text: "disk usage"; color: Pal.blue; font.weight: Font.Medium }
              TapHandler { onTapped: DiskUsage.showPicker() }
            }
            Mono {
              textFormat: Text.PlainText
              color: Pal.overlay1
              text: "─ " + (DiskUsage.phase === "pick" ? (DiskUsage.custom ? "a folder" : "what to scan")
                : DiskUsage.phase === "scan" ? D.tilde(DiskUsage.scanPath, DiskUsage.home)
                : DiskUsage.tab === "cleanup" ? "where space can come back"
                : DiskUsage.summary ? D.tilde(DiskUsage.summary.root, DiskUsage.home) : "reading…") + " ─"
            }
            Item { Layout.fillWidth: true }
            Repeater {
              model: DiskUsage.phase === "browse" ? [["browse", "1"], ["cleanup", "2"]] : []
              Rectangle {
                id: tabChip
                required property var modelData
                readonly property bool on: DiskUsage.tab === modelData[0]
                implicitWidth: tabRow.implicitWidth + 18
                implicitHeight: 24
                radius: Globals.eyeCandyOff ? 0 : 5
                color: on ? Pal.surface1 : "transparent"
                Row {
                  id: tabRow
                  anchors.centerIn: parent
                  spacing: 6
                  Mono { text: tabChip.modelData[0]; color: tabChip.on ? Pal.subtext1 : Pal.overlay1 }
                  Mono { text: tabChip.modelData[1]; color: tabChip.on ? Pal.yellow : Pal.surface2 }
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: DiskUsage.setTab(tabChip.modelData[0]) }
              }
            }
            Mono {
              text: "[×]"
              color: Pal.overlay1
              MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: DiskUsage.close() }
            }
          }

          PickView { id: pickView; visible: DiskUsage.phase === "pick"; Layout.fillWidth: true; Layout.fillHeight: true }
          ScanView { visible: DiskUsage.phase === "scan"; Layout.fillWidth: true; Layout.fillHeight: true }
          BrowseView { visible: DiskUsage.phase === "browse" && DiskUsage.tab === "browse"; Layout.fillWidth: true; Layout.fillHeight: true }
          CleanupView { visible: DiskUsage.phase === "browse" && DiskUsage.tab === "cleanup"; Layout.fillWidth: true; Layout.fillHeight: true }
        }

        Overlays { anchors.fill: parent; radius: dialog.radius }

        // ---- toast ----
        Rectangle {
          visible: !!DiskUsage.toast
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
            PhIcon { name: DiskUsage.toast ? DiskUsage.toast.icon : "info"; color: DiskUsage.toast ? Pal[DiskUsage.toast.color] : Pal.subtext1; font.pixelSize: 14 }
            Mono { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: DiskUsage.toast ? DiskUsage.toast.text : "" }
          }
        }
      }
    }
  }
  }
}
