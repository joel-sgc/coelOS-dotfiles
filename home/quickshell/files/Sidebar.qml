import QtQuick
import "../widgets"
import "Files.js" as F

// Places that exist; an icon rail when the window is narrow.
Rectangle {
  id: side
  required property var browser
  property bool rail: false
  color: "#252930"

  readonly property var looks: ({
    "~": ["house", "home"], "~/.nixos": ["snowflake", ".nixos"], "~/Downloads": ["download-simple", "Downloads"],
    "~/Documents": ["file-doc", "Documents"], "~/Pictures": ["image", "Pictures"], "~/Projects": ["code", "Projects"]
  })

  Rectangle { anchors { top: parent.top; bottom: parent.bottom; right: parent.right } width: 1; color: Pal.edge }

  Column {
    width: parent.width - 1
    topPadding: side.rail ? 6 : 0

    Mono { visible: !side.rail; text: "places"; color: Pal.muted; font.pixelSize: 11; leftPadding: 18; topPadding: 14; bottomPadding: 6 }

    Repeater {
      model: side.browser.places
      Item {
        id: place
        required property var modelData
        readonly property bool here: F.sameFolder(modelData.uri, side.browser.uri)
        readonly property var look: side.looks[modelData.path] || ["folder", modelData.path]
        width: parent.width
        height: side.rail ? 36 : 30
        Rectangle {
          anchors.centerIn: parent
          width: side.rail ? 36 : parent.width - 16
          height: parent.height - (side.rail ? 2 : 0)
          radius: side.rail ? 8 : 7
          color: place.here ? Pal.track : area.containsMouse ? Pal.edge : "transparent"
          Rectangle { visible: place.here; width: 2; height: parent.height - 8; anchors.verticalCenter: parent.verticalCenter; color: Pal.blue }
          PhIcon {
            x: side.rail ? (parent.width - width) / 2 : 10
            anchors.verticalCenter: parent.verticalCenter
            name: place.look[0]
            font.pixelSize: side.rail ? 17 : 15
            color: place.here ? Pal.blue : Pal.dim
          }
          Mono {
            visible: !side.rail
            x: 35
            width: parent.width - 43
            anchors.verticalCenter: parent.verticalCenter
            elide: Text.ElideRight
            text: place.look[1]
            font.pixelSize: 13
            color: place.here ? Pal.fg : "#9da5b4"
          }
          MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: side.browser.go(place.modelData.uri)
          }
        }
      }
    }
  }
}
