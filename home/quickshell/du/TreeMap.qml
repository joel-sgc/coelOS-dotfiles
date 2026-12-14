import QtQuick
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// The current folder as space: its biggest children and one "N more" tile.
Rectangle {
  id: map
  color: Pal.crust
  radius: Globals.eyeCandyOff ? 0 : 6
  clip: true

  Repeater {
    model: D.squarify(D.tiles(DiskUsage.listing, DiskUsage.apparent), map.width, map.height)
    Rectangle {
      id: tile
      required property var modelData
      readonly property color tint: modelData.more ? Pal.surface2 : Pal[D.colorName(modelData.cat || "other")]
      readonly property bool on: !modelData.more && DiskUsage.sel === modelData.name
      readonly property bool small: width < 68 || height < 34
      x: modelData.x + 1
      y: modelData.y + 1
      width: Math.max(0, modelData.w - 2)
      height: Math.max(0, modelData.h - 2)
      radius: Globals.eyeCandyOff ? 0 : 4
      color: Qt.rgba(tint.r, tint.g, tint.b, on ? 0.33 : area.containsMouse ? 0.27 : 0.16)
      border.width: on ? 2 : 1
      border.color: Qt.rgba(tint.r, tint.g, tint.b, on ? 1 : 0.4)
      clip: true

      Column {
        visible: !tile.small
        anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 8; rightMargin: 8; topMargin: 6 }
        Row {
          spacing: 6
          PhIcon { name: tile.modelData.dir ? "folder" : "file"; fill: !!tile.modelData.dir; color: tile.tint; font.pixelSize: 12 }
          Mono { width: Math.min(implicitWidth, tile.width - 34); text: tile.modelData.name; textFormat: Text.PlainText; elide: Text.ElideRight }
        }
        Mono { color: tile.tint; text: D.fmt(tile.modelData.v) }
      }
      MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: !tile.modelData.more
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          DiskUsage.sel = tile.modelData.name;
          if (tile.modelData.dir && tile.modelData.flag !== "skipped") DiskUsage.go(tile.modelData.path);
        }
      }
    }
  }
}
