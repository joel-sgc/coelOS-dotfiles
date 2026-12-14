import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// A name is already taken: both versions side by side, then replace, keep both or
// skip. "Do the same for the rest" is on by default, as designed.
Item {
  id: dialog
  required property var browser
  property bool everywhere: true

  readonly property var conflict: browser.conflict
  visible: opacity > 0
  opacity: conflict ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: 140 } }
  onConflictChanged: if (conflict) everywhere = true

  Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.62) }
  MouseArea { anchors.fill: parent }   // nothing behind it is clickable

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(640, parent.width - 40)
    height: column.implicitHeight + 32
    radius: 16
    color: Pal.base
    border { width: 1; color: Pal.surface2 }

    ColumnLayout {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: 18; topMargin: 16 }
      spacing: 12

      RowLayout {
        spacing: 10
        PhIcon { name: "copy"; color: Pal.yellow; font.pixelSize: 16 }
        Mono { text: "already there"; color: Pal.yellow; font.weight: Font.Medium }
        Mono { text: "─ " + (dialog.browser.active ? dialog.browser.active.label : "") + " ─"; color: Pal.overlay1; elide: Text.ElideRight; Layout.fillWidth: true; textFormat: Text.PlainText }
        Mono { text: "[esc stops]"; color: Pal.overlay1 }
      }

      Mono {
        Layout.fillWidth: true
        wrapMode: Text.Wrap
        textFormat: Text.PlainText
        text: dialog.conflict ? dialog.conflict.name + " already exists here." : ""
        font { pixelSize: 13; weight: Font.Medium }
      }

      RowLayout {
        spacing: 12
        Repeater {
          model: dialog.conflict ? [
            ["copying", dialog.conflict.src, dialog.conflict.src.mtime >= dialog.conflict.dst.mtime],
            ["already there", dialog.conflict.dst, dialog.conflict.dst.mtime > dialog.conflict.src.mtime]] : []
          Rectangle {
            id: side
            required property var modelData
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            implicitHeight: info.implicitHeight + 24
            radius: 10
            color: "transparent"
            border { width: 1; color: modelData[2] && dialog.conflict.src.mtime !== dialog.conflict.dst.mtime ? Pal.blue : Pal.surface2 }
            Column {
              id: info
              anchors { fill: parent; margins: 12 }
              spacing: 6
              Mono { text: side.modelData[0]; color: Pal.overlay1 }
              Mono { text: side.modelData[1].dir ? "folder" : F.size(side.modelData[1].size); font.pixelSize: 13 }
              Mono {
                text: F.date(side.modelData[1].mtime, new Date()) + (side.modelData[2] && dialog.conflict.src.mtime !== dialog.conflict.dst.mtime ? " · newer" : "")
                color: side.modelData[2] && dialog.conflict.src.mtime !== dialog.conflict.dst.mtime ? Pal.blue : Pal.subtext1
              }
            }
          }
        }
      }

      Item {
        Layout.fillWidth: true
        implicitHeight: everyRow.implicitHeight
        RowLayout {
          id: everyRow
          anchors { left: parent.left; right: parent.right }
          spacing: 8
          Mono { text: dialog.everywhere ? "[x]" : "[ ]"; color: Pal.green }
          Mono { text: "do the same for the rest"; Layout.fillWidth: true }
          Mono { text: "a"; color: Pal.yellow }
        }
        MouseArea { anchors.fill: parent; onClicked: dialog.everywhere = !dialog.everywhere; cursorShape: Qt.PointingHandCursor }
      }

      RowLayout {
        spacing: 8
        Mono { text: "r k s"; color: Pal.overlay1 }
        Item { Layout.fillWidth: true }

        component Choice: Rectangle {
          id: choice
          property string label
          property string key
          property bool primary: false
          signal chosen()
          implicitWidth: choiceRow.implicitWidth + 24
          implicitHeight: 24
          radius: 5
          color: primary ? Pal.blue : area.containsMouse ? Pal.surface2 : "transparent"
          border { width: primary ? 0 : 1; color: Pal.surface2 }
          Row {
            id: choiceRow
            anchors.centerIn: parent
            spacing: 6
            Mono { text: choice.label; color: choice.primary ? Pal.base : Pal.subtext1; font.weight: choice.primary ? Font.Medium : Font.Normal }
            Mono { text: choice.key; color: choice.primary ? Pal.base : Pal.yellow }
          }
          MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: choice.chosen() }
        }

        Choice { label: "skip"; key: "s"; onChosen: dialog.browser.resolveConflict("skip", dialog.everywhere) }
        Choice { label: "keep both"; key: "k"; onChosen: dialog.browser.resolveConflict("keep", dialog.everywhere) }
        Choice { label: "replace"; key: "r"; primary: true; onChosen: dialog.browser.resolveConflict("replace", dialog.everywhere) }
      }
    }
  }
}
