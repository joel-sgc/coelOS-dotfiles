import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// Back / forward / up and the path: breadcrumbs, or (ctrl L, or a click on
// empty space in it) a text field.
Rectangle {
  id: bar
  required property var browser
  property bool compact: false
  property bool editing: false
  property bool previewButton: false
  property bool previewOn: false
  signal previewToggled()
  signal done()

  height: 48
  color: Pal.base

  function editPath() {
    editing = true;
    const here = F.pretty(browser.uri, browser.home);
    field.text = here.endsWith("/") ? here : here + "/";
    field.forceActiveFocus();
    field.cursorPosition = field.text.length;
  }
  function stop() {
    if (!editing) return;
    editing = false;
    done();
  }

  Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Pal.surface1 }

  component Nav: Rectangle {
    id: nav
    property string icon
    property bool on: true
    property bool lit: false      // a toggle that is on
    property string dropUri: ""    // dropping files on it puts them there
    signal clicked()
    implicitWidth: 30
    implicitHeight: 30
    radius: 6
    color: nav.lit || on && area.containsMouse ? Pal.surface1 : "transparent"
    PhIcon { anchors.centerIn: parent; name: nav.icon; color: nav.lit ? Pal.blue : nav.on ? Pal.subtext1 : Pal.overlay0 }
    Loader { active: nav.dropUri !== ""; anchors.fill: parent; sourceComponent: FolderDrop { browser: bar.browser; dest: nav.dropUri } }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; onClicked: if (nav.on) { bar.stop(); nav.clicked(); } }
  }

  RowLayout {
    anchors { fill: parent; leftMargin: bar.compact ? 8 : 14; rightMargin: bar.compact ? 8 : 12 }
    spacing: bar.compact ? 4 : 8

    Nav { icon: "arrow-left"; on: bar.browser.back.length > 0; onClicked: bar.browser.goBack() }
    Nav { visible: !bar.compact; icon: "arrow-right"; on: bar.browser.forward.length > 0; onClicked: bar.browser.goForward() }
    Nav { icon: "arrow-up"; on: F.parent(bar.browser.uri) !== ""; dropUri: bar.browser.inTrash ? "" : F.parent(bar.browser.uri); onClicked: bar.browser.up() }

    Rectangle {
      Layout.fillWidth: true
      Layout.leftMargin: 4
      implicitHeight: 32
      radius: 7
      color: Pal.mantle
      border { width: bar.editing ? 1 : 0; color: Pal.blue }
      clip: true

      MouseArea { anchors.fill: parent; cursorShape: Qt.IBeamCursor; onClicked: bar.editPath() }

      RowLayout {
        visible: !bar.editing
        anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
        spacing: 2

        Repeater {
          model: bar.browser.uri ? F.crumbs(bar.browser.uri, bar.browser.home, bar.compact) : []
          RowLayout {
            id: crumb
            required property var modelData
            required property int index
            readonly property bool last: F.sameFolder(modelData.uri, bar.browser.uri)
            Layout.fillWidth: false
            spacing: 2
            // (the root's own label is already a slash)
            Mono { visible: crumb.index > 1 || crumb.index === 1 && bar.browser.uri.indexOf(bar.browser.homeUri) === 0; text: "/"; color: Pal.overlay0; font.pixelSize: 13 }
            Rectangle {
              Layout.maximumWidth: 220
              implicitWidth: crumbRow.implicitWidth + 12
              implicitHeight: 24
              radius: 5
              color: crumbArea.containsMouse ? Pal.surface1 : "transparent"
              Row {
                id: crumbRow
                anchors.centerIn: parent
                spacing: 6
                PhIcon {
                  visible: crumb.modelData.icon !== ""
                  anchors.verticalCenter: parent.verticalCenter
                  name: crumb.modelData.icon || "house"
                  font.pixelSize: 13
                  color: crumb.last ? Pal.blue : Pal.overlay1
                }
                Mono {
                  anchors.verticalCenter: parent.verticalCenter
                  width: Math.min(implicitWidth, 180)
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: crumb.modelData.label
                  font.pixelSize: 13
                  color: crumb.last ? Pal.subtext1 : Pal.overlay2
                }
              }
              // drop on a folder along the path to put things there
              Loader {
                active: crumb.modelData.uri !== "" && !crumb.last && !bar.browser.inTrash
                anchors.fill: parent
                sourceComponent: FolderDrop { browser: bar.browser; dest: crumb.modelData.uri }
              }
              MouseArea {
                id: crumbArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: crumb.modelData.uri ? bar.browser.go(crumb.modelData.uri) : bar.editPath()
              }
            }
          }
        }
        Item { Layout.fillWidth: true }
        PhIcon { visible: bar.browser.filter !== ""; name: "funnel"; font.pixelSize: 12; color: Pal.yellow }
        Mono { visible: bar.browser.filter !== ""; text: bar.browser.filter; textFormat: Text.PlainText; color: Pal.yellow; font.pixelSize: 13 }
      }

      TextInput {
        id: field
        visible: bar.editing
        anchors { fill: parent; leftMargin: 12; rightMargin: 12 }
        verticalAlignment: TextInput.AlignVCenter
        font { family: Pal.mono; pixelSize: 13 }
        color: Pal.subtext1
        selectionColor: Pal.blue
        selectedTextColor: Pal.base
        clip: true
        onActiveFocusChanged: if (!activeFocus) bar.stop()
        Keys.onEscapePressed: bar.stop()
        onAccepted: {
          const to = F.resolve(text, bar.browser.uri, bar.browser.home);
          bar.stop();
          if (to) bar.browser.go(to);
        }
      }
    }

    // ---- view: three buttons, or one that cycles when narrow ----
    Rectangle {
      id: switcher
      readonly property var views: [["columns", "columns"], ["list", "rows"], ["grid", "squares-four"]]
      readonly property int at: views.findIndex(v => v[0] === bar.browser.view)
      Layout.leftMargin: 4
      implicitWidth: choices.width + 4
      implicitHeight: 30
      radius: 7
      color: "transparent"
      border { width: 1; color: Pal.surface2 }
      Row {
        id: choices
        anchors.centerIn: parent
        spacing: 2
        Repeater {
          model: bar.compact ? [switcher.views[switcher.at]] : switcher.views
          Rectangle {
            id: choice
            required property var modelData
            readonly property bool on: modelData[0] === bar.browser.view
            width: 30
            height: 26
            radius: 5
            color: on && !bar.compact ? Pal.surface1 : over.containsMouse ? Pal.surface1 : "transparent"
            PhIcon { anchors.centerIn: parent; name: choice.modelData[1]; font.pixelSize: 15; color: choice.on ? Pal.blue : Pal.overlay1 }
            MouseArea {
              id: over
              anchors.fill: parent
              hoverEnabled: true
              onClicked: {
                bar.stop();
                bar.browser.view = bar.compact ? switcher.views[(switcher.at + 1) % 3][0] : choice.modelData[0];
                bar.done();
              }
            }
          }
        }
      }
    }

    Nav {
      visible: bar.previewButton
      Layout.leftMargin: 4
      icon: "sidebar-simple"
      lit: bar.previewOn
      transform: Scale { origin.x: 15; xScale: -1 }
      onClicked: bar.previewToggled()
    }
  }
}
