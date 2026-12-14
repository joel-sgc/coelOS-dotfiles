import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// What is selected: its name, a look inside, a few facts, and what you can do
// with it. Source is shown uncoloured and 3D models as an icon, for now.
Rectangle {
  id: pane
  required property var browser
  property bool edge: true      // the line on its left, where it borders the files
  property var keyTarget: null  // where keys that selected text doesn't use go (the window's)
  signal touched()

  readonly property var item: browser.item
  // Only an answer about this very item; null while it is on its way.
  readonly property var info: item && browser.preview && browser.preview.uri === item.uri ? browser.preview : null
  readonly property string type: info ? info.type : ""
  readonly property var look: item ? F.kind(item) : null
  readonly property color sunk: Pal.mantle

  color: Pal.base
  MouseArea { anchors.fill: parent; onClicked: pane.touched(); onWheel: wheel => wheel.accepted = true }

  Rectangle { visible: pane.edge; anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: 1; color: Pal.surface1 }
  Mono {
    visible: !pane.item
    anchors.centerIn: parent
    color: Pal.overlay1
    text: "nothing selected"
  }

  ColumnLayout {
    visible: !!pane.item
    anchors { fill: parent; leftMargin: 18; rightMargin: 18; topMargin: 16; bottomMargin: 16 }
    spacing: 14

    RowLayout {
      Layout.fillWidth: true
      spacing: 10
      PhIcon {
        name: pane.look ? pane.look.icon : "file"
        fill: !!pane.item && pane.item.dir
        color: pane.look ? Pal[pane.look.color] : Pal.overlay2
        font.pixelSize: 18
      }
      Selectable {
        Layout.fillWidth: true
        browser: pane.browser
        keyTarget: pane.keyTarget
        text: pane.item ? pane.item.name.replace(/[\r\n\t]/g, " ") : ""
        font { pixelSize: 14; weight: Font.Medium }
      }
    }

    // ---- the look inside ----
    Item {
      id: visual
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumHeight: 0
      clip: true
      // Pictures take their own height; lists and text take what they need.
      Layout.preferredHeight: picture.visible ? picture.height : block.visible ? block.height : 120
      Layout.maximumHeight: Layout.preferredHeight

      readonly property string source: !pane.info ? "" : pane.info.picture || ""

      Image {
        id: picture
        visible: visual.source !== "" && status === Image.Ready
        source: visual.source
        asynchronous: true
        autoTransform: true    // turn it as the camera says (EXIF orientation), as thumbnails are
        sourceSize: Qt.size(800, 800)
        fillMode: Image.PreserveAspectFit
        readonly property real fit: implicitWidth > 0 ? Math.min(1, visual.width / implicitWidth, visual.limit / implicitHeight) : 0
        width: implicitWidth * fit
        height: implicitHeight * fit
        anchors.horizontalCenter: parent.horizontalCenter

        Rectangle {   // video: the length, over its frame
          visible: pane.type === "video" && pane.info.seconds > 0
          anchors { right: parent.right; bottom: parent.bottom; margins: 8 }
          width: length.width + 12
          height: length.height + 2
          radius: 4
          color: Qt.alpha(Pal.mantle, 0.8)
          Mono { id: length; anchors.centerIn: parent; font.pixelSize: 11; text: pane.type === "video" ? F.duration(pane.info.seconds) : "" }
        }
      }
      // What is left for a picture once the facts and buttons have their room.
      readonly property real limit: Math.max(80, pane.height - facts.implicitHeight - actions.implicitHeight - 120)

      // folder and archive contents, or the top of a text file
      Rectangle {
        id: block
        readonly property var names: pane.type === "folder" ? pane.info.items
          : pane.type === "archive" ? pane.info.items.map(n => ({ name: n, dir: n.endsWith("/") })) : []
        readonly property bool text: pane.type === "text"
        visible: text || pane.type === "folder" || pane.type === "archive"
        width: parent.width
        height: Math.min(visual.limit, (text ? lines.implicitHeight : rows.implicitHeight) + (framed ? 20 : 0))
        readonly property bool framed: pane.type !== "folder"
        radius: 6
        color: framed ? pane.sunk : "transparent"
        clip: true

        Selectable {
          id: lines
          visible: block.text
          x: 12; y: 10
          width: parent.width - 24   // the whole line is grabbable, not just its words
          browser: pane.browser
          keyTarget: pane.keyTarget
          wrapMode: TextEdit.NoWrap
          color: pane.info && pane.info.lines && !pane.info.lines.length ? Pal.overlay1 : Pal.subtext1
          text: !block.text ? "" : pane.info.lines.length ? pane.info.lines.join("\n") : "empty file"
        }

        Column {
          id: rows
          visible: !block.text
          x: block.framed ? 10 : 0
          y: block.framed ? 10 : 0
          width: parent.width - 2 * x
          Mono { visible: pane.type === "folder" && block.names.length === 0; text: "empty"; color: Pal.overlay1 }
          Repeater {
            // no more than can be seen
            model: block.names.slice(0, Math.max(1, Math.floor((visual.limit - 40) / 26)))
            Item {
              id: line
              required property var modelData
              readonly property var look: F.kind({ name: modelData.name.replace(/\/$/, ""), dir: modelData.dir })
              width: rows.width
              height: 26
              PhIcon { anchors.verticalCenter: parent.verticalCenter; name: line.look.icon; fill: line.modelData.dir; color: Pal[line.look.color]; font.pixelSize: 14 }
              Mono {
                x: 22
                width: parent.width - 22 - (bytes.visible ? bytes.width + 8 : 0)
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideMiddle
                textFormat: Text.PlainText
                text: line.modelData.name.replace(/[\r\n\t]/g, " ")
              }
              Mono {
                id: bytes
                visible: pane.type === "folder" && !line.modelData.dir
                anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                color: Pal.overlay1
                text: visible ? F.size(line.modelData.size) : ""
              }
            }
          }
          Mono {
            readonly property int hidden: !pane.info || !pane.info.items ? 0 : pane.info.count - Math.min(block.names.length, Math.max(1, Math.floor((visual.limit - 40) / 26)))
            visible: hidden > 0
            color: Pal.overlay1
            text: visible ? "+ " + hidden + (pane.info.more ? " or more" : " more") : ""
          }
        }
      }

      // no picture to give: the icon, larger
      PhIcon {
        visible: !!pane.item && !block.visible && !picture.visible && pane.info !== null && picture.status !== Image.Loading
        anchors.centerIn: parent
        name: pane.look ? pane.look.icon : "file"
        fill: !!pane.item && pane.item.dir
        color: pane.look ? Pal[pane.look.color] : Pal.overlay2
        font.pixelSize: 56
      }
    }

    // ---- facts ----
    Column {
      id: facts
      Layout.fillWidth: true
      spacing: 3
      Repeater {
        model: pane.item ? F.details(pane.item, pane.info, new Date(), (browser.repo, browser.mark(pane.item))) : []
        Item {
          id: fact
          required property var modelData
          width: facts.width
          height: value.height
          Mono { text: fact.modelData[0]; color: Pal.overlay1 }
          Selectable {
            id: value
            x: 96
            width: parent.width - 96
            browser: pane.browser
            keyTarget: pane.keyTarget
            text: fact.modelData[1].replace(/[\r\n\t]/g, " ")
            color: fact.modelData[2] ? Pal[fact.modelData[2]] : Pal.subtext1
          }
        }
      }
    }

    // ---- what can be done (only what works) ----
    Flow {
      id: actions
      Layout.fillWidth: true
      spacing: 6

      component Action: Rectangle {
        id: action
        property string icon
        property string label
        property string key
        property color tint: Pal.subtext1
        signal clicked()
        width: content.implicitWidth + 20
        height: 24
        radius: 5
        color: over.containsMouse ? Pal.surface2 : "transparent"
        border { width: 1; color: Pal.surface2 }
        Row {
          id: content
          anchors.centerIn: parent
          spacing: 6
          PhIcon { anchors.verticalCenter: parent.verticalCenter; name: action.icon; color: action.tint; font.pixelSize: 12 }
          Mono { anchors.verticalCenter: parent.verticalCenter; text: action.label }
          Mono { anchors.verticalCenter: parent.verticalCenter; text: action.key; color: Pal.yellow }
        }
        MouseArea { id: over; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: { pane.touched(); action.clicked(); } }
      }

      Action { icon: "arrow-square-out"; label: "open"; key: "⏎"; onClicked: pane.browser.open(pane.item) }
      Action { visible: pane.type === "text"; icon: "code"; label: "micro"; key: "e"; tint: Pal.yellow; onClicked: pane.browser.edit(pane.item) }
      Action { visible: !!pane.item && pane.item.dir; icon: "terminal-window"; label: "terminal"; onClicked: pane.browser.terminal(pane.item) }
    }

    // pushes everything up when the look inside is short
    Item { Layout.fillHeight: true; Layout.preferredHeight: 0 }
  }
}
