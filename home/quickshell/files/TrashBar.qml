import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// At the top of the Trash's own folder: what is in it, and the two things you do with all of it.
Rectangle {
  id: bar
  required property var browser
  readonly property int count: browser.trash.count

  visible: browser.inTrash
  height: visible ? 38 : 0
  color: Qt.alpha(Pal.teal, 0.05)
  clip: true
  Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Pal.surface1 }

  component Button: Rectangle {
    id: button
    property string icon
    property string label
    property color tint: Pal.subtext1
    property bool on: true
    signal clicked()
    implicitWidth: row.implicitWidth + 20
    implicitHeight: 24
    radius: 5
    color: on && area.containsMouse ? Pal.surface2 : "transparent"
    border { width: 1; color: Pal.surface2 }
    opacity: on ? 1 : 0.4
    Row {
      id: row
      anchors.centerIn: parent
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: button.icon; color: button.tint; font.pixelSize: 12 }
      Mono { anchors.verticalCenter: parent.verticalCenter; text: button.label; color: button.on ? button.tint : Pal.overlay1 }
    }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: button.on ? Qt.PointingHandCursor : Qt.ArrowCursor; onClicked: if (button.on) button.clicked() }
  }

  RowLayout {
    anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
    spacing: 12
    PhIcon { name: "trash"; color: Pal.teal; font.pixelSize: 15 }
    Mono { text: "Trash"; font.weight: Font.Medium }
    Mono { text: bar.count === 0 ? "empty" : F.plural(bar.count, "item"); color: Pal.overlay1 }
    Item { Layout.fillWidth: true }
    Button { icon: "arrow-counter-clockwise"; label: "restore everything"; on: bar.count > 0; onClicked: bar.browser.restoreAll() }
    Button { icon: "trash"; label: "empty Trash"; tint: Pal.red; on: bar.count > 0; onClicked: bar.browser.askEmptyTrash() }
  }
}
