import QtQuick

// What a row or tile does with the mouse: hover, select on press, open on
// double-click, and be dragged out to another app. Fills its parent.
Item {
  id: handle
  required property var browser
  required property var entry
  required property int index
  readonly property bool hovered: hover.hovered
  signal touched()

  anchors.fill: parent
  Drag.dragType: Drag.Automatic
  Drag.active: dragger.active
  Drag.supportedActions: Qt.CopyAction
  Drag.mimeData: ({ "text/uri-list": handle.entry.uri + "\r\n" })

  DragHandler { id: dragger; target: null; onActiveChanged: if (active) handle.browser.select(handle.index) }
  HoverHandler { id: hover }
  TapHandler {
    onPressedChanged: if (pressed) { handle.touched(); handle.browser.select(handle.index); }
    onDoubleTapped: handle.browser.open(handle.entry)
  }
}
