import QtQuick
import "../../sysPanel/Phosphor.js" as Phosphor
import ".."
import "../Parts.js" as P

// The phase list: state glyph, name, what it says.
Column {
  id: list
  property var phases: []
  spacing: 4

  Repeater {
    // By count: an array model would rebuild (and restart the spinner) twice a second.
    model: list.phases.length
    Item {
      id: row
      required property int index
      readonly property var p: list.phases[index] || ({ name: "", state: "wait", meta: "" })
      width: list.width
      height: 18

      Spinner { visible: row.p.state === "run"; anchors.verticalCenter: parent.verticalCenter; size: 13 }
      Text {
        visible: row.p.state !== "run"
        anchors.verticalCenter: parent.verticalCenter
        font.family: "Phosphor"
        font.pixelSize: 13
        text: Phosphor.icon({ done: "check", wait: "circle", fail: "x", skip: "minus" }[row.p.state] || "circle")
        color: row.p.state === "done" ? P.C.gr : row.p.state === "fail" ? P.C.err : P.C.sf
      }
      JobText {
        x: 22
        anchors.verticalCenter: parent.verticalCenter
        text: row.p.name
        color: row.p.state === "wait" || row.p.state === "skip" ? P.C.mu : row.p.state === "fail" ? P.C.err : P.C.fg
      }
      JobText {
        x: 118
        width: parent.width - x
        anchors.verticalCenter: parent.verticalCenter
        horizontalAlignment: Text.AlignRight
        text: row.p.meta
        color: row.p.state === "run" ? P.C.fg : P.C.mu
      }
    }
  }
}
