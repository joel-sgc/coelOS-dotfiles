import QtQuick
import "../../services"
import ".."
import "../Parts.js" as P
import "../../share/Share.js" as Share

// Under "X wants to send …": the files, the network (with Quick Share's PIN)
// and the answer. AirDrop offers no "always accept": see ShareHub.qml.
Column {
  id: drop
  property var source
  property var engine
  property var screen
  property var entry

  readonly property var req: (entry && ShareHub.incoming[entry.requestId]) || ({ id: "", from: "", via: "airdrop", pin: "", items: [] })
  readonly property var net: Share.TRANSPORTS[req.via]
  width: 460
  spacing: 10

  Column {
    width: parent.width
    Repeater {
      model: drop.req.items.slice(0, 4)
      Row {
        required property var modelData
        readonly property var glyph: Share.fileIcon(modelData.name)
        spacing: 8
        IslandPart { anchors.verticalCenter: parent.verticalCenter; part: P.icon(glyph[0], glyph[1], 13) }
        Text { text: modelData.name; textFormat: Text.PlainText; width: Math.min(implicitWidth, drop.width - 110); elide: Text.ElideMiddle; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.fg }
        Text { visible: modelData.size > 0; text: Share.size(modelData.size); font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.mu }
      }
    }
    // A link offer: shown in full-ish, never opened.
    Repeater {
      model: (drop.req.urls || []).slice(0, 3)
      Text { required property string modelData; text: modelData; textFormat: Text.PlainText; width: drop.width; wrapMode: Text.WrapAnywhere; maximumLineCount: 3; elide: Text.ElideRight; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.bl }
    }
    Text { visible: drop.req.items.length > 4; text: "+ " + (drop.req.items.length - 4) + " more"; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.mu }
  }

  Row {
    spacing: 8
    IslandPart { anchors.verticalCenter: parent.verticalCenter; part: P.icon(drop.net.icon, drop.net.color, 13) }
    Text { text: drop.net.label + (drop.req.pin ? " · PIN" : ""); font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.mu }
    Text { visible: drop.req.pin !== ""; text: drop.req.pin || ""; textFormat: Text.PlainText; font.family: "JetBrains Mono"; font.pixelSize: 12; font.letterSpacing: 2; color: P.C.ye }
    Text { visible: drop.req.pin !== ""; text: "· check it matches their screen"; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.mu }
    Text { visible: drop.req.via === "airdrop"; text: "· anyone can use this name"; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.mu }
  }

  Row {
    spacing: 6
    IslandButton { text: "accept"; tint: P.C.gr; onClicked: ShareHub.accept(drop.req.id, false) }
    IslandButton { text: "decline"; tint: P.C.red; onClicked: ShareHub.decline(drop.req.id) }
    IslandButton {
      visible: drop.req.via !== "airdrop"
      text: "always accept from " + drop.req.from
      tint: P.C.mu
      onClicked: ShareHub.accept(drop.req.id, true)
    }
  }
}
