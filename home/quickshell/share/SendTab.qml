import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "../island"
import "Share.js" as Share

// Tab 1: the payload, your devices, who is nearby, and the send button.
ColumnLayout {
  id: tab
  spacing: 0
  signal menuRequested(Item tile)

  readonly property var ownIds: ShareHub.ownDevices.map(d => d.id)
  readonly property var nearIds: ShareHub.nearDevices.map(d => d.id)
  readonly property var selected: ShareHub.device(ShareHub.sel)

  PayloadBox { Layout.fillWidth: true; Layout.topMargin: 8 }

  Box {
    Layout.fillWidth: true
    Layout.topMargin: 16
    legend: "your devices"
    rightLegend: ShareHub.ownDevices.length ? "always listed" : "add from a tile's network menu"
    padSide: 10
    TileGrid {
      Layout.fillWidth: true
      ids: tab.ownIds
      onMenuRequested: (tile) => tab.menuRequested(tile)
    }
  }

  Box {
    Layout.fillWidth: true
    Layout.topMargin: 16
    legend: "nearby"
    padSide: 10
    padBottom: 10
    rightData: [
      Spinner { visible: ShareHub.looking; anchors.verticalCenter: parent.verticalCenter; color: Pal.overlay1; size: 11 },
      Mono { text: ShareHub.looking ? "looking" : tab.nearIds.length + " found"; color: Pal.overlay1 }
    ]
    TileGrid {
      Layout.fillWidth: true
      visible: tab.nearIds.length > 0
      ids: tab.nearIds
      onMenuRequested: (tile) => tab.menuRequested(tile)
    }
    RowLayout {
      visible: tab.nearIds.length === 0
      Layout.fillWidth: true
      Layout.margins: 10
      spacing: 12
      Spinner { visible: ShareHub.looking; color: Pal.blue; size: 14 }
      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Pal.overlay1
        textFormat: Text.StyledText
        text: !ShareHub.looking ? "nobody else nearby" : "looking on " + Share.ORDER.filter(t => !ShareHub.off[t])
          .map(t => "<font color='" + Share.TRANSPORTS[t].color + "'>" + Share.TRANSPORTS[t].label + "</font>").join(", ") + "…"
      }
    }
  }

  // The networks and their reasons wrap: a long reason must not widen the dialog.
  RowLayout {
    Layout.fillWidth: true
    Layout.topMargin: 12
    spacing: 14
    Flow {
      id: legend
      Layout.fillWidth: true
      Layout.preferredWidth: 0
      spacing: 14
      Repeater {
        model: Share.ORDER
        Row {
          id: entry
          required property string modelData
          readonly property string reason: ShareHub.off[modelData] || ""
          spacing: 6
          Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 6; height: 6; radius: 3; color: entry.reason ? Pal.overlay0 : Share.TRANSPORTS[entry.modelData].color }
          Mono { id: netName; text: Share.TRANSPORTS[entry.modelData].label; font.pixelSize: 11; color: entry.reason ? Pal.overlay1 : Pal.subtext1 }
          Mono {
            visible: entry.reason !== ""
            width: Math.min(implicitWidth, legend.width - netName.width - 18)
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: entry.reason
            font.pixelSize: 11
            color: Pal.overlay1
          }
        }
      }
    }
    Mono {
      Layout.alignment: Qt.AlignTop
      readonly property bool receiving: ["airdrop", "quickshare", "localsend"].some(n => ShareHub.visibility[n] !== "off")
      font.pixelSize: 11
      color: Pal.overlay1
      textFormat: Text.StyledText
      text: receiving ? "visible as <font color='" + Pal.subtext1 + "'>CoelOS</font>" : "receiving off"
    }
  }

  RowLayout {
    Layout.fillWidth: true
    Layout.topMargin: 12
    spacing: 10
    Hints {
      visible: !ShareHub.sending
      Layout.fillWidth: true
      items: [["↑↓←→", "pick"], ["tab", "via"], ["⇧⏎", "add"], ["⏎", "send"]]
    }
    Mono {
      visible: ShareHub.sending
      Layout.fillWidth: true
      elide: Text.ElideRight
      text: "close anytime: it carries on in the pill"
      color: Pal.overlay1
    }
    TextButton {
      visible: ShareHub.sending
      hPad: 10
      onClicked: ShareHub.cancel()
      Mono { text: "< cancel >"; color: Pal.red }
    }
    TextButton {
      visible: ShareHub.sending
      hPad: 10
      color: Pal.surface2
      onClicked: ShareHub.close()
      Mono { text: "< hide >" }
    }
    Rectangle {
      visible: !ShareHub.sending || ShareHub.targets.length > 0
      readonly property bool ready: ShareHub.targets.length > 0 && ShareHub.hasPayload
      implicitWidth: sendLabel.implicitWidth + 20
      implicitHeight: sendLabel.implicitHeight
      radius: Globals.eyeCandyOff ? 0 : 2
      color: ready ? Pal.blue : Pal.overlay1
      opacity: ready ? 1 : 0.5
      Mono {
        id: sendLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        color: Pal.base
        font.weight: Font.Medium
        text: "< " + (ShareHub.picked.length > 1 ? "send to " + ShareHub.targets.length + " devices"
          : tab.selected && parent.ready ? "send to " + tab.selected.name
          : ShareHub.hasPayload ? "pick a device" : "nothing to send") + " >"
      }
      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ShareHub.send() }
    }
  }
}
