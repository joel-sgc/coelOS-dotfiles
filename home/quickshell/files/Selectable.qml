import QtQuick
import "../widgets"

// Text you can select with the mouse and copy (ctrl C copies the selection instead of
// the files while something here is selected). Keys it doesn't use go on to the
// window's key handler, so j / k / space / Esc still work after a click on it.
TextEdit {
  id: edit
  required property var browser
  property var keyTarget: null

  readOnly: true
  selectByMouse: true
  persistentSelection: false
  textFormat: TextEdit.PlainText
  wrapMode: TextEdit.WrapAnywhere
  font { family: Pal.mono; pixelSize: 12 }
  color: Pal.subtext1
  selectionColor: Pal.blue
  selectedTextColor: Pal.base
  Keys.forwardTo: keyTarget ? [keyTarget] : []

  onSelectedTextChanged: if (selectedText !== "") browser.selectionOwner = edit
}
