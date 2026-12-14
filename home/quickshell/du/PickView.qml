import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// "what to scan": the target cards, or the folder field.
ColumnLayout {
  id: view
  spacing: 16

  readonly property var looks: ({
    home: { icon: "house", color: Pal.blue, label: "~" },
    root: { icon: "hard-drive", color: Pal.peach, label: "whole system" },
    nix: { icon: "snowflake", color: Pal.teal, label: "nix store" },
    usb: { icon: "usb", color: Pal.overlay2, label: "usb" },
    pick: { icon: "folder-open", color: Pal.overlay2, label: "a folder…" },
  })
  readonly property var cards: DiskUsage.targets.concat([{ id: "pick", path: "", last: null }])
  readonly property real now: Date.now() / 1000

  function subOf(t) {
    if (t.id === "pick") return "pick one, or type a path";
    if (t.id === "root") return "/ · this drive only";
    if (t.id === "nix") return "/nix/store · read only";
    return t.path;
  }
  function lastOf(t) {
    if (t.id === "pick") return "";
    if (t.last) return "last scan " + D.ago(t.last.time, view.now) + " · " + D.fmt(t.last.size);
    return t.id === "usb" ? D.fmt(t.used) + " of " + D.fmt(t.total) : "never scanned";
  }
  function noteOf(t) {
    if (t.id === "root") return "asks your polkit agent";
    return t.id === "nix" ? "look, don’t touch: shows what to purge" : "";
  }
  function focusField() { if (DiskUsage.custom) field.forceActiveFocus(); }

  Mono {
    visible: DiskUsage.missing
    Layout.fillWidth: true
    wrapMode: Text.WordWrap
    color: Pal.peach
    text: "coel-du isn’t installed yet: rebuild the system once to add it."
  }

  GridLayout {
    visible: !DiskUsage.custom
    Layout.fillWidth: true
    columns: 3
    columnSpacing: 12
    rowSpacing: 12
    uniformCellWidths: true

    Repeater {
      model: view.cards
      Rectangle {
        id: card
        required property var modelData
        required property int index
        readonly property var look: view.looks[modelData.id]
        readonly property bool on: DiskUsage.pick === index
        Layout.fillWidth: true
        Layout.preferredHeight: 132
        radius: Globals.eyeCandyOff ? 0 : 12
        color: on ? Pal.track : "transparent"
        border.width: 1
        border.color: on ? look.color : Pal.surface2

        Column {
          anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
          spacing: 8
          Item {
            width: parent.width
            height: 24
            PhIcon { id: glyph; anchors.verticalCenter: parent.verticalCenter; name: card.look.icon; color: card.look.color; font.pixelSize: 22 }
            Mono {
              anchors { left: glyph.right; leftMargin: 10; verticalCenter: parent.verticalCenter }
              text: card.modelData.label || card.look.label
              textFormat: Text.PlainText
              font.pixelSize: 15
            }
            Mono { anchors { right: parent.right; verticalCenter: parent.verticalCenter } text: card.index + 1; color: Pal.surface2 }
          }
          Mono { width: parent.width; text: view.subOf(card.modelData); textFormat: Text.PlainText; elide: Text.ElideMiddle; color: Pal.overlay1 }
          Mono { visible: text !== ""; width: parent.width; text: view.lastOf(card.modelData); elide: Text.ElideRight; color: Pal.overlay2 }
          Mono { visible: text !== ""; width: parent.width; text: view.noteOf(card.modelData); elide: Text.ElideRight; color: card.modelData.id === "root" ? Pal.yellow : Pal.teal }
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: DiskUsage.pickTarget(card.index)
        }
      }
    }
  }

  // ---- the folder field ----
  Rectangle {
    visible: DiskUsage.custom
    Layout.fillWidth: true
    Layout.preferredHeight: 48
    radius: Globals.eyeCandyOff ? 0 : 10
    color: Pal.crust
    border.width: 1
    border.color: Pal.blue

    RowLayout {
      anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
      spacing: 12
      PhIcon { name: "folder-open"; color: Pal.blue; font.pixelSize: 18 }
      TextInput {
        id: field
        Layout.fillWidth: true
        clip: true
        font.family: Pal.mono
        font.pixelSize: 17
        color: Pal.subtext1
        selectByMouse: true
        selectionColor: Pal.surface2
        onTextEdited: DiskUsage.setText(text)
        Connections {
          target: DiskUsage
          function onCustomTextChanged() { if (field.text !== DiskUsage.customText) field.text = DiskUsage.customText; }
          function onCustomChanged() {
            if (!DiskUsage.custom) return;
            field.text = DiskUsage.customText;
            field.forceActiveFocus();
          }
        }
        Keys.onPressed: (e) => {
          e.accepted = true;
          const n = DiskUsage.completion ? DiskUsage.completion.options.length : 0;
          if (e.key === Qt.Key_Escape) DiskUsage.custom = false;
          else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) DiskUsage.scanTyped();
          else if (e.key === Qt.Key_Tab) DiskUsage.completeText();
          else if (e.key === Qt.Key_Down) DiskUsage.completionIndex = Math.min(n - 1, DiskUsage.completionIndex + 1);
          else if (e.key === Qt.Key_Up) DiskUsage.completionIndex = Math.max(0, DiskUsage.completionIndex - 1);
          else e.accepted = false;
        }
      }
      Mono {
        readonly property bool exists: !!DiskUsage.completion && DiskUsage.completion.exists
        text: exists ? "⏎ scans this" : "tab completes"
        color: exists ? Pal.green : Pal.overlay1
      }
    }
  }

  RowLayout {
    visible: DiskUsage.custom
    Layout.fillWidth: true
    spacing: 18

    Column {
      Layout.fillWidth: true
      Layout.alignment: Qt.AlignTop
      Layout.preferredHeight: 240
      spacing: 2
      Mono {
        leftPadding: 4
        color: Pal.overlay1
        textFormat: Text.PlainText
        text: DiskUsage.completion ? "in " + DiskUsage.completion.dir : ""
      }
      Repeater {
        model: DiskUsage.completion ? DiskUsage.completion.options : []
        Rectangle {
          id: option
          required property string modelData
          required property int index
          readonly property bool on: DiskUsage.completionIndex === index
          width: parent.width
          height: 28
          radius: Globals.eyeCandyOff ? 0 : 6
          color: on ? Pal.track : "transparent"
          Row {
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 10
            PhIcon { name: "folder"; fill: true; color: Pal.blue; font.pixelSize: 14 }
            Mono { text: option.modelData + "/"; textFormat: Text.PlainText; color: option.on ? Pal.subtext1 : Pal.overlay2 }
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: DiskUsage.setText(DiskUsage.completionPath(option.index) + "/")
          }
        }
      }
      Mono {
        visible: !!DiskUsage.completion && DiskUsage.completion.options.length === 0 && !DiskUsage.completion.exists
        padding: 10
        color: Pal.overlay1
        text: "no folders start with that"
      }
    }

    Column {
      Layout.preferredWidth: 340
      Layout.alignment: Qt.AlignTop
      spacing: 6
      Mono { visible: DiskUsage.recent.length > 0; leftPadding: 4; text: "recent"; color: Pal.overlay1 }
      Repeater {
        model: DiskUsage.recent
        Rectangle {
          id: past
          required property var modelData
          width: parent.width
          height: 44
          radius: Globals.eyeCandyOff ? 0 : 8
          color: area.containsMouse ? Pal.surface1 : "transparent"
          border.width: 1
          border.color: Pal.surface2
          Column {
            anchors { left: parent.left; right: parent.right; margins: 10; verticalCenter: parent.verticalCenter }
            Mono { width: parent.width; text: D.tilde(past.modelData.path, DiskUsage.home); textFormat: Text.PlainText; elide: Text.ElideMiddle }
            Mono { font.pixelSize: 11; color: Pal.overlay1; text: D.fmt(past.modelData.size) + " · " + D.ago(past.modelData.time, view.now) + (past.modelData.elevated ? " · root" : "") }
          }
          MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: DiskUsage.setText(past.modelData.path + "/")
          }
        }
      }
      DuButton { icon: "folder-open"; text: "choose with the file chooser…"; onClicked: DiskUsage.chooseFolder() }
    }
  }

  Mono {
    visible: DiskUsage.custom
    Layout.fillWidth: true
    wrapMode: Text.WordWrap
    color: Pal.overlay1
    text: "Stays on that folder’s drive: other mounts inside it are skipped and listed. Anything outside your home asks your polkit agent first. The result is kept, so it shows up under recent."
  }

  Item { Layout.fillHeight: true }

  RowLayout {
    Layout.fillWidth: true
    spacing: 10
    Hints {
      Layout.fillWidth: true
      items: DiskUsage.custom
        ? [["type", "a path"], ["tab", "complete"], ["↑↓", "pick"], ["⏎", "scan"], ["esc", "back"]]
        : [["1–" + view.cards.length, "pick"], ["⏎", "scan"], ["o", "open the last scan instead"], ["esc", "close"]]
    }
    DuButton { visible: DiskUsage.custom; text: "back"; tint: Pal.overlay2; onClicked: DiskUsage.custom = false }
    DuButton { visible: !DiskUsage.custom && !!DiskUsage.lastScan; text: "open last scan"; onClicked: DiskUsage.openLast() }
    DuButton {
      text: "scan"
      primary: true
      tint: Pal.blue
      onClicked: DiskUsage.custom ? DiskUsage.scanTyped() : DiskUsage.pickTarget(DiskUsage.pick)
    }
  }
}
