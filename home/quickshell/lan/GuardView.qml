import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "../du"

// What the map's area shows instead of a map: a network that is not yours
// yet (a scan sends a request to every address, which many public networks
// don't allow), or no network at all.
Item {
  id: view
  readonly property bool offline: NetScan.state === "offline"

  Rectangle {
    anchors.fill: parent
    radius: 12
    color: Pal.mantle
  }

  // offline: just this computer
  Rectangle {
    visible: view.offline
    x: 470 - 30
    y: 396 - 30
    width: 60
    height: 60
    radius: 30
    color: Pal.track
    PhIcon { anchors.centerIn: parent; name: "laptop"; color: Pal.overlay1; font.pixelSize: 24 }
  }
  Mono {
    visible: view.offline
    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: 396 + 50 }
    color: Pal.overlay1
    text: NetScan.missing ? "coel-lan isn't installed · rebuild" : "not connected · this fills in once you are"
  }

  ColumnLayout {
    visible: !view.offline
    anchors.centerIn: parent
    width: 520
    spacing: 14
    PhIcon { Layout.alignment: Qt.AlignHCenter; name: "shield-warning"; color: Pal.peach; font.pixelSize: 34 }
    Mono {
      Layout.alignment: Qt.AlignHCenter
      textFormat: Text.PlainText
      text: (NetScan.net ? NetScan.net.name : "this network") + " isn’t your network"
      color: Pal.text
      font.pixelSize: 15
    }
    Mono {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      color: Pal.overlay2
      text: "A scan sends a request to every address on it, which many public networks don’t allow. Your computer already knows "
        + (NetScan.net ? NetScan.net.known.length : 0) + " neighbours without asking anyone; those are in the list."
    }
    Rectangle {
      visible: NetScan.guardAsk
      Layout.alignment: Qt.AlignHCenter
      implicitWidth: ask.implicitWidth + 24
      implicitHeight: 38
      color: Pal.base
      Rectangle { width: 2; height: parent.height; color: Pal.peach }
      Row {
        id: ask
        anchors.centerIn: parent
        spacing: 10
        Mono { anchors.verticalCenter: parent.verticalCenter; text: "Scan " + (NetScan.net ? NetScan.net.size : 0) + " addresses, once?" }
        DuButton { text: "scan once"; primary: true; tint: Pal.peach; onClicked: NetScan.scanOnce() }
        DuButton { text: "cancel"; tint: Pal.overlay1; onClicked: NetScan.guardAsk = false }
      }
    }
    Row {
      visible: !NetScan.guardAsk
      Layout.alignment: Qt.AlignHCenter
      spacing: 8
      DuButton { text: "scan anyway"; tint: Pal.peach; onClicked: NetScan.guardAsk = true }
      DuButton { text: "this is my network"; tint: Pal.subtext1; onClicked: NetScan.trust() }
    }
  }
}
