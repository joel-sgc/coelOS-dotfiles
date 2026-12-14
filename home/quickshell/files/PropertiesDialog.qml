import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// Properties: facts (a folder's size is counted while this is open) and permissions you
// can change on the spot. Opens for the selection, or for the folder itself.
Item {
  id: dialog
  required property var browser
  property var keyTarget: null

  readonly property var props: browser.props
  readonly property var items: props && props.items ? props.items : []
  readonly property bool ready: props !== null && props.items !== null
  readonly property bool one: items.length === 1
  readonly property var first: items.length ? items[0] : null
  readonly property bool anyFolder: items.some(i => i.kind === "dir")
  readonly property bool local: items.length > 0 && items.every(i => i.local)
  // permissions can be changed on what is yours and isn't a link
  readonly property var changeable: items.filter(i => i.local && i.mine && i.kind !== "link")
  readonly property bool canChange: local && changeable.length === items.length
  readonly property var shared: items.filter(i => i.local && i.kind !== "link")

  visible: opacity > 0
  opacity: props ? 1 : 0
  Behavior on opacity { NumberAnimation { duration: props ? 200 : 140 } }

  Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.62) }
  MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onClicked: dialog.browser.closeProps(); onWheel: wheel => wheel.accepted = true }

  // ---- the numbers worth showing ----
  function sizeText() {
    if (!props || !ready || !first) return "";
    if (one && first.kind !== "dir") return first.local ? F.exactSize(first.size) : "";
    const total = one ? props.sizes[first.uri] : props.total;
    if (!total) return "counting…";
    const text = F.exactSize(total.bytes) + " · " + F.plural(total.files, "file") + ", " + F.plural(total.dirs, "folder");
    return (total.done ? "" : "counting… ") + text + (total.unreadable ? " · " + total.unreadable + " couldn’t be read" : "");
  }

  function facts() {
    if (!props || !ready || !first) return [];
    const rows = [];
    if (one) {
      rows.push(["kind", (first.kind === "dir" ? "folder" : first.kind === "link" ? "link" : F.kind({ name: first.name, dir: false, type: first.mime }).label) + (first.mime && first.kind === "file" ? " · " + first.mime : "")]);
      if (first.kind === "link") rows.push(["points to", first.target]);
      if (first.where) rows.push(["location", F.pretty(first.where, browser.home)]);
    } else {
      rows.push(["items", F.plural(items.length, "item") + " · " + F.kindsSummary(items)]);
      const folder = F.commonFolder(items);
      if (folder) rows.push(["location", F.pretty(folder, browser.home)]);
    }
    rows.push(["size", sizeText()]);
    if (one && first.local) {
      rows.push(["modified", F.longDate(first.mtime)]);
      rows.push(["accessed", F.longDate(first.atime)]);
      if (first.birth) rows.push(["created", F.longDate(first.birth)]);
      rows.push(["owner", first.owner + (first.group ? " : " + first.group : "")]);
    }
    return rows.filter(r => r[1] !== "");
  }

  Rectangle {
    anchors.centerIn: parent
    width: Math.min(560, parent.width - 40)
    height: Math.min(parent.height - 40, column.implicitHeight + 36)
    radius: 16
    color: Pal.base
    border { width: 1; color: Pal.surface2 }
    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }

    ColumnLayout {
      id: column
      anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 20; rightMargin: 20; topMargin: 16 }
      spacing: 14

      RowLayout {
        Layout.fillWidth: true
        spacing: 10
        PhIcon { name: "info"; color: Pal.blue; font.pixelSize: 16 }
        Mono { text: "properties"; color: Pal.blue; font.weight: Font.Medium }
        Mono {
          Layout.fillWidth: true
          text: "─ " + (!dialog.ready || !dialog.first ? "" : dialog.one ? dialog.first.name : F.plural(dialog.items.length, "item")) + " ─"
          color: Pal.overlay1
          elide: Text.ElideMiddle
          textFormat: Text.PlainText
        }
        Mono { text: "[esc]"; color: Pal.overlay1 }
      }

      // ---- facts ----
      Column {
        Layout.fillWidth: true
        spacing: 4
        Repeater {
          model: dialog.facts()
          Item {
            id: fact
            required property var modelData
            width: parent.width
            height: Math.max(label.height, value.height)
            Mono { id: label; text: fact.modelData[0]; color: Pal.overlay1 }
            Selectable {
              id: value
              x: 100
              width: parent.width - 100
              browser: dialog.browser
              keyTarget: dialog.keyTarget
              text: fact.modelData[1]
            }
          }
        }
      }

      Rectangle { Layout.fillWidth: true; height: 1; color: Pal.surface1; visible: dialog.local }

      // ---- permissions ----
      ColumnLayout {
        visible: dialog.local && dialog.shared.length > 0
        Layout.fillWidth: true
        spacing: 8

        RowLayout {
          spacing: 10
          Mono { text: "permissions"; color: Pal.overlay1; Layout.fillWidth: true }
          Mono {
            textFormat: Text.PlainText
            text: dialog.shared.length === 1 ? F.modeOctal(dialog.shared[0].mode) + " · " + F.modeString(dialog.shared[0].mode) : "several items"
            color: Pal.overlay1
          }
        }

        // owner / group / others against read, write, run
        GridLayout {
          columns: 4
          columnSpacing: 22
          rowSpacing: 6
          Item { width: 70; height: 1 }
          Mono { text: "read"; color: Pal.overlay1 }
          Mono { text: "write"; color: Pal.overlay1 }
          Mono { text: "run"; color: Pal.overlay1 }

          Repeater {
            model: F.PERMISSIONS
            delegate: Item {
              id: who
              required property var modelData
              Layout.columnSpan: 4
              Layout.fillWidth: true
              implicitHeight: 24
              Mono { x: 0; anchors.verticalCenter: parent.verticalCenter; text: who.modelData[0] }
              Repeater {
                model: who.modelData[1]
                delegate: Item {
                  id: box
                  required property int modelData
                  required property int index
                  readonly property int state: F.bitState(dialog.shared, modelData)
                  x: 92 + index * 76
                  width: 24; height: 24
                  Rectangle {
                    anchors.centerIn: parent
                    width: 18; height: 18
                    radius: 4
                    color: box.state === 0 ? "transparent" : Qt.alpha(Pal.blue, 0.13)
                    border { width: 1; color: !dialog.canChange ? Pal.surface1 : box.state === 0 ? Pal.surface2 : Pal.blue }
                    opacity: dialog.canChange ? 1 : 0.55
                    Mono {
                      anchors.centerIn: parent
                      text: box.state === 1 ? "✓" : box.state === 2 ? "–" : ""
                      color: Pal.blue
                      font.pixelSize: 13
                    }
                  }
                  MouseArea {
                    anchors.fill: parent
                    enabled: dialog.canChange
                    cursorShape: Qt.PointingHandCursor
                    onClicked: dialog.browser.changePermission(F.bitChange(dialog.shared, box.modelData))
                  }
                }
              }
            }
          }
        }

        // The one box most people need: may it be run as a program?
        RowLayout {
          visible: !dialog.anyFolder && dialog.shared.length > 0
          spacing: 10
          Item {
            width: 24; height: 24
            readonly property int state: F.bitState(dialog.shared, 73)   // all three run bits
            Rectangle {
              anchors.centerIn: parent
              width: 18; height: 18
              radius: 4
              color: parent.state === 0 ? "transparent" : Qt.alpha(Pal.blue, 0.13)
              border { width: 1; color: !dialog.canChange ? Pal.surface1 : parent.state === 0 ? Pal.surface2 : Pal.blue }
              opacity: dialog.canChange ? 1 : 0.55
              Mono { anchors.centerIn: parent; text: parent.parent.state === 1 ? "✓" : parent.parent.state === 2 ? "–" : ""; color: Pal.blue; font.pixelSize: 13 }
            }
            MouseArea {
              anchors.fill: parent
              enabled: dialog.canChange
              cursorShape: Qt.PointingHandCursor
              onClicked: dialog.browser.changePermission(parent.state === 1 ? { set: 0, clear: 73 } : { set: 73, clear: 0 })
            }
          }
          Mono { text: "allow running as a program"; Layout.fillWidth: true }
        }

        // Folders only: whether a change goes to everything inside as well.
        RowLayout {
          visible: dialog.anyFolder && dialog.canChange
          spacing: 10
          Item {
            width: 24; height: 24
            Rectangle {
              anchors.centerIn: parent
              width: 18; height: 18
              radius: 4
              color: dialog.props && dialog.props.inside ? Qt.alpha(Pal.blue, 0.13) : "transparent"
              border { width: 1; color: dialog.props && dialog.props.inside ? Pal.blue : Pal.surface2 }
              Mono { anchors.centerIn: parent; text: dialog.props && dialog.props.inside ? "✓" : ""; color: Pal.blue; font.pixelSize: 13 }
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: dialog.browser.setInside(!(dialog.props && dialog.props.inside)) }
          }
          Mono { text: "apply to everything inside"; Layout.fillWidth: true }
        }

        Mono {
          visible: !dialog.canChange
          Layout.fillWidth: true
          wrapMode: Text.Wrap
          color: Pal.overlay1
          textFormat: Text.PlainText
          text: !dialog.local || !dialog.first ? "" : "not yours to change" + (dialog.one ? " · owned by " + dialog.first.owner : "")
        }
      }

      Item { Layout.fillHeight: true; Layout.preferredHeight: 2 }
    }
  }
}
