import QtQuick
import "../widgets"
import "Files.js" as F

// A name being edited in place: the stem is selected, Enter keeps, Escape (or
// clicking another item) cancels. A name that can't be used says why and stays open.
Rectangle {
  id: field
  required property var browser
  required property string original
  property int size: 13

  implicitHeight: 24
  radius: 4
  color: Pal.mantle
  border { width: 1; color: Pal.blue }

  TextInput {
    id: input
    anchors { fill: parent; leftMargin: 6; rightMargin: 6 }
    verticalAlignment: TextInput.AlignVCenter
    font { family: Pal.mono; pixelSize: field.size }
    color: Pal.subtext1
    selectionColor: Pal.blue
    selectedTextColor: Pal.base
    clip: true
    // The list is read again now and then, which rebuilds this field: carry on where it was.
    text: field.browser.renameDraft !== "" ? field.browser.renameDraft : field.original
    // A field made while the list is being rebuilt isn't in the window yet, so asking
    // for the keyboard at once can fail: ask again until it is given.
    property int tries: 0
    function focusNow() {
      forceActiveFocus();
      if (!activeFocus && tries++ < 20) { retry.start(); return; }
      if (field.browser.renameDraft !== "") cursorPosition = Math.min(field.browser.renameCursor, text.length);
      else select(0, F.stemEnd(text));
    }
    Timer { id: retry; interval: 25; onTriggered: input.focusNow() }
    Component.onCompleted: Qt.callLater(focusNow)
    onTextEdited: field.browser.renameDraft = text
    onCursorPositionChanged: if (field.browser.renameDraft !== "") field.browser.renameCursor = cursorPosition
    Keys.onEscapePressed: field.browser.renaming = ""
    onAccepted: field.browser.commitRename(text)
  }
}
