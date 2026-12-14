import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// ncdu's list on the left, the same folder as a treemap on the right, the
// selection's path and actions underneath.
ColumnLayout {
  id: view
  spacing: 6

  readonly property var listing: DiskUsage.listing
  readonly property var row: DiskUsage.current
  readonly property bool inNix: !!row && row.flag === "nix"
  readonly property real whole: !listing ? 0 : DiskUsage.apparent ? listing.asize : listing.size
  readonly property bool atTop: !DiskUsage.summary || DiskUsage.path === DiskUsage.summary.root

  DiskStrip { Layout.fillWidth: true }
  Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; Layout.topMargin: 4; color: Pal.surface1 }

  // ---- crumbs and sort ----
  RowLayout {
    Layout.fillWidth: true
    Layout.preferredHeight: 28
    spacing: 8
    Row {
      Layout.fillWidth: true
      clip: true
      spacing: 6
      Repeater {
        model: DiskUsage.summary ? D.crumbs(DiskUsage.path, DiskUsage.summary.root) : []
        Row {
          id: crumb
          required property var modelData
          required property int index
          spacing: 6
          Mono { visible: crumb.index > 1; text: "/"; color: Pal.surface2 }
          Mono {
            text: crumb.modelData.label
            textFormat: Text.PlainText
            color: crumb.modelData.outside ? Pal.surface2 : crumb.modelData.path === DiskUsage.path ? Pal.subtext1 : Pal.overlay2
            MouseArea {
              anchors.fill: parent
              enabled: !crumb.modelData.outside
              cursorShape: Qt.PointingHandCursor
              onClicked: DiskUsage.go(crumb.modelData.path)
            }
          }
        }
      }
      Mono {
        leftPadding: 6
        color: Pal.overlay1
        text: view.listing ? D.fmt(view.whole) + " · " + D.count(view.listing.items) + " items" : "reading…"
      }
    }
    Mono { text: "sort"; color: Pal.overlay1 }
    Repeater {
      model: ["size", "name", "items"]
      Mono {
        required property string modelData
        readonly property bool on: DiskUsage.sort === modelData
        text: modelData + (on ? " ↓" : "")
        color: on ? Pal.subtext1 : Pal.overlay1
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: DiskUsage.setSort(parent.modelData) }
      }
    }
    Mono {
      text: (DiskUsage.apparent ? "[x]" : "[ ]") + " apparent"
      color: DiskUsage.apparent ? Pal.yellow : Pal.overlay1
      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: DiskUsage.toggleApparent() }
    }
  }

  // ---- list and treemap ----
  RowLayout {
    Layout.fillWidth: true
    Layout.fillHeight: true
    spacing: 18

    ColumnLayout {
      Layout.fillWidth: false
      Layout.fillHeight: true
      Layout.preferredWidth: Math.round(view.width * 0.54)
      spacing: 0

      Item {
        Layout.fillWidth: true
        Layout.preferredHeight: 26
        Row {
          anchors { left: parent.left; leftMargin: 104; verticalCenter: parent.verticalCenter }
          spacing: 10
          PhIcon { name: "arrow-elbow-left-up"; font.pixelSize: 13; color: view.atTop ? Pal.surface2 : Pal.overlay1 }
          Mono { text: view.atTop ? "top of this scan" : "../"; color: view.atTop ? Pal.surface2 : Pal.overlay1 }
        }
        MouseArea { anchors.fill: parent; enabled: !view.atTop; cursorShape: Qt.PointingHandCursor; onClicked: DiskUsage.goUp() }
      }

      ListView {
        id: list
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: DiskUsage.rows
        function follow() {
          const i = DiskUsage.rows.findIndex(r => r.name === DiskUsage.sel);
          if (i >= 0) positionViewAtIndex(i, ListView.Contain);
        }
        onModelChanged: Qt.callLater(follow)
        Connections { target: DiskUsage; function onSelChanged() { list.follow(); } }
        footer: Mono {
          visible: !!view.listing && (view.listing.more > 0 || view.listing.rows.length === 0)
          height: visible ? 30 : 0
          leftPadding: 14
          verticalAlignment: Text.AlignVCenter
          color: Pal.overlay1
          text: !view.listing ? "" : view.listing.more > 0 ? "+ " + D.count(view.listing.more) + " smaller ones not listed" : "empty"
        }

        delegate: Item {
          id: line
          required property var modelData
          readonly property bool on: DiskUsage.sel === modelData.name
          readonly property bool marked: DiskUsage.marked.indexOf(modelData.name) >= 0
          readonly property color tint: Pal[D.colorName(modelData.cat || "other")]
          readonly property real bytes: DiskUsage.apparent ? modelData.asize : modelData.size
          readonly property var tag: D.rowTag(modelData)
          width: ListView.view.width
          height: 29

          Rectangle {
            anchors { fill: parent; leftMargin: 4; rightMargin: 4 }
            radius: Globals.eyeCandyOff ? 0 : 6
            color: line.on ? Pal.track : line.marked ? Qt.rgba(Pal.red.r, Pal.red.g, Pal.red.b, 0.08) : area.containsMouse ? Pal.surface1 : "transparent"
            Rectangle { visible: line.on; width: 2; height: parent.height; color: line.tint }
          }
          RowLayout {
            anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
            spacing: 12
            Mono {
              Layout.preferredWidth: 68
              horizontalAlignment: Text.AlignRight
              color: line.on ? Pal.subtext1 : Pal.overlay2
              text: D.fmt(line.bytes)
            }
            Rectangle {
              Layout.preferredWidth: 76
              Layout.preferredHeight: 8
              radius: 2
              color: Pal.surface1
              Rectangle {
                width: view.whole > 0 ? Math.max(1, parent.width * Math.min(1, line.bytes / view.whole)) : 0
                height: parent.height
                radius: 2
                color: line.tint
                opacity: line.on ? 1 : 0.75
              }
            }
            Mono { Layout.preferredWidth: 36; horizontalAlignment: Text.AlignRight; font.pixelSize: 11; color: Pal.overlay1; text: D.percent(line.bytes, view.whole) }
            PhIcon {
              name: line.marked ? "check-square" : line.modelData.dir ? "folder" : "file"
              fill: line.marked || line.modelData.dir
              font.pixelSize: 14
              color: line.marked ? Pal.red : line.modelData.dir ? line.tint : Pal.overlay2
            }
            Mono {
              Layout.fillWidth: true
              elide: Text.ElideMiddle
              textFormat: Text.PlainText
              color: line.on ? Pal.subtext1 : Pal.overlay2
              text: line.modelData.name + (line.modelData.dir ? "/" : "")
            }
            Mono { visible: text !== ""; font.pixelSize: 11; text: line.tag.text; color: line.tag.color === "muted" ? Pal.overlay1 : Pal[line.tag.color] }
            Mono {
              Layout.preferredWidth: 48
              horizontalAlignment: Text.AlignRight
              font.pixelSize: 11
              color: Pal.surface2
              text: line.modelData.dir ? D.shortCount(line.modelData.items - 1) : ""
            }
          }
          MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: DiskUsage.sel = line.modelData.name
            onDoubleClicked: DiskUsage.enter(line.modelData.name)
          }
        }
      }
    }

    ColumnLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 8
      RowLayout {
        Layout.fillWidth: true
        Mono { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; color: Pal.overlay1; text: D.tilde(DiskUsage.path, DiskUsage.home) + " as space" }
        Mono { text: "click to go in"; color: Pal.overlay1 }
      }
      TreeMap { Layout.fillWidth: true; Layout.fillHeight: true }
    }
  }

  // ---- the selection ----
  Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Pal.surface1 }
  RowLayout {
    Layout.fillWidth: true
    Layout.preferredHeight: 46
    spacing: 12
    ColumnLayout {
      Layout.fillWidth: true
      spacing: 2
      RowLayout {
        spacing: 10
        Mono { Layout.fillWidth: true; Layout.maximumWidth: implicitWidth; elide: Text.ElideMiddle; textFormat: Text.PlainText; font.pixelSize: 14; text: view.row ? view.row.path : "" }
        Mono { visible: !!view.row; font.weight: Font.Medium; text: view.row ? D.fmt(view.row.size) : "" }
        Mono { visible: !!view.row; color: Pal.overlay1; text: !view.row ? "" : "· " + (view.row.dir ? D.count(view.row.items - 1) + " items" : "1 file") }
        Item { Layout.fillWidth: true }
      }
      Mono {
        readonly property var about: D.note(view.row)
        Layout.fillWidth: true
        elide: Text.ElideRight
        text: about.text
        color: about.color === "muted" ? Pal.overlay1 : Pal[about.color]
      }
    }
    DuButton { visible: view.inNix; icon: "broom"; text: "purge old generations"; tint: Pal.teal; onClicked: DiskUsage.purge() }
    DuButton { visible: view.inNix; icon: "info"; text: "why it’s big"; onClicked: DiskUsage.askNix() }
    DuButton { visible: !!view.row && !view.inNix; icon: "folder-open"; text: "open in Files"; onClicked: DiskUsage.openInFiles() }
    DuButton { visible: !!view.row && !view.inNix; icon: "terminal-window"; text: "Ghostty here"; onClicked: DiskUsage.openShell() }
    DuButton { visible: !!view.row && !view.inNix; icon: "trash"; text: "Trash"; tint: Pal.red; off: DiskUsage.removing; onClicked: DiskUsage.askRemove(false) }
  }
  RowLayout {
    Layout.fillWidth: true
    spacing: 12
    Hints {
      Layout.fillWidth: true
      items: [["j k", "move"], ["l ⏎", "in"], ["h ⌫", "out"], ["d", "trash"], ["D", "delete"], ["space", "mark"], ["s n C", "sort"],
              ["a", "apparent"], ["i", "info"], ["o", "Files"], ["b", "shell"], ["r", "rescan"], ["q", "close"]]
    }
    Mono {
      color: DiskUsage.rescanning ? Pal.blue : Pal.overlay1
      text: !DiskUsage.summary ? "" : DiskUsage.rescanning ? "rescanning…" : "scanned " + D.ago(DiskUsage.summary.time, Date.now() / 1000) + " · ncdu"
    }
  }
}
