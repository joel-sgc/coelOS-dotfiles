import QtQuick
import "../widgets"

// Wheel scrolling that coasts after the wheel stops, and a thin draggable scrollbar, for a
// ListView or GridView. Touchpads keep the view's own flick. Anchor it over the view.
Item {
  id: scroller
  required property Flickable view

  readonly property real lo: view.originY
  readonly property real hi: Math.max(lo, view.originY + view.contentHeight - view.height)
  readonly property bool needed: hi > lo

  property real velocity: 0       // px/s
  property real placed: -1        // where the glide last put the view, to notice anyone else moving it

  readonly property real notch: 110   // px per wheel click
  readonly property real settle: 0.22 // s, for wheel clicks
  readonly property real slow: 1000         // px/s: a touchpad scroll slower than this just stops

  width: 10
  Component.onCompleted: { view.flickDeceleration = 4000; view.maximumFlickVelocity = 12000; }
  anchors { right: view.right; top: view.top; bottom: view.bottom }
  z: 20

  // Any device: Wayland may call a plain wheel something other than a mouse. Notched wheels
  // add a push that glides out. Smooth ones (touchpads) move the view, and the speed of the
  // last moment is what keeps it gliding once the fingers lift.
  property var trail: []          // [time ms, contentY] of recent smooth moves
  // (A MouseArea, not a WheelHandler: on this setup the handler never saw a touchpad's events.)
  MouseArea {
    parent: scroller.view
    anchors.fill: parent
    acceptedButtons: Qt.NoButton
    onWheel: (e) => {
      e.accepted = true;
      if (!scroller.needed) return;
      const v = scroller.view;
      if (glide.running && Math.abs(v.contentY - scroller.placed) > 1) scroller.velocity = 0;
      // Wayland fills pixelDelta even for a notched wheel (a few px per click): whole 120s are a wheel.
      const notched = e.angleDelta.y !== 0 && e.angleDelta.y % 120 === 0;
      if (notched) {
        v.cancelFlick();
        scroller.velocity += -e.angleDelta.y / 120 * scroller.notch / scroller.settle;
        scroller.placed = v.contentY;
        glide.start();
        return;
      }
      glide.stop();
      v.cancelFlick();
      scroller.velocity = 0;
      const dy = e.pixelDelta.y !== 0 ? e.pixelDelta.y : e.angleDelta.y / 120 * scroller.notch;
      const y = Math.max(scroller.lo, Math.min(scroller.hi, v.contentY - dy));
      v.contentY = y;
      scroller.placed = y;
      const now = Date.now();
      scroller.trail = scroller.trail.filter(t => now - t[0] < 250).concat([[now, y]]);
      coast.restart();
    }
  }
  Timer {
    id: coast
    interval: 45
    onTriggered: {
      const t = scroller.trail;
      scroller.trail = [];
      if (t.length < 2) return;
      const span = t[t.length - 1][0] - t[0][0];
      if (span < 10) return;
      // Only a flick coasts, by the view's own kinetic scrolling (flickDeceleration below): the
      // faster the flick, the disproportionately further it goes.
      const v = (t[t.length - 1][1] - t[0][1]) / span * 1000;
      if (Math.abs(v) < scroller.slow) return;
      scroller.view.flick(0, -v);
    }
  }

  FrameAnimation {
    id: glide
    onTriggered: {
      const v = scroller.view;
      if (Math.abs(v.contentY - scroller.placed) > 1) { scroller.velocity = 0; stop(); return; }   // keys or the bar took over
      const dt = Math.min(frameTime, 0.05);
      const y = Math.max(scroller.lo, Math.min(scroller.hi, v.contentY + scroller.velocity * dt));
      v.contentY = y;
      scroller.placed = y;
      scroller.velocity *= Math.exp(-dt / scroller.settle);
      if (Math.abs(scroller.velocity) < 8 || y === scroller.lo || y === scroller.hi) { scroller.velocity = 0; stop(); }
    }
  }

  Rectangle {
    id: thumb
    visible: scroller.needed
    width: grab.active || hoverThumb.hovered ? 8 : 4
    radius: width / 2
    anchors.right: parent.right
    anchors.rightMargin: 2
    color: grab.active ? Pal.overlay0 : Pal.surface2
    opacity: grab.active || hoverThumb.hovered || glide.running || scroller.view.moving ? 1 : 0.55
    Behavior on opacity { NumberAnimation { duration: 150 } }
    Behavior on width { NumberAnimation { duration: 100 } }

    readonly property real travel: Math.max(1, scroller.height - height)
    height: Math.max(28, scroller.height * scroller.view.height / Math.max(1, scroller.view.contentHeight))
    Binding on y {
      when: !grab.active
      value: scroller.needed ? (scroller.view.contentY - scroller.lo) / (scroller.hi - scroller.lo) * thumb.travel : 0
    }

    Item {
      id: hit
      anchors { fill: parent; leftMargin: -6; rightMargin: -2 }
      HoverHandler { id: hoverThumb }
      DragHandler {
        id: grab
        target: thumb
        xAxis.enabled: false
        yAxis { minimum: 0; maximum: thumb.travel }
        dragThreshold: 0
        grabPermissions: PointerHandler.CanTakeOverFromAnything   // the selection box must not take it
        onActiveChanged: if (active) { scroller.velocity = 0; glide.stop(); scroller.view.cancelFlick(); }
        onTranslationChanged: if (active) scroller.view.contentY = scroller.lo + thumb.y / thumb.travel * (scroller.hi - scroller.lo);
      }
    }
  }
}
