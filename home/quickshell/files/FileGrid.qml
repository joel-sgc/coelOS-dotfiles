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
  Component.onCompleted: sync(false)

  Connections {
    target: pane.browser
    function onListed(keepScroll) { pane.sync(keepScroll); }
    function onCurrentChanged() {
      if (pane.browser.current >= 0 && pane.browser.current < view.count) view.positionViewAtIndex(pane.browser.current, GridView.Contain);
    }
  }

  GridView {
    id: view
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
      readonly property string thumb: { pane.browser.thumbRevision; return pane.browser.thumbs[modelData.uri] || ""; }
      width: view.cellWidth
      height: view.cellHeight

      onModelDataChanged: pane.browser.wantThumb(modelData)
      Component.onCompleted: pane.browser.wantThumb(modelData)

      Rectangle {
        width: pane.tile
        height: parent.height - 12
        radius: 9
        color: cell.on ? Pal.track : handle.hovered ? Pal.edge : "transparent"
        border { width: cell.on ? 1 : 0; color: "#8861afef" }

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
        Mono {
          x: 8
          y: pane.picture + 14
          width: pane.tile - 16
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WrapAnywhere
          maximumLineCount: 2
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: cell.modelData.name.replace(/[\r\n\t]/g, " ")
          color: cell.on ? Pal.fg : "#9da5b4"
        }
        Mono {
          visible: cell.mark !== ""
          anchors { right: parent.right; top: parent.top; rightMargin: 10; topMargin: 8 }
          text: cell.mark
          font.pixelSize: 12
          color: cell.mark ? Pal[F.GIT[cell.mark][0]] : Pal.muted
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

  Blank { browser: pane.browser; anchors.centerIn: view; width: view.width - 32 }
}
