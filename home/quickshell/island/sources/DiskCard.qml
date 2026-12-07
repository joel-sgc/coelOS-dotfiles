import QtQuick
import "../../services"
import ".."
import "../Parts.js" as P
import "../../du/Du.js" as D

// A hidden scan's card: what is being measured, size so far, open or cancel.
Column {
  property var source
  property var engine
  property var screen
  property var entry

  readonly property var p: DiskUsage.progress || ({ size: 0, files: 0 })
  width: 360
  spacing: 8

  CardHead { width: parent.width; icon: "chart-pie-slice"; tint: P.C.bl; title: "Disk scan"; sub: "· " + D.tilde(DiskUsage.scanPath, DiskUsage.home) }
  Text { text: D.fmt(p.size) + " · " + D.count(p.files) + " files so far"; font.family: "JetBrains Mono"; font.pixelSize: 12; color: P.C.fg }
  Row {
    spacing: 6
    IslandButton { text: "open"; onClicked: { engine.closeCard(); DiskUsage.openModal(); } }
    IslandButton { text: "cancel"; tint: P.C.red; onClicked: DiskUsage.cancelScan() }
  }
}
