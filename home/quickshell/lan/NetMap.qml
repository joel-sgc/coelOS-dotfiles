import QtQuick
import ".."
import "../services"
import "../widgets"
import "Lan.js" as L

// The map: this computer in the middle, every other device around it in
// address order, further out the slower it answered. example/Network Scan.dc.html.
Item {
  id: map
  width: 940
  height: 800

  readonly property real cx: 470
  readonly property real cy: 396
  readonly property real r0: 150
  readonly property real r1: 336
  readonly property bool candy: !Globals.eyeCandyOff
  readonly property var placed: L.place(NetScan.hosts, cx, cy, r0, r1)
  readonly property var me: NetScan.hosts.find(h => h.you) || null

  // The backdrop, the three ms rings, the lines to every node and the arm's wedge.
  Canvas {
    id: back
    anchors.fill: parent
    renderTarget: Canvas.FramebufferObject
    property var placedNow: map.placed
    property real armNow: NetScan.arm
    property bool sweepNow: NetScan.sweeping
    property string selNow: NetScan.sel
    onPlacedNowChanged: requestPaint()
    onArmNowChanged: requestPaint()
    onSweepNowChanged: requestPaint()
    onSelNowChanged: requestPaint()

    onPaint: {
      const g = getContext("2d");
      g.reset();
      const bg = g.createRadialGradient(map.cx, map.cy, 0, map.cx, map.cy, 0.62 * Math.max(width, height) * 0.9);
      bg.addColorStop(0, Pal.surface0.toString());
      bg.addColorStop(1, Pal.mantle.toString());
      g.fillStyle = bg;
      g.fillRect(0, 0, width, height);

      g.font = "10.5px 'JetBrains Mono'";
      g.textAlign = "center";
      for (const ms of [2, 10, 50]) {
        const r = L.radius(ms, map.r0, map.r1);
        g.beginPath();
        g.setLineDash(ms === 50 ? [] : [2, 5]);
        g.lineWidth = 1;
        g.strokeStyle = Pal.track.toString();
        g.arc(map.cx, map.cy, r, 0, 2 * Math.PI);
        g.stroke();
        g.fillStyle = Pal.overlay0.toString();
        g.fillText(ms + " ms", map.cx, map.cy - r - 5);
      }

      for (const p of placedNow) {
        if (!L.found(p, sweepNow, armNow)) continue;
        const on = p.h.mac === selNow;
        g.beginPath();
        g.setLineDash(p.h.up ? [] : [3, 5]);
        g.lineWidth = on ? 1.5 : 1;
        g.strokeStyle = (on ? Pal.blue : p.h.up ? Pal.surface2 : Pal.track).toString();
        g.moveTo(map.cx + p.ux * 34, map.cy + p.uy * 34);
        g.lineTo(map.cx + p.ux * (p.r - 22), map.cy + p.uy * (p.r - 22));
        g.stroke();
      }

      if (sweepNow) {
        const th = (armNow - 90) * Math.PI / 180;
        const wedge = g.createConicalGradient(map.cx, map.cy, th - 40 * Math.PI / 180);
        wedge.addColorStop(0, Qt.rgba(0.38, 0.69, 0.94, 0).toString());
        wedge.addColorStop(40 / 360, Qt.rgba(0.38, 0.69, 0.94, 0.13).toString());
        wedge.addColorStop(40.2 / 360, Qt.rgba(0.38, 0.69, 0.94, 0).toString());
        g.setLineDash([]);
        g.fillStyle = wedge;
        g.beginPath();
        g.arc(map.cx, map.cy, map.r1 + 24, 0, 2 * Math.PI);
        g.lineTo(map.cx, map.cy);
        g.fill();
        g.beginPath();
        g.lineWidth = 1.5;
        g.strokeStyle = Pal.blue.toString();
        g.moveTo(map.cx, map.cy);
        g.lineTo(map.cx + Math.cos(th) * (map.r1 + 24), map.cy + Math.sin(th) * (map.r1 + 24));
        g.stroke();
      }
    }
  }

  Repeater {
    model: map.placed
    delegate: Item {
      id: node
      required property var modelData
      readonly property var h: modelData.h
      readonly property bool on: NetScan.sel === h.mac
      readonly property bool gone: !h.up
      readonly property bool fresh: h.new
      readonly property bool named: L.label(h) !== ""
      readonly property bool here: L.found(modelData, NetScan.sweeping, NetScan.arm)
      readonly property color ring: on ? Pal.blue : fresh ? Pal.yellow : gone ? Pal.overlay0 : h.gw ? Pal.teal : Pal.surface2
      readonly property color ink: on ? Pal.blue : fresh ? Pal.yellow : gone ? Pal.overlay1 : h.gw ? Pal.teal : named ? Pal.subtext1 : Pal.overlay2

      x: modelData.x - 20
      y: modelData.y - 20
      width: 40
      height: 40
      opacity: here ? 1 : 0
      scale: here || !map.candy ? 1 : 0.6
      Behavior on opacity { enabled: map.candy; NumberAnimation { duration: 260; easing.type: Easing.BezierSpline; easing.bezierCurve: [0, 0, 0.2, 1, 1, 1] } }
      Behavior on scale { enabled: map.candy; NumberAnimation { duration: 260; easing.type: Easing.BezierSpline; easing.bezierCurve: [0, 0, 0.2, 1, 1, 1] } }
      Behavior on x { enabled: map.candy && !NetScan.sweeping; NumberAnimation { duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }
      Behavior on y { enabled: map.candy && !NetScan.sweeping; NumberAnimation { duration: 240; easing.type: Easing.BezierSpline; easing.bezierCurve: [0.2, 0, 0, 1, 1, 1] } }

      Rectangle {
        visible: node.on
        anchors.fill: parent
        anchors.margins: -7
        radius: width / 2
        color: "transparent"
        border.width: 1
        border.color: Qt.alpha(Pal.blue, 0.33)
      }
      Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: node.gone ? Pal.mantle : Pal.base
        border.width: node.on || node.fresh ? 2 : 1
        border.color: node.ring
        PhIcon {
          anchors.centerIn: parent
          name: L.icon(node.h)
          color: node.ink
          font.pixelSize: 17
          opacity: node.gone ? 0.7 : 1
        }
      }

      // The label sits radially outside the node, so it never points back into the crowd.
      Item {
        id: lab
        readonly property real ux: node.modelData.ux
        readonly property real uy: node.modelData.uy
        width: Math.max(nameText.implicitWidth, subText.implicitWidth)
        height: nameText.implicitHeight + subText.implicitHeight
        x: 20 + ux * 27 + (ux - 1) * 0.5 * width
        y: 20 + uy * 27 + (uy - 1) * 0.5 * height
        function slot(w) { return ux > 0.3 ? 0 : ux < -0.3 ? width - w : (width - w) / 2; }
        Mono {
          id: nameText
          x: lab.slot(implicitWidth)
          textFormat: Text.PlainText
          text: L.shown(node.h)
          font.italic: !node.named
          color: node.on ? Pal.text : node.gone ? Pal.overlay1 : node.named ? Pal.subtext1 : Pal.overlay2
        }
        Mono {
          id: subText
          x: lab.slot(implicitWidth)
          y: nameText.implicitHeight
          font.pixelSize: 11
          color: node.fresh ? Pal.yellow : Pal.overlay1
          text: node.h.short + (node.gone ? " · gone" : node.fresh ? " · new" : node.h.gw ? " · gateway" : "")
        }
      }

      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: NetScan.select(node.h.mac) }
    }
  }

  // this computer
  Item {
    x: map.cx - 30
    y: map.cy - 30
    width: 60
    height: 60
    visible: !!map.me
    Rectangle {
      visible: NetScan.sel === (map.me ? map.me.mac : "")
      anchors.fill: parent
      anchors.margins: -7
      radius: width / 2
      color: "transparent"
      border.width: 1
      border.color: Qt.alpha(Pal.blue, 0.33)
    }
    Rectangle {
      anchors.fill: parent
      radius: width / 2
      color: Pal.blue
      PhIcon { anchors.centerIn: parent; name: "laptop"; fill: true; color: Pal.base; font.pixelSize: 24 }
    }
    Column {
      anchors.horizontalCenter: parent.horizontalCenter
      y: 70
      Mono { anchors.horizontalCenter: parent.horizontalCenter; color: Pal.text; text: map.me ? map.me.name : "" }
      Mono { anchors.horizontalCenter: parent.horizontalCenter; font.pixelSize: 11; color: Pal.overlay1; text: (map.me ? map.me.short : "") + " · you" }
    }
    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: if (map.me) NetScan.select(map.me.mac) }
  }

  Row {
    anchors { left: parent.left; leftMargin: 16; bottom: parent.bottom; bottomMargin: 12 }
    spacing: 18
    Row {
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "arrows-clockwise"; color: Pal.overlay0; font.pixelSize: 12 }
      Mono { text: "around · address order"; color: Pal.overlay1; font.pixelSize: 12 }
    }
    Row {
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "arrows-out-line-horizontal"; color: Pal.overlay0; font.pixelSize: 12 }
      Mono { text: "out · slower to answer"; color: Pal.overlay1; font.pixelSize: 12 }
    }
    Row {
      spacing: 6
      Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: "transparent"; border.width: 2; border.color: Pal.yellow }
      Mono { text: "new"; color: Pal.overlay1; font.pixelSize: 12 }
    }
    Row {
      spacing: 6
      Rectangle { anchors.verticalCenter: parent.verticalCenter; width: 10; height: 10; radius: 5; color: "transparent"; border.width: 2; border.color: Pal.overlay0 }
      Mono { text: "not here now"; color: Pal.overlay1; font.pixelSize: 12 }
    }
  }
}
