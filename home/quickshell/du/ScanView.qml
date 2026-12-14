import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// Size found so far against what is expected: the last scan of this folder, or
// what df says is used. With neither it just counts.
Item {
  id: view
  property bool candy: !Globals.eyeCandyOff
  readonly property var p: DiskUsage.progress || ({ size: 0, files: 0, current: "", total: 0, seconds: 0 })
  readonly property real part: p.total > 0 ? Math.min(1, p.size / p.total) : 0

  ColumnLayout {
    anchors.centerIn: parent
    width: Math.min(parent.width, 760)
    spacing: 18

    Row {
      Layout.alignment: Qt.AlignHCenter
      spacing: 14
      PhIcon {
        anchors.verticalCenter: parent.verticalCenter
        name: "circle-notch"
        color: Pal.blue
        font.pixelSize: 22
        RotationAnimation on rotation { running: view.visible && view.candy; from: 0; to: 360; duration: 1100; loops: Animation.Infinite }
      }
      Mono { id: big; text: D.fmt(view.p.size); font.pixelSize: 34; font.weight: Font.Medium }
      Mono {
        anchors.baseline: big.baseline
        color: Pal.overlay1
        text: view.p.total > 0 ? "of about " + D.fmt(view.p.total) : "counting"
      }
    }
    Rectangle {
      visible: view.p.total > 0
      Layout.alignment: Qt.AlignHCenter
      Layout.preferredWidth: 620
      Layout.preferredHeight: 6
      radius: 2
      color: Pal.surface1
      Rectangle {
        width: parent.width * view.part
        height: parent.height
        radius: 2
        color: Pal.blue
        Behavior on width { enabled: view.candy; NumberAnimation { duration: 300 } }
      }
    }
    Row {
      Layout.alignment: Qt.AlignHCenter
      spacing: 26
      Mono { text: D.count(view.p.files) + " files" }
      Mono { text: view.p.seconds + " s so far"; color: Pal.overlay1 }
    }
    Mono {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideMiddle
      textFormat: Text.PlainText
      color: Pal.surface2
      text: view.p.current || DiskUsage.scanPath
    }
    Mono {
      Layout.alignment: Qt.AlignHCenter
      Layout.maximumWidth: 640
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      color: Pal.overlay1
      text: "Close this and it keeps going in the pill."
    }
    Row {
      Layout.alignment: Qt.AlignHCenter
      spacing: 8
      DuButton { text: "hide · keeps scanning"; onClicked: DiskUsage.close() }
      DuButton { text: "cancel"; tint: Pal.red; onClicked: DiskUsage.cancelScan() }
    }
  }
}
