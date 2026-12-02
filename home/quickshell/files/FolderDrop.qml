import QtQuick
import "../widgets"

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
  function show(e) {
    browser.dropTarget = dest;
    browser.dropText = browser.dropSay(dest, e.urls.map(String), e.text, action(e), trash);
  }
  function leave() {
    springTimer.stop();
    if (browser.dropTarget === dest) { browser.dropTarget = ""; browser.dropText = ""; }
  }

  onEntered: (e) => {
    if (!usable(e)) { e.accepted = false; return; }
    show(e);
    if (spring && !trash && !browser.draggingOut) springTimer.restart();
  }
  onPositionChanged: (e) => { if (usable(e)) show(e); }
  onExited: leave()
  onDropped: (e) => {
    const urls = e.urls.map(String), text = e.text, act = action(e);
    e.accept(Qt.CopyAction);
    leave();
    browser.dropOn(dest, urls, text, act, trash);
  }
  onEnabledChanged: if (!enabled) leave()

  Timer { id: springTimer; interval: 900; onTriggered: if (zone.containsDrag) { zone.browser.go(zone.dest); zone.leave(); } }

  Rectangle {
    visible: zone.containsDrag
    anchors { fill: parent; margins: zone.inset ? 3 : 0 }
    radius: zone.radius
    color: "#1f61afef"
    border { width: 1; color: Pal.blue }
  }
}
