import QtQuick
import "../../services"
import ".."
import "../Parts.js" as P
import "../../share/Share.js" as Share

// Hover card of a share chip: one row per running transfer.
Column {
  id: card
  property var source
  property var engine
  property var screen
  property var entry

  width: 380
  spacing: 8

  CardHead { width: parent.width; icon: "share-fat"; tint: P.C.bl; title: "Share"; sub: ShareHub.demo ? "· demo" : "" }

  Repeater {
    model: ShareHub.busyIds
    Item {
      id: row
      required property string modelData
      readonly property var dev: ShareHub.device(modelData) || ({ name: modelData, via: [] })
      readonly property var st: ShareHub.status[modelData] || ({ st: "", p: 0, rate: "" })
      readonly property var net: Share.TRANSPORTS[ShareHub.via(dev)] || ({ label: "", color: P.C.fg })
      width: card.width
      height: 34
      IslandPart {
        id: glyph
        anchors.verticalCenter: parent.verticalCenter
        part: row.st.st === "waiting" ? P.spin(row.net.color, 16) : P.ring(row.st.p, row.net.color, 18)
      }
      Column {
        x: 28
        anchors.verticalCenter: parent.verticalCenter
        Text { text: row.dev.name; textFormat: Text.PlainText; width: card.width - 160; elide: Text.ElideRight; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.fg }
        Text { text: row.net.label; font.family: "JetBrains Mono"; font.pixelSize: 11; color: P.C.mu }
      }
      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: row.st.st === "queued" ? "queued" : row.st.st === "waiting" ? (row.st.pin ? "PIN " + row.st.pin : "waiting to accept…") : Math.round(row.st.p) + "%" + (row.st.rate ? " · " + row.st.rate : "")
        font.family: "JetBrains Mono"
        font.pixelSize: 11
        color: row.net.color
      }
    }
  }

  Repeater {
    model: Object.keys(ShareHub.receiving)
    Row {
      required property string modelData
      readonly property var r: ShareHub.receiving[modelData] || ({ from: "", what: "", p: 0 })
      spacing: 10
      IslandPart { anchors.verticalCenter: parent.verticalCenter; part: r.p < 0 ? P.spin(P.C.bl, 16) : P.ring(r.p, P.C.bl, 18) }
      Text { text: "← " + r.from + " · " + r.what + (r.p < 0 ? "" : " · " + r.p + "%"); textFormat: Text.PlainText; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.fg }
    }
  }

  Row {
    spacing: 6
    IslandButton { icon: "share-fat"; text: "open"; onClicked: { card.engine.closeCard(); ShareHub.openModal("", ""); } }
    IslandButton { visible: ShareHub.sending; text: "cancel"; tint: P.C.red; onClicked: { card.engine.closeCard(); ShareHub.cancel(); } }
  }
}
