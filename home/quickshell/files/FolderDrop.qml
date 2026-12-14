import QtQuick
import "../widgets"
import "Files.js" as F

// A place things can be dropped: files from another app (or window), a link from a
// browser, or some text. Lights up, says in the window what letting go will do, opens
// a folder that is hovered over for a moment so you can go deeper. Always accepts as a
// copy, so the app it came from never deletes anything: moving is this window's job.
DropArea {
  id: zone
  required property var browser
  property string dest: ""
  property bool trash: false      // the Trash: dropped things are moved into it
  property bool spring: true      // hovering opens the folder
  property bool inset: false      // the highlight sits inside the edge (a whole pane)
  property real radius: 6
  anchors.fill: parent

  function action(e) { return e.proposedAction === Qt.LinkAction ? "link" : e.proposedAction === Qt.CopyAction ? "copy" : "auto"; }
  function usable(e) { return browser.dropKind(e.urls.map(String), e.text) !== ""; }
  // Would letting go here do anything? Asked as the pointer moves, never used to refuse the drag
  // itself: Qt does not offer a refused drag again while it stays inside, and the folder under it
  // can change (opened by hovering).
  function can(e) { return F.canDrop(e.urls.map(String), dest, action(e), trash); }
  property bool willDo: false
  function show(e) {
    willDo = can(e);
    if (!willDo) { clear(); return; }
    browser.dropTarget = dest;
    browser.dropText = browser.dropSay(dest, e.urls.map(String), e.text, action(e), trash);
  }
  function clear() {
    if (browser.dropTarget === dest) { browser.dropTarget = ""; browser.dropText = ""; }
  }
  function leave() {
    springTimer.stop();
    willDo = false;
    clear();
  }

  onEntered: (e) => {
    if (!usable(e)) { e.accepted = false; return; }
    show(e);
    // open it if held over, unless it is one of the things being dragged
    if (spring && !trash && !e.urls.map(String).some(u => F.sameFolder(u, dest))) springTimer.restart();
  }
  onPositionChanged: (e) => { if (usable(e)) show(e); }
  onExited: leave()
  onDropped: (e) => {
    const urls = e.urls.map(String), text = e.text, act = action(e), wanted = can(e);
    e.accept(Qt.CopyAction);
    leave();
    if (wanted) browser.dropOn(dest, urls, text, act, trash);
  }
  onEnabledChanged: if (!enabled) leave()

  // (opening the folder rebuilds the rows, this one with them: nothing of its own is used after)
  Timer {
    id: springTimer
    interval: 900
    onTriggered: {
      if (!zone.containsDrag) return;
      const browser = zone.browser, to = zone.dest;
      zone.leave();
      browser.go(to);
    }
  }

  Rectangle {
    visible: zone.containsDrag && zone.willDo
    anchors { fill: parent; margins: zone.inset ? 3 : 0 }
    radius: zone.radius
    color: Qt.alpha(Pal.blue, 0.12)
    border { width: 1; color: Pal.blue }
  }
}
