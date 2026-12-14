import QtQuick
import "../widgets"

// A thin grab area over a divider between two panes. Dragging changes `value`
// (through moved) within `range` and `room`; double-click goes back to the usual.
// `grows` is 1 when dragging right makes the value larger, -1 when it makes it smaller.
Item {
  id: handle
  property real value
  property var range
  property real room: 10000
  property int grows: 1
  readonly property bool active: area.containsMouse || area.pressed
  signal moved(real value)
  signal finished()
  signal reset()

  width: 9
  z: 10

  Rectangle {
    visible: handle.active
    anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; bottom: parent.bottom }
    width: 2
    color: area.pressed ? Pal.blue : Qt.alpha(Pal.blue, 0.53)
  }

  MouseArea {
    id: area
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.SizeHorCursor
    property real startX: 0
    property real startValue: 0
    onPressed: mouse => { startX = mapToItem(null, mouse.x, 0).x; startValue = handle.value; }
    onPositionChanged: mouse => {
      if (!pressed) return;
      const x = mapToItem(null, mouse.x, 0).x;
      handle.moved(Math.max(handle.range.min, Math.min(handle.range.max, handle.room, startValue + handle.grows * (x - startX))));
    }
    onReleased: handle.finished()
    onDoubleClicked: handle.reset()
  }
}
