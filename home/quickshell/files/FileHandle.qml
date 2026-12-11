import QtQuick

// What a row or tile does with the mouse: hover; select on press; ctrl-click marks
// or unmarks one, shift-click marks everything between it and the last one clicked
// (ctrl-shift adds that range to what is marked), a plain click clears the marks; open on double-click;
// be dragged onto a folder or another app (all the marked ones, when it is one of them).
Item {
  id: handle
  required property var browser
  required property var entry
  required property int index
  readonly property bool hovered: hover.hovered
  // Where the item can be picked up to be dragged out (the rest of a row is empty space,
  // where a drag draws a selection box: RubberBand.qml).
  property rect grip: Qt.rect(0, 0, width, height)
  signal touched()
  // Pointing at another item ends a rename.
  function other() { if (browser.renaming !== "" && !browser.sameAsRenaming(entry)) browser.renaming = ""; }

  anchors.fill: parent

  Item {
    x: handle.grip.x
    y: handle.grip.y
    width: handle.grip.width
    height: handle.grip.height
    // A press here is for the item: the selection box must not start from it. (It would otherwise
    // win every time, since a mouse moved bit by bit passes its smaller threshold first.)
    PointHandler {
      acceptedButtons: Qt.LeftButton
      onActiveChanged: {
        handle.browser.gripPressed = active;
        if (active) handle.browser.dragSource.prepare(handle.entry);
      }
    }
    DragHandler {
      id: dragger
      target: null
      dragThreshold: 14   // a click that wobbles is still a click
      // from here on the drag is the window's (DragSource.qml), and outlives this row
      onActiveChanged: if (active) { handle.browser.select(handle.index); handle.browser.dragSource.start(centroid.modifiers); }
    }
  }
  HoverHandler { id: hover }
  // a folder takes what is dropped on it
  Loader { active: handle.entry.dir && !handle.browser.inTrash; anchors.fill: parent; sourceComponent: FolderDrop { browser: handle.browser; dest: handle.entry.uri } }

  TapHandler {   // a plain click
    acceptedModifiers: Qt.NoModifier
    onPressedChanged: if (pressed) { handle.other(); handle.touched(); handle.browser.select(handle.index); }
    onTapped: handle.browser.clearMarks()
    onDoubleTapped: handle.browser.open(handle.entry)
  }
  TapHandler {   // right-click: the menu for this item
    acceptedButtons: Qt.RightButton
    onTapped: (point) => {
      const at = handle.mapToItem(null, point.position.x, point.position.y);
      handle.browser.menuAsked(handle.entry, handle.index, at.x, at.y);
    }
  }
  TapHandler {   // ctrl: mark or unmark this one
    acceptedModifiers: Qt.ControlModifier
    onTapped: { handle.other(); handle.touched(); handle.browser.toggleMark(handle.entry, handle.index); handle.browser.current = handle.index; handle.browser.selected = handle.entry.uri; }
  }
  TapHandler {   // ctrl and shift: that range joins what is marked
    acceptedModifiers: Qt.ControlModifier | Qt.ShiftModifier
    onTapped: { handle.other(); handle.touched(); handle.browser.addRange(handle.index); }
  }
  TapHandler {   // shift: everything from the last marked to here
    acceptedModifiers: Qt.ShiftModifier
    onTapped: { handle.other(); handle.touched(); handle.browser.markRange(handle.index); }
  }
}
