import Quickshell
import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"
import "Files.js" as F

// The window: toolbar, sidebar, list and status bar, and every key. What
// collapses as it narrows is F.breakpoints (as drawn in the design).
FloatingWindow {
  id: win
  title: "Files ─ " + (browser.uri ? F.label(browser.uri, browser.home) : "")
  implicitWidth: 1200
  implicitHeight: 800
  color: Pal.card
  onVisibleChanged: if (!visible) Qt.quit()

  readonly property var bp: F.breakpoints(width)

  readonly property bool columns: browser.view === "columns"
  // Columns view: the preview is its last column. Otherwise the pane is on by
  // default only when there is room for it, and p overrides. It always takes its
  // own width (the files reflow beside it) and never covers anything.
  property bool looking: false     // quick look is open
  property var previewChoice: null
  readonly property bool previewOn: !bp.tiny && (columns || (previewChoice === null ? bp.wide : previewChoice))

  // for the Loader's components, where "browser" would mean their own property
  readonly property var files: browser

  Browser {
    id: browser
    previewing: win.previewOn || win.looking
    wantParent: win.columns && !win.bp.compact
    onSaid: (icon, text) => toast.show(icon, text)
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true

    property bool filtering: false
    property bool going: false      // after "g"

    Connections {
      target: browser
      function onUriChanged() { keys.filtering = false; keys.going = false; win.looking = false; }
    }

    readonly property bool grid: browser.view === "grid"
    // how far up / down moves
    readonly property int row: grid ? browser.perRow : 1
    function page() { return grid ? row * Math.max(1, Math.floor(body.height / 180)) : Math.max(1, Math.floor(body.height / 30) - 2); }

    Keys.onPressed: (e) => {
      e.accepted = true;
      const ctrl = e.modifiers & Qt.ControlModifier, alt = e.modifiers & Qt.AltModifier;
      if (e.modifiers & Qt.MetaModifier) { e.accepted = false; return; }
      if (ctrl) {
        if (e.key === Qt.Key_L) toolbar.editPath();
        else if (e.key === Qt.Key_W || e.key === Qt.Key_Q) Qt.quit();
        else if (e.key === Qt.Key_R) browser.reload();
        else e.accepted = false;
        return;
      }
      if (alt) {
        if (e.key === Qt.Key_Left) browser.goBack();
        else if (e.key === Qt.Key_Right) browser.goForward();
        else if (e.key === Qt.Key_Up) browser.up();
        else e.accepted = false;
        return;
      }

      // Quick look: the same keys move through the folder, behind it.
      if (looking) {
        if (e.key === Qt.Key_Escape || e.text === " " || e.text === "q") looking = false;
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { looking = false; browser.open(browser.item); }
        else if (e.key === Qt.Key_Right || e.key === Qt.Key_Down || e.text === "l" || e.text === "j") browser.select(browser.current + 1);
        else if (e.key === Qt.Key_Left || e.key === Qt.Key_Up || e.text === "h" || e.text === "k") browser.select(browser.current - 1);
        else e.accepted = false;
        return;
      }

      // These move in every mode.
      if (e.key === Qt.Key_Down) { browser.select(browser.current + row); return; }
      if (e.key === Qt.Key_Up) { browser.select(browser.current - row); return; }
      if (e.key === Qt.Key_PageDown) { browser.select(browser.current + page()); return; }
      if (e.key === Qt.Key_PageUp) { browser.select(browser.current - page()); return; }
      if (e.key === Qt.Key_Home) { browser.select(0); return; }
      if (e.key === Qt.Key_End) { browser.select(browser.shown.length - 1); return; }

      if (filtering) {
        if (e.key === Qt.Key_Escape) { filtering = false; browser.filter = ""; }
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) filtering = false;
        else if (e.key === Qt.Key_Backspace) browser.filter = browser.filter.slice(0, -1);
        else if (e.text >= " " && e.text !== "\u007f") browser.filter += e.text;
        else e.accepted = false;
        return;
      }

      if (going) {
        going = false;
        const to = { h: "~", d: "~/Downloads", n: "~/.nixos", p: "~/Pictures", D: "~/Documents" }[e.text];
        if (to) { browser.go(F.resolve(to, browser.uri, browser.home)); return; }
        if (e.key === Qt.Key_Shift) { going = true; return; }
      }

      // In the grid, left and right walk along the row.
      if (grid && (e.key === Qt.Key_Left || e.text === "h")) browser.select(browser.current - 1);
      else if (grid && (e.key === Qt.Key_Right || e.text === "l")) browser.select(browser.current + 1);
      else if (e.key === Qt.Key_Escape) browser.filter = "";
      else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Right || e.text === "l") browser.open(browser.item);
      else if (e.key === Qt.Key_Left || e.key === Qt.Key_Backspace || e.text === "h") browser.up();
      else if (e.text === "j") browser.select(browser.current + row);
      else if (e.text === "k") browser.select(browser.current - row);
      else if (e.text === "1") browser.view = "columns";
      else if (e.text === "2") browser.view = "list";
      else if (e.text === "3") browser.view = "grid";
      else if (e.text === " ") { if (browser.item) win.looking = true; }
      else if (e.text === "/") { browser.filter = ""; filtering = true; }
      else if (e.text === ".") browser.hidden = !browser.hidden;
      else if (e.text === "s") browser.cycleSort();
      else if (e.text === "g") going = true;
      else if (e.text === "t") browser.terminal();
      else if (e.text === "e") browser.edit(browser.item);
      else if (e.text === "p" && !win.columns) win.previewChoice = !win.previewOn;
      else if (e.text === "?") help.visible = !help.visible;
      else e.accepted = false;
    }

    Toolbar {
      id: toolbar
      anchors { left: parent.left; right: parent.right; top: parent.top }
      browser: browser
      compact: win.bp.compact
      previewButton: !win.bp.tiny && !win.columns
      previewOn: win.previewOn
      onPreviewToggled: { win.previewChoice = !win.previewOn; keys.forceActiveFocus(); }
      onDone: keys.forceActiveFocus()
    }

    Sidebar {
      id: sidebar
      anchors { left: parent.left; top: toolbar.bottom; bottom: status.top }
      width: rail ? 52 : F.width(browser.sidebarWidth, F.SIDEBAR, keys.width, 520)
      rail: win.bp.rail
      browser: browser
    }

    // ---- the files ----
    Item {
      id: body
      anchors { left: sidebar.right; right: parent.right; top: toolbar.bottom; bottom: status.top }
      anchors.rightMargin: win.previewOn ? preview.width : 0

      // columns view widths, of all that is right of the sidebar
      readonly property real room: keys.width - sidebar.width
      readonly property real parentWidth: win.columns && !win.bp.compact ? Math.round(room * 0.2) : 0
      readonly property real columnWidth: win.bp.tiny ? room : Math.round(room * (win.bp.compact ? 0.46 : win.bp.wide ? 0.28 : 0.33))

      ParentColumn {
        id: above
        visible: width > 0
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
        width: body.parentWidth
        browser: browser
        onTouched: keys.forceActiveFocus()
      }
      Loader {
        anchors { left: above.right; right: parent.right; top: parent.top; bottom: parent.bottom }
        sourceComponent: keys.grid ? gridView : listView
      }
      Component {
        id: listView
        FileList { browser: win.files; bp: win.bp; bare: win.columns; onTouched: keys.forceActiveFocus() }
      }
      Component {
        id: gridView
        FileGrid { browser: win.files; bp: win.bp; onTouched: keys.forceActiveFocus() }
      }
    }

    PreviewPane {
      id: preview
      visible: win.previewOn
      anchors { right: parent.right; top: toolbar.bottom; bottom: status.top }
      width: win.columns ? body.room - body.parentWidth - body.columnWidth : F.width(browser.previewWidth, F.PREVIEW, body.room, 320)
      browser: browser
      onTouched: keys.forceActiveFocus()
    }

    // ---- dividers: drag to resize, double-click for the usual width ----
    DividerHandle {
      visible: !win.bp.rail
      x: sidebar.width - width / 2
      anchors { top: toolbar.bottom; bottom: status.top }
      value: browser.sidebarWidth
      range: F.SIDEBAR
      room: keys.width - 520
      onMoved: v => browser.sidebarWidth = v
      onFinished: browser.saveState()
      onReset: { browser.sidebarWidth = F.SIDEBAR.fallback; browser.saveState(); }
    }
    DividerHandle {
      visible: win.previewOn && !win.columns
      x: preview.x - width / 2
      anchors { top: toolbar.bottom; bottom: status.top }
      grows: -1
      value: browser.previewWidth
      range: F.PREVIEW
      room: body.room - 320
      onMoved: v => browser.previewWidth = v
      onFinished: browser.saveState()
      onReset: { browser.previewWidth = F.PREVIEW.fallback; browser.saveState(); }
    }

    StatusBar {
      id: status
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      browser: browser
      compact: win.bp.compact
      going: keys.going
    }

    // ---- quick look ----
    Item {
      id: look
      anchors.fill: parent
      visible: opacity > 0
      opacity: win.looking ? 1 : 0
      z: 20
      Behavior on opacity { NumberAnimation { duration: win.looking ? 200 : 140 } }

      Rectangle { anchors.fill: parent; color: Qt.rgba(24 / 255, 26 / 255, 31 / 255, 0.62) }
      MouseArea { anchors.fill: parent; onClicked: win.looking = false }

      Rectangle {
        anchors.centerIn: parent
        width: Math.min(keys.width - 80, 980)
        height: Math.max(260, keys.height - 140)
        scale: win.looking ? 1 : 0.97
        Behavior on scale { NumberAnimation { duration: win.looking ? 200 : 140; easing.type: Easing.OutCubic } }
        radius: 16
        color: Pal.card
        border { width: 1; color: Pal.faint }
        MouseArea { anchors.fill: parent }   // clicks inside don't close it

        RowLayout {
          id: lookHead
          anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 18; rightMargin: 18; topMargin: 14 }
          spacing: 8
          Mono { text: "←"; color: Pal.muted }
          Mono { text: "quick look"; color: Pal.blue; font.weight: Font.Medium }
          Mono { text: "→"; color: Pal.muted }
          Mono { text: browser.current + 1 + " / " + browser.shown.length; color: Pal.muted }
          Item { Layout.fillWidth: true }
          Mono { text: "space or esc closes · ⏎ opens"; color: Pal.muted }
        }
        PreviewPane {
          anchors { left: parent.left; right: parent.right; top: lookHead.bottom; bottom: parent.bottom; topMargin: 2; bottomMargin: 4 }
          browser: browser
          edge: false
        }
      }
    }

    // ---- keys ----
    Rectangle {
      id: help
      visible: false
      anchors { right: parent.right; bottom: status.top; margins: 12 }
      width: helpColumn.width + 32
      height: helpColumn.height + 24
      radius: 16
      color: Pal.card
      border { width: 1; color: Pal.faint }
      Column {
        id: helpColumn
        x: 16; y: 12
        spacing: 4
        Repeater {
          model: [["j k", "down / up"], ["h l", "out / in"], ["⏎", "open"], ["space", "quick look (arrows move on)"], ["alt ← →", "back / forward"], ["1 2 3", "columns, list, grid"], ["p", "preview pane"],
            ["g h d n p D", "home, Downloads, .nixos, Pictures, Documents"], ["ctrl L", "type a path"], ["/", "filter"],
            [".", "hidden files"], ["s", "cycle sort"], ["t", "terminal here"], ["e", "edit in micro"],
            ["ctrl R", "read again"], ["ctrl W", "close"], ["?", "this list"]]
          Row {
            required property var modelData
            spacing: 12
            Mono { width: 90; text: parent.modelData[0]; color: Pal.yellow }
            Mono { text: parent.modelData[1] }
          }
        }
      }
    }

    // ---- toast ----
    Rectangle {
      id: toast
      function show(icon, text) {
        toastIcon.name = icon;
        toastText.text = text;
        up = true;
        toastTimer.restart();
      }
      property bool up: false
      visible: opacity > 0
      opacity: up ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 140 } }
      anchors { horizontalCenter: parent.horizontalCenter; bottom: status.top; bottomMargin: 18 }
      width: Math.min(toastRow.implicitWidth + 32, parent.width - 40)
      height: 38
      radius: 10
      color: Pal.card
      border { width: 1; color: Pal.faint }
      Row {
        id: toastRow
        x: 16
        anchors.verticalCenter: parent.verticalCenter
        spacing: 10
        PhIcon { id: toastIcon; name: "arrow-square-out"; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 14; color: Pal.blue }
        Mono {
          id: toastText
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, toast.parent.width - 96)
          elide: Text.ElideMiddle
          textFormat: Text.PlainText
        }
      }
      Timer { id: toastTimer; interval: 2600; onTriggered: toast.up = false }
    }
  }
}
