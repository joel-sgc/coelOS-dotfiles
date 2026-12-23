import QtQuick
import "../widgets"
import "Files.js" as F

// The list view: sortable headings and one row per entry. `bare` is the middle
// column of the columns view: names only.
Item {
  id: pane
  required property var browser
  required property var bp
  property bool bare: false
  signal touched()

  // [key, heading, width, right-aligned]
  // git has a column when there is room; otherwise its letter sits by the name
  readonly property bool gitColumn: !bare && !bp.compact && browser.repo !== null
  readonly property var columns: bare ? [] : [["git", "git", 40, false], ["size", "size", 90, true], ["modified", "modified", 120, false], ["kind", "kind", 100, false]]
    .filter(c => !(c[0] === "git" && !gitColumn) && !(c[0] === "kind" && !bp.wide) && !(c[0] === "modified" && bp.tiny))
  readonly property real columnsWidth: columns.reduce((a, c) => a + c[2] + 12, 0)
  property var today: new Date()

  function sync(keepScroll) {
    const y = view.contentY;
    today = new Date();
    view.model = browser.shown;
    view.forceLayout();
    if (keepScroll) view.contentY = Math.max(view.originY, Math.min(y, view.originY + view.contentHeight - view.height));
    else if (browser.current >= 0) view.positionViewAtIndex(browser.current, ListView.Contain);
  }
  function showCurrent() {
    Qt.callLater(() => {
      if (browser.current >= 0 && browser.current < view.count) view.positionViewAtIndex(browser.current, ListView.Contain);
    });
  }
  Component.onCompleted: sync(false)

  Connections {
    target: pane.browser
    function onListed(keepScroll) { pane.sync(keepScroll); }
    // After the click that caused it has been handled: scrolling now moves the content
    // under the pointer before the empty-space handler (a parent of the row) looks at it.
    function onReveal() { pane.showCurrent(); }
    function onCurrentChanged() {
      Qt.callLater(() => {
        if (pane.browser.current >= 0 && pane.browser.current < view.count) view.positionViewAtIndex(pane.browser.current, ListView.Contain);
      });
    }
  }

  // ---- headings ----
  Item {
    id: headings
    anchors { left: parent.left; right: parent.right; top: parent.top }
    visible: !pane.bare
    height: pane.bare ? 0 : 32

    component Heading: Mono {
      id: heading
      property string key
      property string name
      readonly property bool sortable: F.SORTS.indexOf(key) >= 0
      readonly property bool on: pane.browser.sortKey === key
      text: name + (on ? (pane.browser.sortDir > 0 ? " ↑" : " ↓") : "")
      color: on ? Pal.subtext1 : Pal.overlay1
      verticalAlignment: Text.AlignVCenter
      // Clickable around the words, not the whole column. "size" and "modified"
      // meet in a 12 px gap, so they share it.
      MouseArea {
        readonly property int before: heading.key === "modified" ? 6 : 14
        readonly property int after: heading.key === "size" ? 6 : 14
        x: (heading.horizontalAlignment === Text.AlignRight ? heading.width - heading.contentWidth : 0) - before
        width: heading.contentWidth + before + after
        height: heading.height
        enabled: heading.sortable
        cursorShape: Qt.PointingHandCursor
        onClicked: { pane.touched(); pane.browser.sortBy(heading.key); }
      }
    }

    Heading { x: 46; height: parent.height; key: "name"; name: "name" }
    Row {
      anchors { right: parent.right; rightMargin: 22 }
      height: parent.height
      spacing: 12
      Repeater {
        model: pane.columns
        Heading {
          required property var modelData
          width: modelData[2]
          height: parent.height
          horizontalAlignment: modelData[3] ? Text.AlignRight : Text.AlignLeft
          key: modelData[0]
          name: modelData[1]
        }
      }
    }
    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Pal.surface1 }
  }

  ListView {
    id: view
    acceptedButtons: Qt.NoButton   // a mouse drag selects; the wheel and touchpad still scroll
    anchors { left: parent.left; right: parent.right; top: headings.bottom; bottom: parent.bottom; topMargin: 4 }
    clip: true
    reuseItems: true
    boundsBehavior: Flickable.StopAtBounds

    delegate: Item {
      id: row
      required property var modelData
      required property int index
      readonly property bool on: index === pane.browser.current
      readonly property var look: F.kind(modelData)
      readonly property string mark: { pane.browser.repo; return pane.browser.mark(modelData); }
      readonly property bool marked: pane.browser.marked.hasOwnProperty(modelData.uri)
      readonly property bool cut: pane.browser.clip !== null && pane.browser.clip.mode === "cut" && pane.browser.clipSet.hasOwnProperty(modelData.uri)
      readonly property bool renaming: pane.browser.renaming !== "" && F.sameFolder(pane.browser.renaming, modelData.uri)
      opacity: cut ? 0.45 : 1
      width: view.width
      height: 30

      Rectangle {
        anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
        radius: 6
        color: row.on ? Pal.track : row.marked ? Qt.alpha(Pal.blue, 0.12) : handle.hovered ? Pal.surface1 : "transparent"
        Rectangle { visible: row.on; width: 2; height: parent.height - 8; anchors.verticalCenter: parent.verticalCenter; color: Pal.blue }
      }
      PhIcon {
        x: 18
        anchors.verticalCenter: parent.verticalCenter
        name: row.marked ? "check-square" : row.look.icon
        fill: row.marked || row.modelData.dir
        color: row.marked ? Pal.blue : Pal[row.look.color]
      }
      Loader {
        active: row.renaming
        x: 42
        width: row.width - 42 - (pane.bare ? 30 : pane.columnsWidth + 22)
        anchors.verticalCenter: parent.verticalCenter
        sourceComponent: RenameField { browser: pane.browser; original: row.modelData.name }
      }
      Mono {
        id: nameText
        visible: !row.renaming
        x: 46
        width: row.width - 46 - (pane.bare ? 30 : pane.columnsWidth + 22)
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideMiddle
        textFormat: Text.PlainText
        text: row.modelData.name.replace(/[\r\n\t]/g, " ") + (row.modelData.link ? "  →" : "")
        font.pixelSize: 13
        color: row.on || row.marked ? Pal.subtext1 : Pal.subtext0
      }
      Row {
        anchors { right: parent.right; rightMargin: 22; verticalCenter: parent.verticalCenter }
        spacing: 12
        Repeater {
          model: pane.columns
          Mono {
            required property var modelData
            width: modelData[2]
            horizontalAlignment: modelData[3] ? Text.AlignRight : Text.AlignLeft
            elide: Text.ElideRight
            color: modelData[0] === "git" && row.mark ? Pal[F.GIT[row.mark][0]] : Pal.overlay1
            text: modelData[0] === "git" ? row.mark : modelData[0] === "size" ? (row.modelData.dir ? "" : F.size(row.modelData.size))
              : modelData[0] === "modified" ? F.date(row.modelData.mtime, pane.today) : row.look.label
          }
        }
      }
      // narrow or bare: the letter by the right edge
      Mono {
        visible: row.mark !== "" && !pane.gitColumn
        anchors { right: parent.right; rightMargin: pane.bare ? 30 : 24; verticalCenter: parent.verticalCenter }
        text: row.mark
        font.pixelSize: 12
        color: row.mark ? Pal[F.GIT[row.mark][0]] : Pal.overlay1
      }
      PhIcon {
        visible: pane.bare && row.modelData.dir
        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
        name: "caret-right"
        font.pixelSize: 11
        color: Pal.overlay0
      }
      FileHandle {
        id: handle
        browser: pane.browser
        entry: row.modelData
        index: row.index
        // only the icon and the name drag the file out, selected or not: a drag anywhere else
        // draws a box, so reaching for one can never move files by accident
        grip: Qt.rect(0, 0, 46 + Math.min(nameText.width, nameText.implicitWidth) + 8, row.height)
        onTouched: pane.touched()
      }
    }
  }

  RubberBand { browser: pane.browser; view: view; layout: ({ row: 30 }) }

  // A click on empty space: nothing selected. Clicks on an item belong to the item.
  TapHandler {
    parent: view
    acceptedModifiers: Qt.NoModifier
    // The point is in the list's scrolled content, so it goes to indexAt as it is.
    property bool onEmpty: false
    onPressedChanged: if (pressed) {
      onEmpty = view.indexAt(point.position.x, point.position.y) < 0;
    }
    onTapped: (point) => {
      if (onEmpty) {
        pane.touched();
        pane.browser.deselect();
      }
    }
  }

  // Right-click on empty space: the folder's own menu.
  TapHandler {
    parent: view
    acceptedButtons: Qt.RightButton
    property bool onEmpty: false
    onPressedChanged: if (pressed) onEmpty = view.indexAt(point.position.x, point.position.y) < 0
    onTapped: (point) => {
      if (onEmpty) {
        const at = view.contentItem.mapToItem(null, point.position.x, point.position.y);
        pane.browser.menuAsked(null, -1, at.x, at.y);
      }
    }
  }

  Blank { browser: pane.browser; anchors.centerIn: view; width: view.width - 32 }

  Scroller { view: view }
}
