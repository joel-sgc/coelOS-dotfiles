import QtQuick
import "../widgets"
import "Files.js" as F

// The grid view: thumbnails for pictures, videos and PDFs (made by the helper
// as tiles appear), icons for the rest.
Item {
  id: pane
  required property var browser
  required property var bp
  signal touched()

  readonly property int tile: bp.compact ? 124 : 150
  readonly property int picture: Math.round((tile - 16) * 0.7)

  function sync(keepScroll) {
    const y = view.contentY;
    view.model = browser.shown;
    view.forceLayout();
    if (keepScroll) view.contentY = Math.max(view.originY, Math.min(y, view.originY + view.contentHeight - view.height));
    else if (browser.current >= 0) view.positionViewAtIndex(browser.current, GridView.Contain);
  }
  function showCurrent() {
    Qt.callLater(() => {
      if (browser.current >= 0 && browser.current < view.count) view.positionViewAtIndex(browser.current, GridView.Contain);
    });
  }
  Component.onCompleted: sync(false)

  Connections {
    target: pane.browser
    function onListed(keepScroll) { pane.sync(keepScroll); }
    // After the click that caused it has been handled: scrolling now moves the content
    // under the pointer before the empty-space handler (a parent of the tile) looks at it.
    function onReveal() { pane.showCurrent(); }
    function onCurrentChanged() {
      Qt.callLater(() => {
        if (pane.browser.current >= 0 && pane.browser.current < view.count) view.positionViewAtIndex(pane.browser.current, GridView.Contain);
      });
    }
  }

  GridView {
    id: view
    acceptedButtons: Qt.NoButton   // a mouse drag selects; the wheel and touchpad still scroll
    anchors { fill: parent; leftMargin: 12; topMargin: 14 }
    clip: true
    reuseItems: true
    boundsBehavior: Flickable.StopAtBounds
    cellWidth: pane.tile + 12
    cellHeight: pane.picture + 68
    // how far up and down move
    readonly property int perRow: Math.max(1, Math.floor(width / cellWidth))
    onPerRowChanged: pane.browser.perRow = perRow
    Component.onCompleted: pane.browser.perRow = perRow

    delegate: Item {
      id: cell
      required property var modelData
      required property int index
      readonly property bool on: index === pane.browser.current
      readonly property var look: F.kind(modelData)
      readonly property string kind: F.kindName(modelData)
      readonly property string mark: { pane.browser.repo; return pane.browser.mark(modelData); }
      readonly property bool marked: pane.browser.marked.hasOwnProperty(modelData.uri)
      readonly property bool cut: pane.browser.clip !== null && pane.browser.clip.mode === "cut" && pane.browser.clipSet.hasOwnProperty(modelData.uri)
      readonly property bool renaming: pane.browser.renaming !== "" && F.sameFolder(pane.browser.renaming, modelData.uri)
      opacity: cut ? 0.45 : 1
      readonly property string thumb: { pane.browser.thumbRevision; return pane.browser.thumbs[modelData.uri] || ""; }
      width: view.cellWidth
      height: view.cellHeight

      onModelDataChanged: pane.browser.wantThumb(modelData)
      Component.onCompleted: pane.browser.wantThumb(modelData)

      Rectangle {
        width: pane.tile
        height: parent.height - 12
        radius: 9
        color: cell.on ? Pal.track : cell.marked ? Qt.alpha(Pal.blue, 0.12) : handle.hovered ? Pal.surface1 : "transparent"
        border { width: cell.on ? 1 : 0; color: Qt.alpha(Pal.blue, 0.53) }

        Image {
          id: image
          x: 8; y: 8
          width: pane.tile - 16
          height: pane.picture
          source: cell.thumb
          asynchronous: true
          cache: false          // a changed file gets a new picture under the same name
          fillMode: Image.PreserveAspectFit
          opacity: status === Image.Ready ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 120 } }
          PhIcon {
            visible: cell.kind === "vid" && image.status === Image.Ready
            anchors.centerIn: parent
            name: "play-circle"
            fill: true
            font.pixelSize: 26
            opacity: 0.8
          }
        }
        PhIcon {
          visible: image.status !== Image.Ready
          anchors.centerIn: image
          name: cell.look.icon
          fill: cell.modelData.dir
          color: Pal[cell.look.color]
          font.pixelSize: 50
        }
        PhIcon {
          visible: cell.marked
          anchors { left: parent.left; top: parent.top; leftMargin: 10; topMargin: 8 }
          name: "check-square"
          fill: true
          font.pixelSize: 16
          color: Pal.blue
        }
        Loader {
          active: cell.renaming
          x: 4
          y: pane.picture + 12
          width: pane.tile - 8
          sourceComponent: RenameField { browser: pane.browser; original: cell.modelData.name; size: 12 }
        }
        Mono {
          visible: !cell.renaming
          x: 8
          y: pane.picture + 14
          width: pane.tile - 16
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WrapAnywhere
          maximumLineCount: 2
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: cell.modelData.name.replace(/[\r\n\t]/g, " ")
          color: cell.on ? Pal.subtext1 : Pal.subtext0
        }
        Mono {
          visible: cell.mark !== ""
          anchors { right: parent.right; top: parent.top; rightMargin: 10; topMargin: 8 }
          text: cell.mark
          font.pixelSize: 12
          color: cell.mark ? Pal[F.GIT[cell.mark][0]] : Pal.overlay1
        }
        FileHandle {
          id: handle
          browser: pane.browser
          entry: cell.modelData
          index: cell.index
          onTouched: pane.touched()
        }
      }
    }
  }

  // Empty space is anything that isn't a tile: past the last one, and the gaps between them
  // (a cell is the tile plus the gap to its right and below). The point is in the view's content.
  function emptyAt(x, y) {
    const i = view.indexAt(x, y);
    if (i < 0) return true;
    const cell = view.itemAtIndex(i);
    return !!cell && (x - cell.x >= pane.tile || y - cell.y >= cell.height - 12);
  }

  // the strips between the view and the pane's edges are empty space too
  component Margin: Item {
    TapHandler {
      acceptedModifiers: Qt.NoModifier
      onTapped: { pane.touched(); pane.browser.deselect(); }
    }
  }
  Margin { anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: view.anchors.leftMargin }
  Margin { anchors { left: parent.left; right: parent.right; top: parent.top } height: view.anchors.topMargin }

  RubberBand {
    browser: pane.browser
    view: view
    layout: ({ perRow: view.perRow, cellWidth: view.cellWidth, cellHeight: view.cellHeight, width: pane.tile, height: view.cellHeight - 12 })
  }

  // A click on empty space: nothing selected. Clicks on an item belong to the item.
  TapHandler {
    parent: view
    acceptedModifiers: Qt.NoModifier
    // The point is in the list's scrolled content, so it goes to indexAt as it is.
    property bool onEmpty: false
    onPressedChanged: if (pressed) {
      onEmpty = pane.emptyAt(point.position.x, point.position.y);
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
    onPressedChanged: if (pressed) onEmpty = pane.emptyAt(point.position.x, point.position.y)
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
