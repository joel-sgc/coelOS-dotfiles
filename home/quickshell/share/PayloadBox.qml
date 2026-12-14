import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Share.js" as Share

// What is about to be sent: file chips with "add", or one line of link / text.
Box {
  id: box
  readonly property var p: ShareHub.payload || ({ kind: "files", items: [] })
  readonly property bool files: p.kind === "files"

  legend: files ? "sending" : p.kind
  rightLegend: files ? Share.size(Share.total(p)) : p.kind === "link" ? "opens on the other side" : ""
  padSide: 10
  padBottom: 10

  Flow {
    visible: box.files
    Layout.fillWidth: true
    spacing: 8
    Mono {
      visible: box.files && box.p.items.length === 0
      height: 30
      verticalAlignment: Text.AlignVCenter
      text: "nothing selected"
      color: Pal.overlay1
    }
    Repeater {
      model: box.files ? box.p.items : []
      Rectangle {
        required property var modelData
        readonly property var glyph: Share.fileIcon(modelData.name)
        width: chip.implicitWidth + 16
        height: 30
        radius: Globals.eyeCandyOff ? 0 : 6
        color: Pal.surface1
        Row {
          id: chip
          x: 6
          anchors.verticalCenter: parent.verticalCenter
          spacing: 8
          PhIcon { anchors.verticalCenter: parent.verticalCenter; name: glyph[0]; color: glyph[1] }
          Mono {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, 150)
            elide: Text.ElideMiddle
            textFormat: Text.PlainText
            text: modelData.name
          }
          Mono { anchors.verticalCenter: parent.verticalCenter; text: Share.size(modelData.size); color: Pal.overlay1 }
        }
      }
    }
    Rectangle {
      width: addRow.implicitWidth + 20
      height: 30
      radius: Globals.eyeCandyOff ? 0 : 6
      color: addArea.containsMouse ? Pal.surface1 : "transparent"
      border.width: 1
      border.color: Pal.surface2
      Row {
        id: addRow
        anchors.centerIn: parent
        spacing: 6
        PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "plus"; font.pixelSize: 12; color: Pal.overlay1 }
        Mono { text: "add"; color: Pal.overlay1 }
      }
      MouseArea { id: addArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: ShareHub.request({ op: "payload", from: "add" }) }
    }
  }

  RowLayout {
    visible: !box.files
    Layout.fillWidth: true
    spacing: 10
    Rectangle {
      implicitWidth: 30
      implicitHeight: 30
      radius: Globals.eyeCandyOff ? 0 : 6
      color: Pal.surface1
      PhIcon {
        anchors.centerIn: parent
        name: box.p.kind === "link" ? "link-simple" : "text-aa"
        color: box.p.kind === "link" ? Pal.blue : Pal.yellow
      }
    }
    Mono {
      Layout.fillWidth: true
      elide: Text.ElideRight
      maximumLineCount: 1
      textFormat: Text.PlainText
      text: box.p.text || ""
    }
  }
}
