import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Lan.js" as L

// Everything on the network as a plain list: the ones that answered, then
// the ones seen before that are not here now.
Box {
  id: box
  padTop: 12
  padSide: 6
  padBottom: 8
  legend: "devices"
  legendColor: Pal.blue
  rightLegend: NetScan.upCount + " up"

  readonly property var rows: {
    const out = [];
    let seenGone = false;
    for (const h of NetScan.shown) {
      if (!h.up && !seenGone) { seenGone = true; out.push({ divider: true }); }
      // While the arm is out, only what it has passed is listed.
      if (NetScan.sweeping && !h.you && !(NetScan.angles[h.mac] <= NetScan.arm)) continue;
      out.push({ h: h });
    }
    return out;
  }

  Rectangle {
    visible: NetScan.filtering || NetScan.filter !== ""
    Layout.fillWidth: true
    Layout.leftMargin: 2
    Layout.rightMargin: 2
    Layout.bottomMargin: 6
    implicitHeight: 24
    color: Pal.mantle
    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: NetScan.filtering ? Pal.blue : Pal.surface2 }
    Row {
      anchors { left: parent.left; leftMargin: 8; verticalCenter: parent.verticalCenter }
      spacing: 8
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "magnifying-glass"; color: Pal.overlay1; font.pixelSize: 12 }
      Mono { id: ftext; textFormat: Text.PlainText; text: NetScan.filter; color: Pal.subtext1 }
      Rectangle { visible: NetScan.filtering; anchors.verticalCenter: parent.verticalCenter; width: 7; height: 14; color: Pal.blue }
    }
  }

  ListView {
    id: list
    Layout.fillWidth: true
    Layout.preferredHeight: Math.min(contentHeight, 24 * 12)
    interactive: contentHeight > height
    clip: true
    spacing: 1
    model: box.rows
    currentIndex: box.rows.findIndex(r => r.h && r.h.mac === NetScan.sel)
    onCurrentIndexChanged: if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain)

    delegate: Item {
      id: row
      required property var modelData
      readonly property var h: modelData.h
      readonly property bool on: !!h && NetScan.sel === h.mac
      width: list.width
      height: 24

      Row {
        visible: row.modelData.divider === true
        anchors { left: parent.left; right: parent.right; leftMargin: 8; rightMargin: 8; verticalCenter: parent.verticalCenter }
        spacing: 8
        Mono { id: dl; text: "not here now"; color: Pal.overlay1; font.pixelSize: 12 }
        Rectangle { anchors.verticalCenter: parent.verticalCenter; width: parent.width - dl.implicitWidth - 8; height: 1; color: Pal.track }
      }

      Rectangle {
        visible: !!row.h
        anchors.fill: parent
        radius: 2
        color: row.on ? Pal.track : "transparent"
        Rectangle { visible: row.on; width: 2; height: parent.height; color: Pal.blue }
        Mono {
          x: 12
          anchors.verticalCenter: parent.verticalCenter
          font.pixelSize: 10
          text: row.h && !row.h.up ? "○" : "●"
          color: !row.h ? "transparent" : !row.h.up ? Pal.overlay0 : row.h.you ? Pal.blue : row.h.new ? Pal.yellow : Pal.green
        }
        Mono { x: 28; width: 38; anchors.verticalCenter: parent.verticalCenter; text: row.h ? row.h.short : ""; color: Pal.overlay1 }
        Mono {
          x: 74
          width: parent.width - 74 - 54
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: row.h ? L.shown(row.h) : ""
          font.italic: !!row.h && !L.label(row.h)
          color: !row.h ? "transparent" : row.on ? Pal.text : !row.h.up ? Pal.overlay1 : L.label(row.h) ? Pal.subtext1 : Pal.overlay2
        }
        Mono {
          anchors { right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
          font.pixelSize: 12
          color: Pal.overlay1
          text: !row.h || !row.h.up ? "" : row.h.you ? "you" : row.h.ping + " ms"
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: NetScan.select(row.h.mac) }
      }
    }
  }
}
