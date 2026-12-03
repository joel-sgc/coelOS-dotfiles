import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// "Connect to server": an address, and the ones used before. The login or a question the server
// asks comes in AskDialog, over this. Escape closes (and gives up a connection in progress).
Item {
  id: dialog
  required property var browser
  signal closed()

  readonly property var state: browser.connectDialog
  readonly property bool busy: browser.connecting !== null

  visible: opacity > 0
  opacity: state ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: state ? 200 : 140 } }
  onStateChanged: {
    if (state && !input.activeFocus && input.text === "") { input.text = state.text; Qt.callLater(() => input.forceActiveFocus()); }
    if (!state) { input.text = ""; closed(); }
  }

  function connect() { if (!busy) browser.connectUri(input.text); }

  Rectangle { anchors.fill: parent; color: Qt.rgba(24 / 255, 26 / 255, 31 / 255, 0.62) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onClicked: dialog.browser.connectClose(); onWheel: wheel => wheel.accepted = true }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(560, parent.width - 40)
    height: column.implicitHeight + 34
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
        PhIcon { name: "plugs-connected"; color: Pal.cyan; font.pixelSize: 16 }
        Mono { text: "Connect to server"; font.weight: Font.Medium; Layout.fillWidth: true }
        Mono { text: "[esc]"; color: Pal.muted }
      }

      Rectangle {
        Layout.fillWidth: true
        height: 34
        radius: 6
        color: input.activeFocus ? Pal.raised : "#21252b"
        border { width: 1; color: dialog.state && dialog.state.problem ? Pal.red : input.activeFocus ? Pal.blue : Pal.faint }
        TextInput {
          id: input
          anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
          verticalAlignment: TextInput.AlignVCenter
          font { family: Pal.mono; pixelSize: 13 }
          color: Pal.fg
          selectionColor: Pal.blue
          selectedTextColor: Pal.card
          clip: true
          enabled: !dialog.busy
          Keys.onEscapePressed: dialog.browser.connectClose()
          onAccepted: dialog.connect()
          Mono { visible: input.text === "" && !input.activeFocus; anchors.verticalCenter: parent.verticalCenter; text: "sftp://user@host/path"; color: Pal.muted }
        }
      }

      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        color: dialog.state && dialog.state.problem ? Pal.red : dialog.busy ? Pal.yellow : Pal.muted
        text: dialog.busy ? "connecting to " + dialog.browser.connecting.label + "…"
          : dialog.state && dialog.state.problem ? dialog.state.problem
          : "sftp:// · smb:// · davs:// · ftp:// · nfs://   or   \\\\server\\share   or   user@host:/path"
      }

      // addresses used before
      Column {
        Layout.fillWidth: true
        visible: dialog.browser.servers.length > 0
        spacing: 2
        Mono { text: "recent"; color: Pal.muted; font.pixelSize: 11; bottomPadding: 4 }
        Repeater {
          model: dialog.browser.servers
          Rectangle {
            required property var modelData
            width: parent.width
            height: 28
            radius: 6
            color: rowArea.containsMouse ? Pal.edge : "transparent"
            PhIcon { x: 8; anchors.verticalCenter: parent.verticalCenter; name: "hard-drives"; color: Pal.dim; font.pixelSize: 13 }
            Mono { x: 32; width: parent.width - 44; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: modelData; color: "#9da5b4" }
            MouseArea {
              id: rowArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              enabled: !dialog.busy
              onClicked: { input.text = parent.modelData; dialog.connect(); }
            }
          }
        }
      }

      RowLayout {
        spacing: 8
        Item { Layout.fillWidth: true }
        Rectangle {
          implicitWidth: cancelRow.implicitWidth + 24; implicitHeight: 26; radius: 5
          color: cancelArea.containsMouse ? Pal.faint : "transparent"
          border { width: 1; color: Pal.faint }
          Row { id: cancelRow; anchors.centerIn: parent; spacing: 6; Mono { text: dialog.busy ? "stop" : "cancel" } Mono { text: "esc"; color: Pal.yellow } }
          MouseArea { id: cancelArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.connectClose() }
        }
        Rectangle {
          implicitWidth: goRow.implicitWidth + 24; implicitHeight: 26; radius: 5
          opacity: dialog.busy ? 0.5 : 1
          color: goArea.containsMouse && !dialog.busy ? "#74b6fb" : Pal.blue
          Row { id: goRow; anchors.centerIn: parent; spacing: 6; Mono { text: "connect"; color: Pal.card; font.weight: Font.Medium } Mono { text: "⏎"; color: Pal.card } }
          MouseArea { id: goArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.connect() }
        }
      }
    }
  }
}
