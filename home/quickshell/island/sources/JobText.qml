import QtQuick
import "../Parts.js" as P

// The card's body text: JetBrains Mono 12, never interpreted as markup.
Text {
  textFormat: Text.PlainText
  font.family: "JetBrains Mono"
  font.pixelSize: 12
  color: P.C.fg
  elide: Text.ElideRight
}
