import QtQuick
import "../widgets"
import "Files.js" as F

// Selecting by dragging a box from empty space (what belongs to an item is dragged out
// instead: see FileHandle's grip). Ctrl or shift adds to what was selected. The view
// scrolls by itself when the pointer reaches its top or bottom. Goes inside the
// ListView or GridView it selects in.
Item {
  id: band
  required property var browser
  required property var view        // the ListView / GridView
  required property var layout      // what F.bandHits needs to know where the items are

  property point from: Qt.point(0, 0)   // in the view's content, from its first item
  property point to: Qt.point(0, 0)
  property point pointer: Qt.point(0, 0)  // in the window
  property var base: ({})                 // what was selected before (ctrl, shift)
  readonly property bool active: drag.active

  function contentPoint(scene) {
    const p = view.contentItem.mapFromItem(null, scene.x, scene.y);
    return Qt.point(p.x - view.originX, p.y - view.originY);
  }

  function update() {
    to = contentPoint(pointer);
    browser.bandSelect(F.bandHits(layout, view.count, { x0: from.x, y0: from.y, x1: to.x, y1: to.y }), base);
  }

  DragHandler {
    id: drag
    parent: band.view
    target: null
    enabled: band.browser.multi && band.browser.renaming === "" && !band.browser.gripPressed
    acceptedButtons: Qt.LeftButton
    acceptedModifiers: Qt.KeyboardModifierMask   // any: ctrl and shift add
    dragThreshold: 6
    onActiveChanged: {
      if (active) {
        const adds = (centroid.modifiers & (Qt.ControlModifier | Qt.ShiftModifier)) !== 0;
        band.base = adds ? band.browser.bandBase() : ({});
        band.from = band.contentPoint(centroid.scenePressPosition);
        band.pointer = centroid.scenePosition;
        band.update();
      } else band.browser.bandDone();
    }
    onCentroidChanged: if (active) { band.pointer = centroid.scenePosition; band.update(); }
  }

  // near an edge (or past it): scroll that way, faster the further out
  Timer {
    interval: 16
    repeat: true
    running: drag.active
    onTriggered: {
      const y = band.view.mapFromItem(null, band.pointer.x, band.pointer.y).y;
      const over = y < 24 ? y - 24 : y > band.view.height - 24 ? y - (band.view.height - 24) : 0;
      if (over === 0) return;
      const min = band.view.originY, max = Math.max(min, min + band.view.contentHeight - band.view.height);
      const next = Math.max(min, Math.min(max, band.view.contentY + Math.max(-24, Math.min(24, over / 3))));
      if (next === band.view.contentY) return;
      band.view.contentY = next;
      band.update();
    }
  }

  // the box, drawn in the view's content so it scrolls with it
  Rectangle {
    parent: band.view.contentItem
    visible: drag.active
    z: 10
    x: band.view.originX + Math.min(band.from.x, band.to.x)
    y: band.view.originY + Math.min(band.from.y, band.to.y)
    width: Math.abs(band.to.x - band.from.x)
    height: Math.abs(band.to.y - band.from.y)
    color: Qt.alpha(Pal.blue, 0.13)
    border { width: 1; color: Pal.blue }
    radius: 2
  }
}
