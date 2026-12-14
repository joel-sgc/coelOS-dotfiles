import QtQuick
import "../widgets"
import "Files.js" as F

// Columns view, left: the folder above, with your place in it marked. A click
// goes to what was clicked.
Item {
  id: pane
  required property var browser
  signal touched()

  readonly property var rows: browser.parentShown
  onRowsChanged: {
    view.model = rows;
    view.forceLayout();
    const here = rows.findIndex(e => F.sameFolder(e.uri, browser.uri));
    if (here >= 0) view.positionViewAtIndex(here, ListView.Contain);
  }

  Rectangle { anchors { right: parent.right; top: parent.top; bottom: parent.bottom } width: 1; color: Pal.surface1 }

  // the column's empty space is the folder above
  FolderDrop {
    z: -1
    enabled: !pane.browser.inTrash && F.parent(pane.browser.uri) !== ""
    browser: pane.browser
    dest: F.parent(pane.browser.uri)
    spring: false
    inset: true
  }

  Mono {
    visible: F.parent(pane.browser.uri) === ""
    x: 16; y: 16
    text: "/"
    color: Pal.overlay0
  }

  ListView {
    id: view
    anchors { fill: parent; topMargin: 6; rightMargin: 1 }
    clip: true
    reuseItems: true
    boundsBehavior: Flickable.StopAtBounds

    delegate: Item {
      id: row
      required property var modelData
      readonly property bool here: F.sameFolder(modelData.uri, pane.browser.uri)
      readonly property var look: F.kind(modelData)
      width: view.width
      height: 30

      Rectangle {
        anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
        radius: 6
        color: row.here || area.containsMouse ? Pal.surface1 : "transparent"
        Rectangle { visible: row.here; width: 2; height: parent.height - 8; anchors.verticalCenter: parent.verticalCenter; color: Pal.overlay0 }
      }
      PhIcon { x: 16; anchors.verticalCenter: parent.verticalCenter; name: row.look.icon; fill: row.modelData.dir; color: Pal[row.look.color] }
      Mono {
        x: 42
        width: parent.width - 42 - 26
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideMiddle
        textFormat: Text.PlainText
        text: row.modelData.name.replace(/[\r\n\t]/g, " ")
        font.pixelSize: 13
        color: row.here ? Pal.subtext1 : Pal.subtext0
      }
      PhIcon {
        visible: row.modelData.dir
        anchors { right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
        name: "caret-right"
        font.pixelSize: 11
        color: Pal.overlay0
      }
      Loader {
        active: row.modelData.dir && !pane.browser.inTrash
        anchors.fill: parent
        sourceComponent: FolderDrop { browser: pane.browser; dest: row.modelData.uri }
      }
      MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        onClicked: {
          pane.touched();
          if (row.modelData.dir) pane.browser.go(row.modelData.uri);
          else pane.browser.go(F.parent(pane.browser.uri), { select: row.modelData.uri });
        }
      }
    }
  }
}
