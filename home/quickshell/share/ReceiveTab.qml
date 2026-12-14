import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Share.js" as Share

// Tab 2: who can see this computer, which devices are yours, where things land.
ColumnLayout {
  id: tab
  spacing: 0

  Box {
    Layout.fillWidth: true
    Layout.topMargin: 8
    legend: "who can see coelos"
    padSide: 10
    padBottom: 10
    Repeater {
      model: [
        { net: "airdrop", meta: "Apple devices", options: [["off", "off"], ["everyone", "everyone 10 min"]] },
        { net: "quickshare", meta: "Android, Windows", options: [["off", "off"], ["everyone", "everyone 10 min"]] },
        { net: "localsend", meta: "anything on this network", options: [["off", "off"], ["on", "on"]] },
      ]
      RowLayout {
        id: row
        required property var modelData
        readonly property var net: Share.TRANSPORTS[modelData.net]
        readonly property string reason: ShareHub.off[modelData.net] || ""
        // A network without a backend can't be switched on.
        readonly property bool unbuilt: reason === "not built"
        enabled: !unbuilt
        opacity: unbuilt ? 0.4 : 1
        Layout.fillWidth: true
        Layout.topMargin: 5
        Layout.bottomMargin: 5
        spacing: 10
        PhIcon { name: row.net.icon; font.pixelSize: 14; color: row.net.color }
        Mono { Layout.preferredWidth: 100; text: row.net.label }
        Mono { Layout.fillWidth: true; elide: Text.ElideRight; text: row.reason || row.modelData.meta; color: row.reason && !row.unbuilt ? Pal.yellow : Pal.overlay1 }
        Rectangle {
          implicitWidth: seg.implicitWidth + 4
          implicitHeight: seg.implicitHeight + 4
          radius: Globals.eyeCandyOff ? 0 : 6
          color: "transparent"
          border.width: 1
          border.color: Pal.surface2
          Row {
            id: seg
            anchors.centerIn: parent
            spacing: 2
            Repeater {
              model: row.modelData.options
              Rectangle {
                required property var modelData
                readonly property bool on: ShareHub.visibility[row.modelData.net] === modelData[0]
                width: label.implicitWidth + 16
                height: label.implicitHeight
                radius: Globals.eyeCandyOff ? 0 : 4
                color: on ? Pal.surface1 : "transparent"
                Mono {
                  id: label
                  anchors.centerIn: parent
                  text: parent.modelData[1]
                  color: !parent.on ? Pal.overlay1 : parent.modelData[0] === "off" ? Pal.subtext1 : row.net.color
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ShareHub.setVisibility(row.modelData.net, parent.modelData[0]) }
              }
            }
          }
        }
      }
    }
  }

  Box {
    Layout.fillWidth: true
    Layout.topMargin: 16
    legend: "your devices"
    rightLegend: "pinned"
    padSide: 10
    padBottom: 10
    Repeater {
      model: ShareHub.ownDevices
      RowLayout {
        id: own
        required property var modelData
        Layout.fillWidth: true
        Layout.topMargin: 3
        Layout.bottomMargin: 3
        spacing: 10
        PhIcon { name: Share.KIND_ICONS[own.modelData.kind] || "device-mobile"; font.pixelSize: 14; color: Pal.overlay2 }
        Mono { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; text: own.modelData.name }
        Row {
          spacing: 4
          Repeater {
            model: own.modelData.via
            PhIcon { required property string modelData; name: Share.TRANSPORTS[modelData].icon; color: Share.TRANSPORTS[modelData].color; font.pixelSize: 12 }
          }
        }
        TextButton { onClicked: ShareHub.unown(own.modelData.id); Mono { text: "[–]"; color: Pal.overlay1 } }
      }
    }
    Mono {
      visible: ShareHub.ownDevices.length === 0
      Layout.fillWidth: true
      text: "none yet"
      color: Pal.overlay1
    }
    Mono {
      Layout.fillWidth: true
      Layout.topMargin: 6
      wrapMode: Text.Wrap
      color: Pal.overlay1
      textFormat: Text.StyledText
      text: "Always listed first. They still ask before sending to you: a sender is only a name anyone can copy. Add one from a tile's network menu."
    }
  }

  Box {
    Layout.fillWidth: true
    Layout.topMargin: 16
    legend: "incoming"
    padSide: 10
    padBottom: 10
    Repeater {
      model: [["save to", "~/Downloads/Shared", "· per sender folder"], ["from anyone", "ask in the pill", "· unanswered is declined"],
              ["links", "copied to the clipboard", "· never opened by itself"]]
      RowLayout {
        required property var modelData
        Layout.fillWidth: true
        Layout.topMargin: 2
        Layout.bottomMargin: 2
        spacing: 10
        Mono { Layout.preferredWidth: 90; text: parent.modelData[0]; color: Pal.overlay1 }
        Mono { text: parent.modelData[1] }
        Mono { Layout.fillWidth: true; elide: Text.ElideRight; text: parent.modelData[2]; color: Pal.overlay1 }
      }
    }
  }

  Hints {
    Layout.fillWidth: true
    Layout.topMargin: 12
    items: [["1", "send"], ["2", "receive"], ["esc", "close"]]
  }
}
