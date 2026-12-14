import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// Only space that comes back without losing anything you made. Nothing runs
// without its button and a confirmation.
ColumnLayout {
  id: view
  spacing: 12

  readonly property var looks: ({
    cache: { icon: "arrow-clockwise", color: Pal.yellow },
    build: { icon: "cube", color: Pal.yellow },
    containers: { icon: "package", color: Pal.peach },
    nix: { icon: "snowflake", color: Pal.teal },
    journal: { icon: "scroll", color: Pal.overlay2 },
    downloads: { icon: "download-simple", color: Pal.overlay2 },
  })
  readonly property real total: DiskUsage.cleanRows.reduce((a, r) => a + (DiskUsage.cleaned[r.id] === undefined ? r.size : 0), 0)

  DiskStrip { Layout.fillWidth: true; visible: !!DiskUsage.summary }
  Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Pal.surface1 }

  RowLayout {
    Layout.fillWidth: true
    spacing: 12
    Mono { text: D.fmt(view.total); color: Pal.green; font.pixelSize: 24; font.weight: Font.Medium }
    Mono { text: DiskUsage.cleanLoading ? "so far · still measuring…" : "could come back without losing anything you made"; color: Pal.overlay1 }
    Item { Layout.fillWidth: true }
    Mono { text: "nothing here runs without a click"; color: Pal.overlay1 }
  }

  Column {
    Layout.fillWidth: true
    spacing: 6
    Repeater {
      model: DiskUsage.cleanRows
      Rectangle {
        id: line
        required property var modelData
        required property int index
        readonly property var look: view.looks[modelData.id]
        readonly property bool done: DiskUsage.cleaned[modelData.id] !== undefined
        readonly property bool busy: DiskUsage.cleanBusy === modelData.id
        width: parent.width
        height: 54
        radius: Globals.eyeCandyOff ? 0 : 10
        opacity: done ? 0.5 : 1
        color: DiskUsage.cleanSel === index ? Pal.track : "transparent"
        border.width: 1
        border.color: done ? "transparent" : Pal.surface2

        MouseArea { anchors.fill: parent; onClicked: DiskUsage.cleanSel = line.index }
        RowLayout {
          anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
          spacing: 14
          Rectangle {
            Layout.preferredWidth: 34
            Layout.preferredHeight: 34
            radius: Globals.eyeCandyOff ? 0 : 8
            color: Pal.surface1
            PhIcon { anchors.centerIn: parent; name: line.done ? "check" : line.look.icon; color: line.done ? Pal.green : line.look.color; font.pixelSize: 17 }
          }
          Mono { Layout.preferredWidth: 220; elide: Text.ElideRight; textFormat: Text.PlainText; text: line.modelData.label }
          Mono {
            Layout.preferredWidth: 90
            horizontalAlignment: Text.AlignRight
            color: line.done ? Pal.green : line.look.color
            text: line.done ? "freed" : D.fmt(line.modelData.size)
          }
          Mono { Layout.fillWidth: true; elide: Text.ElideRight; textFormat: Text.PlainText; color: Pal.overlay1; text: line.modelData.why }
          Mono { visible: line.done || line.busy; color: Pal.overlay1; text: line.busy ? "running…" : "done" }
          DuButton {
            visible: !line.done && !line.busy
            text: line.modelData.act
            tint: line.modelData.id === "nix" ? Pal.teal : Pal.subtext1
            off: DiskUsage.cleanBusy !== ""
            onClicked: DiskUsage.runClean(line.modelData)
          }
        }
      }
    }
  }
  Mono { visible: !DiskUsage.cleanLoading && DiskUsage.cleanRows.length === 0; color: Pal.overlay1; text: "nothing to give back right now" }

  Mono {
    Layout.fillWidth: true
    wrapMode: Text.WordWrap
    color: Pal.overlay1
    text: "Each one says what it does before it does it. Games, videos and projects are big but they’re yours, so they’re never listed here; browse finds them."
  }
  Item { Layout.fillHeight: true }
  Hints { Layout.fillWidth: true; items: [["1", "browse"], ["2", "cleanup"], ["j k", "move"], ["⏎", "run the selected one"], ["q", "close"]] }
}
