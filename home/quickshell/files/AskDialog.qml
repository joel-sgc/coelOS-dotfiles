import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// What a server asks while connecting (the helper's "ask" event): a login, or a question such as
// "trust this host?". Over the connect window; Escape gives the connection up.
Item {
  id: dialog
  required property var browser
  signal closed()

  readonly property var ask: browser.asking
  readonly property bool login: !!ask && ask.kind === "password"
  property bool remember: false

  visible: opacity > 0
  opacity: ask ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: ask ? 200 : 140 } }
  onAskChanged: {
    if (ask) {
      remember = false;
      user.text = ask.user || ""; domain.text = ask.domain || ""; password.text = "";
      Qt.callLater(() => (ask.flags && ask.flags.user ? user : password).take());
    } else closed();
  }

  function send() {
    if (!ask) return;
    dialog.browser.answerAsk({ user: user.text, domain: domain.text, password: password.text, anonymous: false, save: remember ? 1 : 0 });
  }

  Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.5) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }

  component Field: Rectangle {
    id: box
    property alias text: input.text
    property alias echo: input.echoMode
    property string label
    signal accepted()
    Layout.fillWidth: true
    implicitHeight: 32
    radius: 6
    color: input.activeFocus ? Pal.surface0 : Pal.mantle
    border { width: 1; color: input.activeFocus ? Pal.blue : Pal.surface2 }
    Mono { x: 10; anchors.verticalCenter: parent.verticalCenter; text: box.label; color: Pal.overlay1; width: 78 }
    TextInput {
      id: input
      anchors { fill: parent; leftMargin: 92; rightMargin: 10 }
      verticalAlignment: TextInput.AlignVCenter
      font { family: Pal.mono; pixelSize: 13 }
      color: Pal.subtext1
      selectionColor: Pal.blue
      selectedTextColor: Pal.base
      clip: true
      Keys.onEscapePressed: dialog.browser.stopConnect()
      onAccepted: box.accepted()
    }
    function take() { input.forceActiveFocus(); }
  }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(480, parent.width - 40)
    height: column.implicitHeight + 34
    radius: 16
    color: Pal.base
    border { width: 1; color: Pal.surface2 }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true }

    ColumnLayout {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; topMargin: 16 }
      spacing: 12

      RowLayout {
        spacing: 10
        PhIcon { name: dialog.login ? "lock-simple" : "warning"; color: dialog.login ? Pal.blue : Pal.yellow; font.pixelSize: 16 }
        Mono { text: dialog.browser.connecting ? dialog.browser.connecting.label : ""; font.weight: Font.Medium; Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText }
        Mono { text: "[esc]"; color: Pal.overlay1 }
      }
      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: dialog.ask ? dialog.ask.message : ""
      }

      // a login
      Field { id: user; visible: dialog.login && dialog.ask.flags.user; label: "user"; onAccepted: (dialog.ask.flags.domain ? domain : password).take() }
      Field { id: domain; visible: dialog.login && dialog.ask.flags.domain; label: "domain"; onAccepted: password.take() }
      Field { id: password; visible: dialog.login && dialog.ask.flags.password; label: "password"; echo: TextInput.Password; onAccepted: dialog.send() }
      Row {
        visible: dialog.login && dialog.ask.flags.save
        spacing: 8
        Rectangle {
          width: 16; height: 16; radius: 4
          color: dialog.remember ? Pal.blue : "transparent"
          border { width: 1; color: dialog.remember ? Pal.blue : Pal.surface2 }
          PhIcon { anchors.centerIn: parent; visible: dialog.remember; name: "check"; font.pixelSize: 11; color: Pal.base }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dialog.remember = !dialog.remember }
        }
        Mono { text: "remember it for this session"; color: Pal.overlay2; anchors.verticalCenter: parent.verticalCenter }
      }

      RowLayout {
        spacing: 8
        Item { Layout.fillWidth: true }
        Rectangle {
          implicitWidth: cancelRow.implicitWidth + 24; implicitHeight: 26; radius: 5
          color: cancelArea.containsMouse ? Pal.surface2 : "transparent"
          border { width: 1; color: Pal.surface2 }
          Row { id: cancelRow; anchors.centerIn: parent; spacing: 6; Mono { text: "cancel" } Mono { text: "esc"; color: Pal.yellow } }
          MouseArea { id: cancelArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.stopConnect() }
        }
        // a login: one button; a question: one for each answer
        Rectangle {
          visible: dialog.login
          implicitWidth: goRow.implicitWidth + 24; implicitHeight: 26; radius: 5
          color: goArea.containsMouse ? Pal.lavender : Pal.blue
          Row { id: goRow; anchors.centerIn: parent; spacing: 6; Mono { text: "connect"; color: Pal.base; font.weight: Font.Medium } Mono { text: "⏎"; color: Pal.base } }
          MouseArea { id: goArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.send() }
        }
        Repeater {
          // (the dialog's own cancel button is the "Cancel" gvfs offers too)
          model: !dialog.login && dialog.ask && dialog.ask.choices ? dialog.ask.choices.map((c, i) => ({ text: c, at: i })).filter(c => c.text.toLowerCase() !== "cancel") : []
          Rectangle {
            required property var modelData
            required property int index
            implicitWidth: choiceText.implicitWidth + 24; implicitHeight: 26; radius: 5
            color: choiceArea.containsMouse ? Pal.lavender : index === 0 ? Pal.blue : Pal.surface2
            Mono { id: choiceText; anchors.centerIn: parent; text: modelData.text; textFormat: Text.PlainText; color: index === 0 ? Pal.base : Pal.subtext1; font.weight: Font.Medium }
            MouseArea { id: choiceArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.answerAsk({ choice: parent.modelData.at }) }
          }
        }
      }
    }
  }
}
