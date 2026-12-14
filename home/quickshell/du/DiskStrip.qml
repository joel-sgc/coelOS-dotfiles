import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// The filesystem bar, coloured by what is using it. For a folder it is that
// folder's share, split by category.
Column {
  id: strip
  spacing: 7

  readonly property var s: DiskUsage.summary
  readonly property var disk: s ? s.disk : null
  // A scan of a whole filesystem is drawn against the drive; a folder against itself.
  readonly property bool wholeFs: !!s && !!disk && (s.root === "/" || s.root === DiskUsage.home || s.root === disk.mounted)
  readonly property real scale: !s || !disk ? 1 : wholeFs ? Math.max(1, disk.total) : Math.max(1, s.size)
  readonly property var names: ({ games: "games", containers: "containers", apps: "apps", dev: "projects", media: "media",
                                  cache: "caches", build: "build output", nix: "nix", downloads: "downloads", trash: "trash", other: "other" })

  RowLayout {
    width: parent.width
    spacing: 12
    PhIcon { name: strip.wholeFs ? "hard-drive" : "folder-open"; color: Pal.blue; font.pixelSize: 15 }
    Mono {
      textFormat: Text.PlainText
      text: !strip.disk ? "" : strip.wholeFs ? strip.disk.name : D.tilde(strip.s.root, DiskUsage.home)
    }
    Mono {
      textFormat: Text.PlainText
      color: Pal.overlay1
      text: !strip.disk ? "" : strip.wholeFs ? "· " + strip.disk.fstype + " · mounted at " + strip.disk.mounted : "· on " + strip.disk.name
    }
    Item { Layout.fillWidth: true }
    Mono {
      text: !strip.disk ? "" : strip.wholeFs ? D.fmt(strip.disk.used) : D.fmt(strip.s.size)
    }
    Mono {
      color: Pal.overlay1
      text: !strip.disk ? "" : strip.wholeFs ? "used of " + D.fmt(strip.disk.total) + " ·"
        : "· " + D.percent(strip.s.size, strip.disk.total) + " of the drive ·"
    }
    Mono { color: Pal.green; text: strip.disk ? D.fmt(strip.disk.free) + " free" : "" }
  }

  Rectangle {
    width: parent.width
    height: 10
    radius: Globals.eyeCandyOff ? 0 : 3
    color: Pal.surface1
    clip: true
    Row {
      height: parent.height
      Repeater {
        model: strip.s ? strip.s.segments : []
        Rectangle {
          required property var modelData
          width: Math.max(0, strip.width * modelData[1] / strip.scale)
          height: 10
          color: Pal[D.colorName(modelData[0])]
          opacity: 0.8
          Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: Pal.base }
        }
      }
      Rectangle {
        visible: strip.wholeFs && DiskUsage.freed > 0
        width: visible ? strip.width * DiskUsage.freed / strip.scale : 0
        height: 10
        color: Pal.green
        opacity: 0.35
      }
    }
  }

  Flow {
    width: parent.width
    spacing: 14
    Repeater {
      model: strip.s ? strip.s.segments : []
      Row {
        required property var modelData
        spacing: 6
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 8; height: 8; radius: 2; color: Pal[D.colorName(modelData[0])] }
        Mono { font.pixelSize: 11; color: Pal.overlay1; text: strip.names[modelData[0]] || modelData[0] }
        Mono { font.pixelSize: 11; color: Pal.overlay2; text: D.fmt(modelData[1]) }
      }
    }
    Mono { visible: DiskUsage.freed > 0; font.pixelSize: 11; color: Pal.green; text: "+ " + D.fmt(DiskUsage.freed) + " freed this session" }
  }
}
