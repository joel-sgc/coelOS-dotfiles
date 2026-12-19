import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Lan.js" as L

// The selected device: what is known about it, and what the keys do to it.
Box {
  id: card
  readonly property var h: NetScan.current
  readonly property bool gone: !!h && !h.up
  readonly property var status: !h ? ["", Pal.overlay1]
    : gone ? ["○ gone since " + L.when(h.last, NetScan.now), Pal.peach]
    : h.new ? ["new", Pal.yellow]
    : h.you ? ["this computer", Pal.blue]
    : ["● up", Pal.green]

  visible: !!h
  padTop: 14
  padBottom: 10
  padSide: 12
  legend: h ? L.shown(h) : ""
  legendColor: h && h.gw ? Pal.teal : Pal.subtext1
  rightLegend: status[0]
  rightColor: status[1]

  GridLayout {
    Layout.fillWidth: true
    columns: 2
    columnSpacing: 12
    rowSpacing: 5

    Mono { text: "name"; color: Pal.overlay1 }
    Item {
      Layout.fillWidth: true
      implicitHeight: 22
      Row {
        visible: !NetScan.naming
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        Mono {
          textFormat: Text.PlainText
          text: card.h && L.label(card.h) ? L.label(card.h) : "none yet"
          color: card.h && L.label(card.h) ? Pal.text : Pal.overlay1
          font.italic: !(card.h && L.label(card.h))
        }
        Mono { font.pixelSize: 11; color: Pal.overlay1; text: card.h ? L.source(card.h) : "" }
      }
      Rectangle {
        visible: NetScan.naming
        anchors.fill: parent
        color: Pal.mantle
        Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Pal.blue }
        Row {
          anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
          spacing: 1
          Mono { textFormat: Text.PlainText; text: NetScan.draft; color: Pal.subtext1 }
          Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 7; height: 14; color: Pal.blue }
        }
      }
    }

    Mono { text: "address"; color: Pal.overlay1 }
    Mono { text: card.h ? card.h.ip : ""; color: Pal.subtext1 }
    Mono { text: "mac"; color: Pal.overlay1 }
    Mono { text: card.h ? card.h.mac : ""; color: Pal.subtext1 }
    Mono { text: "vendor"; color: Pal.overlay1 }
    Mono {
      Layout.fillWidth: true
      elide: Text.ElideRight
      textFormat: Text.PlainText
      text: !card.h ? "" : card.h.priv ? "private address (randomised)" : card.h.vendor || "unknown"
      color: card.h && (card.h.priv || !card.h.vendor) ? Pal.overlay1 : Pal.subtext1
    }
    Mono { text: "answered"; color: Pal.overlay1 }
    Mono {
      text: !card.h || card.gone || card.h.you ? "—" : card.h.ping + " ms"
      color: card.h && card.h.ping > 40 ? Pal.peach : Pal.subtext1
    }
    Mono { text: "first seen"; color: Pal.overlay1 }
    Mono { text: card.h && !card.h.you ? L.when(card.h.first, NetScan.now) : "—"; color: Pal.subtext1 }
  }

  Rectangle { Layout.fillWidth: true; Layout.topMargin: 12; Layout.preferredHeight: 1; color: Pal.track }
  Flow {
    Layout.fillWidth: true
    Layout.topMargin: 6
    spacing: 4
    visible: !NetScan.naming
    Repeater {
      model: {
        const out = [];
        if (!card.h) return out;
        if (card.gone) out.push(NetScan.waking === card.h.mac ? ["", "waking…", "wake", Pal.green] : ["w", "ake", "wake", Pal.green]);
        out.push(["c", "opy ip", "copyIp", Pal.subtext1], ["m", "ac", "copyMac", Pal.subtext1]);
        if (!card.h.you) out.push(["n", "ame", "name", Pal.subtext1]);
        if (card.gone) out.push(["x", " forget", "forget", Pal.red]);
        return out;
      }
      delegate: Item {
        id: act
        required property var modelData
        implicitWidth: actRow.implicitWidth + 12
        implicitHeight: 22
        Rectangle { anchors.fill: parent; radius: 2; color: area.containsMouse ? Pal.surface2 : "transparent" }
        Row {
          id: actRow
          anchors.centerIn: parent
          Mono { visible: act.modelData[0] !== ""; text: "["; color: act.modelData[3] }
          Mono { visible: act.modelData[0] !== ""; text: act.modelData[0]; color: Pal.yellow }
          Mono { visible: act.modelData[0] !== ""; text: "]"; color: act.modelData[3] }
          Mono { text: act.modelData[1]; color: act.modelData[3] }
        }
        MouseArea {
          id: area
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: NetScan[act.modelData[2]]()
        }
      }
    }
  }
  Mono {
    visible: NetScan.naming
    Layout.topMargin: 6
    text: "type a name · ⏎ save · esc cancel"
    color: Pal.overlay1
  }
}
