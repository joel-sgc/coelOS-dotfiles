import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// Rename several items at once: a pattern to find, what to put there, and every new name
// shown before anything happens. Names that can't be used are red and stop the rename.
Item {
  id: dialog
  required property var browser
  signal closed()

  readonly property var bulk: browser.bulk
  readonly property var plan: bulk ? F.bulkPlan(bulk.entries.map(e => e.name), find.text, replace.text, bulk.taken) : null

  visible: opacity > 0
  opacity: bulk ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: bulk ? 200 : 140 } }
  onBulkChanged: {
    if (bulk) { find.text = ""; replace.text = ""; Qt.callLater(() => find.forceActiveFocus()); }
    else closed();
  }

  function apply() { if (plan && plan.ok) browser.bulkApply(plan.rows); }

  Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.62) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onClicked: dialog.browser.bulkClose(); onWheel: wheel => wheel.accepted = true }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(640, parent.width - 40)
    height: Math.min(parent.height - 40, column.implicitHeight + 32)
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
        PhIcon { name: "pencil-simple"; color: Pal.blue; font.pixelSize: 16 }
        Mono { text: "rename"; color: Pal.blue; font.weight: Font.Medium }
        Mono { Layout.fillWidth: true; text: "─ " + (dialog.bulk ? F.plural(dialog.bulk.entries.length, "item") : "") + " ─"; color: Pal.overlay1 }
        Mono { text: "[esc]"; color: Pal.overlay1 }
      }

      // find and replace
      GridLayout {
        columns: 2
        columnSpacing: 12
        rowSpacing: 8
        Layout.fillWidth: true

        Mono { text: "find"; color: Pal.overlay1 }
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: 30
          radius: 4
          color: find.activeFocus ? Pal.surface0 : Pal.mantle
          border { width: 1; color: find.activeFocus ? Pal.blue : Pal.surface2 }
          TextInput {
            id: find
            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
            verticalAlignment: TextInput.AlignVCenter
            font { family: Pal.mono; pixelSize: 13 }
            color: dialog.plan && dialog.plan.problem === "that isn’t a valid pattern" ? Pal.red : Pal.subtext1
            selectionColor: Pal.blue
            selectedTextColor: Pal.base
            clip: true
            Keys.onEscapePressed: dialog.browser.bulkClose()
            Keys.onTabPressed: replace.forceActiveFocus()
            onAccepted: dialog.apply()
          }
        }

        Mono { text: "replace"; color: Pal.overlay1 }
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: 30
          radius: 4
          color: replace.activeFocus ? Pal.surface0 : Pal.mantle
          border { width: 1; color: replace.activeFocus ? Pal.blue : Pal.surface2 }
          TextInput {
            id: replace
            anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
            verticalAlignment: TextInput.AlignVCenter
            font { family: Pal.mono; pixelSize: 13 }
            color: Pal.subtext1
            selectionColor: Pal.blue
            selectedTextColor: Pal.base
            clip: true
            Keys.onEscapePressed: dialog.browser.bulkClose()
            Keys.onTabPressed: find.forceActiveFocus()
            onAccepted: dialog.apply()
          }
        }
      }

      // every new name, before anything happens
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: Math.min(10, list.count) * 26 + 16
        radius: 6
        color: Pal.mantle
        clip: true
        ListView {
          id: list
          anchors { fill: parent; margins: 8 }
          model: dialog.plan ? dialog.plan.rows : []
          boundsBehavior: Flickable.StopAtBounds
          delegate: Item {
            id: row
            required property var modelData
            width: list.width
            height: 26
            readonly property color tone: modelData.state === "change" ? Pal.green : modelData.state === "same" ? Pal.overlay1 : Pal.red
            Mono {
              id: oldName
              width: parent.width * 0.44
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideMiddle
              textFormat: Text.PlainText
              text: row.modelData.old
              color: Pal.overlay1
              font.pixelSize: 12
            }
            Mono { x: parent.width * 0.44 + 4; anchors.verticalCenter: parent.verticalCenter; text: "→"; color: Pal.overlay1 }
            Mono {
              x: parent.width * 0.44 + 26
              width: parent.width - x
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideMiddle
              textFormat: Text.PlainText
              text: row.modelData.state === "same" ? "(stays)" : row.modelData.now + (row.modelData.why ? "  · " + row.modelData.why : "")
              color: row.tone
              font.pixelSize: 12
            }
          }
        }
      }

      RowLayout {
        spacing: 8
        Mono {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: dialog.plan && dialog.plan.ok ? Pal.overlay1 : (dialog.plan && dialog.plan.problem === "some names can’t be used" || dialog.plan && dialog.plan.problem === "that isn’t a valid pattern" ? Pal.red : Pal.overlay1)
          text: !dialog.plan ? "" : dialog.plan.ok ? F.plural(dialog.plan.changes, "name") + " change · " + (dialog.plan.rows.length - dialog.plan.changes) + " stay" : dialog.plan.problem
        }
        Rectangle {
          implicitWidth: cancelRow.implicitWidth + 24; implicitHeight: 24; radius: 5
          color: cancelArea.containsMouse ? Pal.surface2 : "transparent"
          border { width: 1; color: Pal.surface2 }
          Row { id: cancelRow; anchors.centerIn: parent; spacing: 6; Mono { text: "cancel" } Mono { text: "esc"; color: Pal.yellow } }
          MouseArea { id: cancelArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.bulkClose() }
        }
        Rectangle {
          implicitWidth: goRow.implicitWidth + 24; implicitHeight: 24; radius: 5
          color: Pal.blue
          opacity: dialog.plan && dialog.plan.ok ? 1 : 0.4
          Row {
            id: goRow
            anchors.centerIn: parent
            spacing: 6
            Mono { text: dialog.plan && dialog.plan.ok ? "rename " + dialog.plan.changes : "rename"; color: Pal.base; font.weight: Font.Medium }
            Mono { text: "⏎"; color: Pal.base }
          }
          MouseArea { anchors.fill: parent; enabled: dialog.plan && dialog.plan.ok; cursorShape: Qt.PointingHandCursor; onClicked: dialog.apply() }
        }
      }

      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        color: Pal.overlay0
        font.pixelSize: 11
        text: "find is a pattern (regular expression) · in replace, $1 is the first group, {n} numbers the items that match, {n:02} pads to two digits"
      }
    }
  }
}
