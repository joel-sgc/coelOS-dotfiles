import QtQuick
import "../widgets"
import "Files.js" as F

// The right-click menu: a panel, and a second one beside it for a submenu. What is
// in it is F.menuItems / F.menuSub; which item is lit and which submenu is open
// lives in `menu`, owned by the window (the keyboard drives it too).
Item {
  id: root
  property var menu: null
  signal picked(var item)
  signal over(int index, bool inSub)
  signal dismissed()

  visible: menu !== null
  // Any click outside the panels closes it; a right-click there is not passed on.
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onPressed: root.dismissed() }

  readonly property int panelWidth: 270
  readonly property var items: menu ? menu.items : []
  readonly property var subItems: menu && menu.sub ? menu.subItems : []
  readonly property real height1: F.menuHeight(items)
  readonly property real x1: menu ? Math.max(8, Math.min(menu.x, width - panelWidth - 8)) : 0
  readonly property real y1: menu ? Math.max(8, Math.min(menu.y, height - height1 - 8)) : 0
  // the submenu sits beside the item that opened it, on whichever side has room
  readonly property int owner: menu ? items.findIndex(i => i.sub === menu.sub) : -1
  readonly property real ownerY: items.slice(0, Math.max(0, owner)).reduce((sum, it) => sum + (it.sep ? 9 : it.head !== undefined ? 26 : 28), 5)
  readonly property bool subRight: x1 + 2 * panelWidth + 4 < width
  readonly property real x2: subRight ? x1 + panelWidth + 2 : x1 - panelWidth - 2
  readonly property real y2: Math.max(8, Math.min(y1 + ownerY - 5, height - F.menuHeight(subItems) - 8))

  component Panel: Rectangle {
    id: panel
    property var items: []
    property int at: -1
    property bool inSub: false
    width: root.panelWidth
    height: F.menuHeight(items)
    radius: 10
    color: Pal.base
    border { width: 1; color: Pal.surface2 }

    // a soft shadow under it, as the other modals have
    Rectangle { z: -1; anchors.fill: parent; anchors.topMargin: 10; anchors.margins: -2; radius: 12; color: "#59000000" }

    Column {
      x: 5; y: 5
      width: parent.width - 10
      Repeater {
        model: panel.items
        Item {
          id: row
          required property var modelData
          required property int index
          readonly property bool line: !!modelData.sep
          readonly property bool heading: modelData.head !== undefined
          width: parent.width
          height: line ? 9 : heading ? 26 : 28

          Rectangle { visible: row.line; anchors.centerIn: parent; width: parent.width - 12; height: 1; color: Pal.surface1 }
          Mono {
            visible: row.heading
            x: 10
            anchors.verticalCenter: parent.verticalCenter
            text: row.heading ? row.modelData.head : ""
            textFormat: Text.PlainText
            color: Pal.overlay1
          }

          Rectangle {
            visible: !row.line && !row.heading
            anchors.fill: parent
            radius: 6
            color: !row.modelData.off && (panel.at === row.index || area.containsMouse) ? Pal.track : "transparent"
            opacity: row.modelData.off ? 0.4 : 1
            PhIcon {
              x: 8
              anchors.verticalCenter: parent.verticalCenter
              name: row.modelData.icon || "check"
              visible: !!row.modelData.icon
              font.pixelSize: 14
              color: row.modelData.red ? Pal.red : row.modelData.icon === "check" ? Pal.blue : Pal.overlay2
            }
            Mono {
              x: 34
              anchors.verticalCenter: parent.verticalCenter
              width: parent.width - 34 - (row.modelData.sub ? 28 : keyText.implicitWidth + 22)
              elide: Text.ElideMiddle
              textFormat: Text.PlainText
              text: row.modelData.label || ""
              color: row.modelData.red ? Pal.red : Pal.subtext1
              font.weight: row.modelData.bold ? Font.Medium : Font.Normal
              font.pixelSize: 13
            }
            Mono {
              id: keyText
              visible: !row.modelData.sub
              anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
              text: row.modelData.key || ""
              color: Pal.overlay1
              font.pixelSize: 12
            }
            PhIcon {
              visible: !!row.modelData.sub
              anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
              name: "caret-right"
              font.pixelSize: 11
              color: Pal.overlay1
            }
            MouseArea {
              id: area
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: row.modelData.off ? Qt.ArrowCursor : Qt.PointingHandCursor
              acceptedButtons: Qt.LeftButton
              onEntered: root.over(row.index, panel.inSub)
              onClicked: if (!row.modelData.off) root.picked(row.modelData)
            }
          }
        }
      }
    }
  }

  Panel { x: root.x1; y: root.y1; items: root.items; at: root.menu ? root.menu.at : -1 }
  Panel {
    visible: root.subItems.length > 0
    x: root.x2; y: root.y2
    items: root.subItems
    at: root.menu ? root.menu.subAt : -1
    inSub: true
  }
}
