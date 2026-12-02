import QtQuick
import QtQuick.Layouts
import "../widgets"

// "Are you sure?" for what can't be undone. Escape or Enter cancels (the safe answer is
// the default); the red button, or the Delete key, goes ahead.
Item {
  id: dialog
  required property var browser
  readonly property var ask: browser.confirm

  visible: opacity > 0
  opacity: ask ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: ask ? 200 : 140 } }

  Rectangle { anchors.fill: parent; color: Qt.rgba(24 / 255, 26 / 255, 31 / 255, 0.62) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onClicked: dialog.browser.answer(false); onWheel: wheel => wheel.accepted = true }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(460, parent.width - 40)
    height: column.implicitHeight + 32
    radius: 16
    color: Pal.card
    border { width: 1; color: Pal.faint }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true }

    ColumnLayout {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; topMargin: 16 }
      spacing: 12

      RowLayout {
        spacing: 10
        PhIcon { name: "warning"; color: Pal.red; font.pixelSize: 16 }
        Mono { text: dialog.ask ? dialog.ask.title : ""; color: Pal.red; font.weight: Font.Medium; Layout.fillWidth: true; textFormat: Text.PlainText }
        Mono { text: "[esc]"; color: Pal.muted }
      }
      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: dialog.ask ? dialog.ask.message : ""
      }
      RowLayout {
        spacing: 8
        Item { Layout.fillWidth: true }
        Rectangle {
          implicitWidth: cancelRow.implicitWidth + 24; implicitHeight: 24; radius: 5
          color: cancelArea.containsMouse ? Pal.faint : "transparent"
          border { width: 1; color: Pal.faint }
          Row { id: cancelRow; anchors.centerIn: parent; spacing: 6; Mono { text: "cancel" } Mono { text: "esc"; color: Pal.yellow } }
          MouseArea { id: cancelArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.answer(false) }
        }
        Rectangle {
          implicitWidth: goRow.implicitWidth + 24; implicitHeight: 24; radius: 5
          color: goArea.containsMouse ? Qt.lighter(Pal.red, 1.1) : Pal.red
          Row { id: goRow; anchors.centerIn: parent; spacing: 6; Mono { text: dialog.ask ? dialog.ask.label : ""; color: Pal.card; font.weight: Font.Medium } Mono { text: "Delete"; color: Pal.card } }
          MouseArea { id: goArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.answer(true) }
        }
      }
    }
  }
}
