import QtQuick
import ".."
import "../services"
import "../widgets"
import "Share.js" as Share

// "send to X via": the networks that reach one device.
Rectangle {
  id: menu
  property var dev: null
  signal picked()

  width: 248
  height: list.implicitHeight + 12
  radius: Globals.eyeCandyOff ? 0 : 10
  color: Pal.base
  border.width: 1
  border.color: Pal.surface2

  MouseArea { anchors.fill: parent }   // clicks stay in the menu

  Column {
    id: list
    x: 6
    y: 6
    width: parent.width - 12
    Mono { leftPadding: 8; bottomPadding: 6; textFormat: Text.PlainText; width: parent.width; elide: Text.ElideRight; text: menu.dev ? "send to " + menu.dev.name + " via" : ""; color: Pal.overlay1 }
    Repeater {
      model: menu.dev ? Share.reachable(menu.dev, ShareHub.off) : []
      Rectangle {
        id: option
        required property string modelData
        readonly property var net: Share.TRANSPORTS[modelData]
        readonly property bool current: ShareHub.via(menu.dev) === modelData
        width: list.width
        height: 38
        radius: Globals.eyeCandyOff ? 0 : 6
        color: current || area.containsMouse ? Pal.track : "transparent"
        PhIcon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: option.net.icon; font.pixelSize: 13; color: option.net.color }
        Column {
          x: 34
          anchors.verticalCenter: parent.verticalCenter
          Mono { text: option.net.label }
          Mono { text: option.net.how; font.pixelSize: 11; color: Pal.overlay1 }
        }
        PhIcon { visible: option.current; anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter; name: "check"; font.pixelSize: 12; color: option.net.color }
        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: { ShareHub.choose(menu.dev.id, option.modelData); menu.picked(); }
        }
      }
    }
    Rectangle {
      width: list.width
      height: 24
      radius: Globals.eyeCandyOff ? 0 : 6
      color: ownArea.containsMouse ? Pal.track : "transparent"
      Mono {
        x: 8
        anchors.verticalCenter: parent.verticalCenter
        text: menu.dev && menu.dev.own ? "remove from your devices" : "add to your devices"
        color: Pal.overlay2
        font.pixelSize: 11
      }
      MouseArea {
        id: ownArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: { if (menu.dev.own) ShareHub.unown(menu.dev.id); else ShareHub.own(menu.dev.id); menu.picked(); }
      }
    }
    Mono {
      visible: !!menu.dev && menu.dev.own
      leftPadding: 8
      topPadding: 6
      font.pixelSize: 11
      color: Pal.overlay1
      textFormat: Text.PlainText
      width: parent.width
      elide: Text.ElideRight
      text: menu.dev ? "remembered for " + menu.dev.name : ""
    }
  }
}
