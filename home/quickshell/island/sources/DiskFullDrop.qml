import QtQuick
import "../../services"
import ".."
import "../Parts.js" as P
import "../../du/Du.js" as D

// Under "X is N% full": what grew most, analyze or later.
Column {
  id: drop
  property var source
  property var engine
  property var screen
  property var entry

  readonly property var a: entry ? entry.alert : null
  width: 440
  spacing: 8

  Text {
    visible: !!drop.a && !!drop.a.change
    width: parent.width
    elide: Text.ElideMiddle
    textFormat: Text.PlainText
    text: drop.a && drop.a.change ? "biggest change: " + D.tilde(drop.a.change.path, DiskUsage.home) + " +" + D.fmt(drop.a.change.bytes) : ""
    font.family: "JetBrains Mono"
    font.pixelSize: 12
    color: P.C.mu
  }
  Row {
    spacing: 6
    IslandButton {
      text: "analyze"
      onClicked: {
        // /nix shares its drive with the system: look at the whole of it.
        const target = drop.a.path === "/nix" ? "/" : drop.a.path === "/home" ? DiskUsage.home : drop.a.path;
        drop.engine.dismissInterrupt(drop.entry.id);
        DiskUsage.analyze(target);
      }
    }
    IslandButton { text: "later"; tint: P.C.mu; onClicked: drop.engine.dismissInterrupt(drop.entry.id) }
  }
}
