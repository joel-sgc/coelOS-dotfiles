import QtQuick
import QtQuick.Shapes
import ".."
import "../services"
import "../widgets"
import "Share.js" as Share

// One device in the grid. The avatar's ring is the send's progress (dashed
// while a stranger hasn't answered); the line under the name is the network it
// will use, or how the send went; the dots are the networks that reach it.
Item {
  id: tile
  property string deviceId: ""
  signal menuRequested()

  readonly property var dev: ShareHub.device(deviceId) || ({ name: "", kind: "phone", via: [], here: false, own: false })
  readonly property bool selected: ShareHub.sel === deviceId
  readonly property bool picked: ShareHub.picked.indexOf(deviceId) >= 0
  readonly property var state_: ShareHub.status[deviceId] || ({ st: "", p: 0 })
  readonly property string via: ShareHub.via(dev)
  readonly property var net: Share.TRANSPORTS[via] || ({ label: "no network", icon: "warning-circle", color: Pal.overlay1 })
  readonly property bool bad: state_.st === "declined" || state_.st === "failed"
  readonly property color ringColor: state_.st === "done" ? Pal.green : bad ? Pal.red : net.color
  readonly property bool waiting: state_.st === "waiting"
  readonly property bool ringed: state_.st === "sending" || state_.st === "done" || bad
  readonly property bool candy: !Globals.eyeCandyOff

  property real shownP: ringed ? state_.p : 0
  Behavior on shownP { enabled: tile.candy; NumberAnimation { duration: 300; easing.type: Easing.BezierSpline; easing.bezierCurve: [0, 0, 0.2, 1, 1, 1] } }

  width: 136
  implicitHeight: column.implicitHeight + 20
  height: implicitHeight

  // 200 ms fade and 4 px rise as it appears; dim until it answers.
  property real born: candy ? 0 : 1
  Component.onCompleted: born = 1
  Behavior on born { enabled: tile.candy; NumberAnimation { duration: 200; easing.type: Easing.BezierSpline; easing.bezierCurve: [0, 0, 0.2, 1, 1, 1] } }
  opacity: born * (dev.here || state_.st !== "" ? 1 : 0.3)
  transform: Translate { y: 4 * (1 - tile.born) }

  Rectangle {
    anchors.fill: parent
    radius: Globals.eyeCandyOff ? 0 : 10
    color: tile.selected ? Pal.track : "transparent"
    border.width: tile.selected ? 1 : 0
    border.color: Pal.surface2
    Behavior on color { enabled: tile.candy; ColorAnimation { duration: 120 } }
  }

  MouseArea {
    anchors.fill: parent
    cursorShape: Qt.PointingHandCursor
    onClicked: (e) => {
      if (e.modifiers & Qt.ControlModifier) ShareHub.togglePick(tile.deviceId);
      else ShareHub.sel = tile.deviceId;
    }
  }

  Column {
    id: column
    x: 6
    y: 12
    width: parent.width - 12
    spacing: 6

    Item {
      anchors.horizontalCenter: parent.horizontalCenter
      width: 52
      height: 52

      // idle outline / progress track
      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: tile.ringed ? Pal.surface2 : "transparent"
        border.width: tile.ringed || tile.waiting ? 0 : 1
        border.color: tile.selected ? tile.net.color : Pal.surface2
      }
      Shape {
        anchors.fill: parent
        visible: tile.ringed && tile.shownP > 0
        layer.enabled: true
        layer.samples: 4
        ShapePath {
          strokeColor: tile.ringColor
          strokeWidth: 3
          fillColor: "transparent"
          capStyle: ShapePath.FlatCap
          PathAngleArc { centerX: 26; centerY: 26; radiusX: 24.5; radiusY: 24.5; startAngle: -90; sweepAngle: 3.6 * tile.shownP }
        }
      }
      Shape {
        anchors.fill: parent
        visible: tile.waiting
        layer.enabled: true
        layer.samples: 4
        ShapePath {
          strokeColor: Qt.alpha(tile.net.color, 0.55)
          strokeWidth: 2
          strokeStyle: ShapePath.DashLine
          dashPattern: [3, 2.6]
          fillColor: "transparent"
          PathAngleArc { centerX: 26; centerY: 26; radiusX: 25; radiusY: 25; startAngle: 0; sweepAngle: 360 }
        }
        RotationAnimation on rotation { running: tile.waiting && tile.candy; loops: Animation.Infinite; from: 0; to: 360; duration: 2000 }
      }
      Rectangle {
        anchors.fill: parent
        anchors.margins: 3
        radius: width / 2
        color: tile.selected ? Pal.surface0 : Pal.surface1
        PhIcon {
          anchors.centerIn: parent
          name: Share.KIND_ICONS[tile.dev.kind] || "device-mobile"
          font.pixelSize: 24
          color: tile.state_.st === "done" ? Pal.green : tile.selected ? Pal.subtext1 : Pal.overlay2
          Behavior on color { enabled: tile.candy; ColorAnimation { duration: 160 } }
        }
      }
      Rectangle {
        readonly property string glyph: tile.state_.st === "done" ? "check-circle" : tile.state_.st === "declined" ? "x-circle"
          : tile.state_.st === "failed" ? "warning-circle" : tile.picked ? "check-circle" : ""
        visible: glyph !== ""
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: -3
        anchors.bottomMargin: -3
        width: 18
        height: 18
        radius: 9
        color: Pal.base
        PhIcon {
          anchors.centerIn: parent
          name: parent.glyph || "check-circle"
          fill: true
          font.pixelSize: 16
          color: tile.state_.st === "done" ? Pal.green : tile.bad ? Pal.red : Pal.blue
        }
      }
    }

    Mono {
      width: parent.width
      horizontalAlignment: Text.AlignHCenter
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: tile.dev.name
      color: tile.selected ? Pal.subtext1 : Pal.subtext0
    }

    Item {
      width: parent.width
      height: 15
      Mono {
        anchors.centerIn: parent
        visible: tile.state_.st !== ""
        font.pixelSize: 11
        textFormat: Text.PlainText
        width: Math.min(implicitWidth, parent.width)
        elide: Text.ElideRight
        text: tile.state_.st === "queued" ? "queued" : tile.waiting ? (tile.state_.pin ? "accept · PIN " + tile.state_.pin : "waiting to accept…")
          : tile.state_.st === "sending" ? Math.round(tile.state_.p) + "%" + (tile.state_.rate ? " · " + tile.state_.rate : "")
          : tile.state_.st === "done" ? "sent" : tile.state_.st === "declined" ? "declined" : (tile.state_.why || "out of reach")
        color: tile.ringColor
      }
      Row {
        id: viaRow
        anchors.centerIn: parent
        visible: tile.state_.st === ""
        spacing: 4
        PhIcon { anchors.verticalCenter: parent.verticalCenter; name: tile.net.icon; font.pixelSize: 11; color: tile.net.color }
        Mono { text: tile.net.label; color: tile.net.color; font.pixelSize: 11 }
        PhIcon { anchors.verticalCenter: parent.verticalCenter; visible: tile.dev.via.length > 1; name: "arrows-left-right"; font.pixelSize: 11; color: Pal.overlay1 }
      }
      MouseArea {
        anchors.fill: viaRow
        enabled: viaRow.visible
        cursorShape: Qt.PointingHandCursor
        onClicked: { ShareHub.sel = tile.deviceId; tile.menuRequested(); }
      }
    }

    Item {
      width: parent.width
      height: 5
      Row {
        anchors.centerIn: parent
        visible: tile.dev.via.length > 1
        spacing: 3
        Repeater {
          model: Share.ORDER.filter(t => tile.dev.via.indexOf(t) >= 0)
          Rectangle {
            required property string modelData
            width: 5
            height: 5
            radius: 2.5
            color: modelData === tile.via ? Share.TRANSPORTS[modelData].color : Pal.overlay0
            Behavior on color { enabled: tile.candy; ColorAnimation { duration: 160 } }
          }
        }
      }
    }
  }
}
