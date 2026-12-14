import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// Open with: the apps for this kind of file (the default first), narrowed by typing.
// "always use" keeps the choice in settings.toml. Up/Down, Enter and Tab are the window's.
Item {
  id: dialog
  required property var browser
  readonly property var ow: browser.openWith
  readonly property var shown: ow && ow.apps ? F.appsFor(ow.apps, ow.filter) : []
  // which row is lit (typing can leave the remembered one past the end)
  readonly property int at: ow ? Math.min(ow.sel, shown.length - 1) : -1
  readonly property var chosen: at >= 0 ? shown[at] : null

  visible: opacity > 0
  opacity: ow ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: ow ? 200 : 140 } }

  Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.62) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onClicked: dialog.browser.openWithClose(); onWheel: wheel => wheel.accepted = true }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(520, parent.width - 40)
    height: column.implicitHeight + 32
    radius: 16
    color: Pal.base
    border { width: 1; color: Pal.surface2 }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }

    ColumnLayout {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; topMargin: 16 }
      spacing: 12

      RowLayout {
        spacing: 10
        PhIcon { name: "app-window"; color: Pal.blue; font.pixelSize: 16 }
        Mono { text: "open with"; color: Pal.blue; font.weight: Font.Medium }
        Mono { Layout.fillWidth: true; text: "─ " + (dialog.ow ? dialog.ow.entry.name : "") + " ─"; color: Pal.overlay1; elide: Text.ElideMiddle; textFormat: Text.PlainText }
        Mono { text: "[esc]"; color: Pal.overlay1 }
      }

      // what has been typed
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 30
        radius: 6
        color: Pal.mantle
        border { width: 1; color: dialog.ow && dialog.ow.filter !== "" ? Pal.blue : Pal.surface2 }
        Row {
          anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
          spacing: 8
          PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "magnifying-glass"; font.pixelSize: 13; color: Pal.overlay1 }
          Mono {
            anchors.verticalCenter: parent.verticalCenter
            text: dialog.ow && dialog.ow.filter !== "" ? dialog.ow.filter : (dialog.ow && dialog.ow.all ? "type to find any app" : "type to narrow " + dialog.shown.length + (dialog.shown.length === 1 ? " app" : " apps"))
            textFormat: Text.PlainText
            color: dialog.ow && dialog.ow.filter !== "" ? Pal.subtext1 : Pal.overlay1
          }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2
        Mono {
          visible: dialog.ow && dialog.ow.apps === null
          text: "looking…"
          color: Pal.overlay1
          Layout.leftMargin: 8
        }
        Mono {
          visible: dialog.ow && dialog.ow.apps !== null && dialog.shown.length === 0
          Layout.fillWidth: true
          Layout.leftMargin: 8
          wrapMode: Text.Wrap
          color: Pal.overlay1
          text: dialog.ow && dialog.ow.filter !== "" ? "no app matches" : "nothing is registered for this kind of file · “more apps” lists everything"
        }
      }

      // as many rows as there are, up to nine; past that it scrolls (wheel, or the arrow keys)
      ListView {
        id: list
        Layout.fillWidth: true
        Layout.preferredHeight: Math.min(dialog.shown.length, 9) * 30
        visible: dialog.shown.length > 0
        model: dialog.shown
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        spacing: 2
        onCountChanged: positionViewAtBeginning()
        Connections {
          target: dialog
          function onAtChanged() { if (dialog.at >= 0) list.positionViewAtIndex(dialog.at, ListView.Contain); }
        }
        delegate: Rectangle {
          id: row
          required property var modelData
          required property int index
          width: list.width
          height: 28
          radius: 6
          color: dialog.at === index || area.containsMouse ? Pal.track : "transparent"
          Row {
            anchors { left: parent.left; leftMargin: 10; verticalCenter: parent.verticalCenter }
            spacing: 10
            Mono { text: row.modelData.name; textFormat: Text.PlainText; font.weight: row.modelData.default ? Font.Medium : Font.Normal; font.pixelSize: 13 }
            Mono { visible: row.modelData.terminal; text: "in terminal"; color: Pal.overlay1; font.pixelSize: 11 }
          }
          Mono { visible: row.modelData.default; anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter } text: "default"; color: Pal.green; font.pixelSize: 11 }
          MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: dialog.browser.openWith = Object.assign({}, dialog.ow, { sel: row.index })
            onClicked: dialog.browser.openWithLaunch(row.modelData)
          }
        }

        // a thin scrollbar so you can see there is more
        Rectangle {
          visible: dialog.shown.length > 9
          anchors.right: parent.right
          width: 3
          radius: 1.5
          color: Pal.surface2
          y: list.visibleArea.yPosition * list.height
          height: Math.max(20, list.visibleArea.heightRatio * list.height)
        }
      }

      // always use ...
      Item {
        Layout.fillWidth: true
        implicitHeight: alwaysRow.implicitHeight
        RowLayout {
          id: alwaysRow
          anchors { left: parent.left; right: parent.right }
          spacing: 8
          Mono { text: dialog.ow && dialog.ow.always ? "[x]" : "[ ]"; color: Pal.green }
          Mono { Layout.fillWidth: true; text: dialog.ow ? F.alwaysLabel(dialog.chosen, dialog.ow.mime) : ""; elide: Text.ElideRight; textFormat: Text.PlainText }
          Mono { text: "tab"; color: Pal.yellow }
        }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.openWith = Object.assign({}, dialog.ow, { always: !dialog.ow.always }) }
      }

      RowLayout {
        spacing: 12
        Mono { text: "↑↓"; color: Pal.yellow }
        Mono { text: "move"; color: Pal.overlay1 }
        Mono { text: "⏎"; color: Pal.yellow }
        Mono { text: "open"; color: Pal.overlay1 }
        Item { Layout.fillWidth: true }
        Mono {
          visible: dialog.ow && !dialog.ow.all
          text: "more apps ›"
          color: Pal.blue
          MouseArea {
            anchors.fill: parent
            anchors.margins: -4
            cursorShape: Qt.PointingHandCursor
            onClicked: dialog.browser.openWithAll()
          }
        }
      }
    }
  }
}
