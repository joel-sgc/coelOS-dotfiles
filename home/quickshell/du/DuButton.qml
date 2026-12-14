import QtQuick
import ".."
import "../widgets"

// 26 px button: outlined, or filled when `fill` is set. `off` greys it out.
Rectangle {
  id: btn
  property string text: ""
  property string icon: ""
  property color tint: Pal.subtext1
  property bool primary: false
  property bool off: false
  signal clicked()

  implicitWidth: row.implicitWidth + (primary ? 28 : 20)
  implicitHeight: 26
  radius: Globals.eyeCandyOff ? 0 : 5
  color: primary ? (off ? Pal.surface2 : tint) : area.containsMouse ? Pal.surface1 : "transparent"
  border.width: primary ? 0 : 1
  border.color: Pal.surface2

  Row {
    id: row
    anchors.centerIn: parent
    spacing: 6
    PhIcon {
      visible: btn.icon !== ""
      anchors.verticalCenter: parent.verticalCenter
      name: btn.icon || "circle"
      font.pixelSize: 12
      color: btn.primary ? Pal.base : btn.tint
    }
    Mono {
      anchors.verticalCenter: parent.verticalCenter
      text: btn.text
      textFormat: Text.PlainText
      color: btn.primary ? Pal.base : btn.tint
      font.weight: btn.primary ? Font.Medium : Font.Normal
    }
  }
  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: btn.off ? Qt.ArrowCursor : Qt.PointingHandCursor
    onClicked: if (!btn.off) btn.clicked()
  }
}
