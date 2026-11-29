import QtQuick
import "../Parts.js" as P
import "../Job.js" as Job

// nvd's changes, one package a line; the first `limit` until "show all".
Column {
  id: diffView
  property var diff: null
  property int limit: 6
  property bool all: false
  readonly property var rows: Job.diffRows(diff)
  spacing: 3

  Flickable {
    width: parent.width
    height: Math.min(lines.implicitHeight, 220)
    contentHeight: lines.implicitHeight
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    Column {
      id: lines
      width: parent.width
      spacing: 3
      Repeater {
        model: diffView.all ? diffView.rows : diffView.rows.slice(0, diffView.limit)
        Item {
          id: row
          required property var modelData
          width: lines.width
          height: 16
          readonly property color tint: modelData.sym === "↑" ? P.C.bl : modelData.sym === "+" ? P.C.gr : P.C.red
          JobText { text: row.modelData.sym; color: row.tint }
          JobText { x: 18; width: parent.width - x - versions.width - 10; text: row.modelData.name }
          Row {
            id: versions
            anchors.right: parent.right
            JobText { text: Job.shortVersion(row.modelData.from); color: P.C.mu; font.strikeout: row.modelData.sym === "−" }
            JobText { visible: row.modelData.sym === "↑"; text: " → "; color: P.C.mu }
            JobText { text: Job.shortVersion(row.modelData.to); color: row.tint }
          }
        }
      }
    }
  }
  JobText {
    visible: diffView.rows.length > diffView.limit
    text: diffView.all ? "show less" : "full diff · " + (diffView.rows.length - diffView.limit) + " more"
    color: P.C.ye
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: diffView.all = !diffView.all }
  }
}
