import QtQuick
import "../widgets"
import "Files.js" as F

// What is being dragged out of this window, and the little card that follows the pointer.
// One for the whole window, not one per row: hovering a folder opens it, which rebuilds
// the rows, and a drag that belonged to a row would be destroyed with it.
Item {
  id: source
  required property var browser
  property var uris: []
  property string label: ""
  property string icon: "file"
  property url picture

  // off to the side: only its photograph is ever seen
  x: -1000
  y: -1000
  width: card.width
  height: card.height

  Component.onCompleted: browser.dragSource = source

  Drag.dragType: Drag.Automatic
  Drag.supportedActions: Qt.CopyAction | Qt.MoveAction | Qt.LinkAction
  Drag.mimeData: ({ "text/uri-list": source.uris.join("\r\n") + "\r\n" })
  Drag.imageSource: picture
  Drag.hotSpot: Qt.point(-8, -4)
  Drag.onDragFinished: {
    Drag.active = false;
    browser.draggingOut = false;
    browser.gripPressed = false;   // the release went to the drag, not to the row
  }

  // On the press, so the card is ready by the time the pointer has moved far enough to drag.
  function prepare(entry) {
    uris = browser.dragUris(entry);
    label = uris.length > 1 ? F.plural(uris.length, "item") : entry.name.replace(/[\r\n\t]/g, " ");
    icon = uris.length > 1 ? "copy" : F.kind(entry).icon;
    Qt.callLater(() => card.grabToImage(result => source.picture = result.url));
  }

  // Ctrl held as it starts: copy. Ctrl and shift: link. Otherwise move (copy across drives).
  function start(modifiers) {
    const ctrl = (modifiers & Qt.ControlModifier) !== 0;
    Drag.proposedAction = ctrl && (modifiers & Qt.ShiftModifier) ? Qt.LinkAction : ctrl ? Qt.CopyAction : Qt.MoveAction;
    browser.draggingOut = true;
    Drag.active = true;
  }

  Rectangle {
    id: card
    width: row.width + 22
    height: 30
    radius: 8
    color: "#252930"
    border { width: 1; color: Pal.blue }
    Row {
      id: row
      anchors.centerIn: parent
      spacing: 8
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: source.icon; color: Pal.blue; font.pixelSize: 14 }
      Mono { anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, 220); elide: Text.ElideMiddle; textFormat: Text.PlainText; text: source.label }
    }
  }
}
