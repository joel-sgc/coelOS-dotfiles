import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// The bottom of the window when an app asked for a file (see coel_portal.py): what will be
// handed back, the filter, a name to save under, and the two buttons. The window decides
// what the accept button does (it may ask about replacing something first).
Rectangle {
  id: bar
  required property var browser
  property bool compact: false
  readonly property var spec: browser.chooser
  readonly property bool active: spec !== null
  property alias name: nameField.text
  signal accepted()
  signal cancelled()

  visible: active
  height: active ? 52 : 0
  color: Pal.base
  Rectangle { anchors { left: parent.left; right: parent.right; top: parent.top } height: 1; color: Pal.surface1 }

  readonly property bool saving: !!spec && spec.mode === "save"
  readonly property var result: { browser.selected; browser.marked; browser.uri; return spec ? F.pickResult(spec, browser.targets(), browser.uri, nameField.text) : null; }
  readonly property string acceptLabel: !spec ? "" : spec.accept ? spec.accept : spec.mode === "save" ? "Save" : spec.mode === "open" ? "Open" : "Select"
  readonly property var filters: spec && spec.filters ? spec.filters : []
  readonly property string summary: {
    if (!spec || saving) return "";
    const t = browser.targets();
    if (spec.mode === "open") return t.length === 0 ? "" : t.length === 1 ? t[0].name : F.plural(t.length, "file") + " selected";
    if (spec.mode === "savefiles") return F.plural((spec.names || []).length, "file") + " to save here";
    return "→ " + (t.length === 1 && t[0].dir ? t[0].name : F.label(browser.uri, browser.home));
  }

  // A file clicked while saving: its name is offered.
  Connections {
    target: bar.browser
    function onSelectedChanged() {
      const e = bar.browser.item;
      if (bar.saving && e && !e.dir) nameField.text = e.name;
    }
  }

  function focusName() {
    nameField.forceActiveFocus();
    nameField.select(0, F.stemEnd(nameField.text));
  }
  Component.onCompleted: if (saving) { nameField.text = spec.name || ""; Qt.callLater(focusName); }

  component PickButton: Rectangle {
    id: button
    property string label
    property bool primary: false
    property bool on: true
    signal clicked()
    implicitWidth: Math.max(84, text.implicitWidth + 28)
    implicitHeight: 30
    radius: 6
    color: primary ? (on ? (area.containsMouse ? Pal.lavender : Pal.blue) : Pal.track) : (area.containsMouse ? Pal.surface1 : "transparent")
    border { width: primary ? 0 : 1; color: Pal.surface2 }
    Mono { id: text; anchors.centerIn: parent; text: button.label; color: button.primary ? (button.on ? "#1b1f27" : Pal.overlay1) : Pal.subtext1; font.weight: Font.Medium }
    MouseArea { id: area; anchors.fill: parent; hoverEnabled: true; cursorShape: button.on ? Qt.PointingHandCursor : Qt.ArrowCursor; onClicked: if (button.on) button.clicked() }
  }

  RowLayout {
    anchors { fill: parent; leftMargin: 16; rightMargin: 16 }
    spacing: 12

    // saving: the name
    Rectangle {
      visible: bar.saving
      Layout.fillWidth: true
      Layout.maximumWidth: 460
      height: 32
      radius: 6
      color: Pal.crust
      border { width: 1; color: nameField.activeFocus ? Pal.blue : Pal.surface2 }
      Mono { x: 10; anchors.verticalCenter: parent.verticalCenter; text: "name"; color: Pal.overlay1 }
      TextInput {
        id: nameField
        anchors { left: parent.left; right: parent.right; leftMargin: 56; rightMargin: 10; verticalCenter: parent.verticalCenter }
        color: Pal.subtext1
        selectionColor: Pal.blue
        selectedTextColor: Pal.base
        font { family: Pal.mono; pixelSize: 13 }
        clip: true
        selectByMouse: true
        // while "Replace it?" is up, these answer that
        Keys.onReturnPressed: { if (bar.browser.confirm) bar.browser.answer(false); else bar.accepted(); }
        Keys.onEnterPressed: { if (bar.browser.confirm) bar.browser.answer(false); else bar.accepted(); }
        Keys.onEscapePressed: { if (bar.browser.confirm) bar.browser.answer(false); else bar.cancelled(); }
      }
    }
    Mono {
      visible: !bar.saving
      Layout.fillWidth: true
      elide: Text.ElideMiddle
      textFormat: Text.PlainText
      text: bar.summary
      color: Pal.overlay1
    }
    Item { visible: bar.saving; Layout.fillWidth: true }

    // the filter: a list opens above the button
    Rectangle {
      id: filterButton
      visible: bar.filters.length > 0
      implicitWidth: filterRow.implicitWidth + 24
      implicitHeight: 30
      radius: 6
      color: filterArea.containsMouse || list.visible ? Pal.surface1 : "transparent"
      border { width: 1; color: Pal.surface2 }
      Row {
        id: filterRow
        anchors.centerIn: parent
        spacing: 8
        Mono { anchors.verticalCenter: parent.verticalCenter; text: bar.spec && bar.spec.filter >= 0 && bar.filters[bar.spec.filter] ? F.filterLabel(bar.filters[bar.spec.filter].name) : "all files"; textFormat: Text.PlainText }
        PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "caret-right"; rotation: -90; font.pixelSize: 11; color: Pal.overlay1 }
      }
      MouseArea { id: filterArea; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: list.visible = !list.visible }

      Rectangle {
        id: list
        visible: false
        z: 30
        anchors { right: parent.right; bottom: parent.top; bottomMargin: 6 }
        width: Math.max(160, col.implicitWidth + 12)
        height: col.implicitHeight + 12
        radius: 8
        color: Pal.base
        border { width: 1; color: Pal.surface2 }
        Column {
          id: col
          anchors { fill: parent; margins: 6 }
          Repeater {
            model: [{ name: "all files", index: -1 }].concat(bar.filters.map((f, i) => ({ name: F.filterLabel(f.name), index: i })))
            Rectangle {
              required property var modelData
              width: col.width
              height: 28
              radius: 5
              color: itemArea.containsMouse ? Pal.surface1 : "transparent"
              Mono { x: 10; anchors.verticalCenter: parent.verticalCenter; text: parent.modelData.name; textFormat: Text.PlainText; color: bar.spec && bar.spec.filter === parent.modelData.index ? Pal.blue : Pal.subtext1 }
              MouseArea {
                id: itemArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { bar.browser.chooser = Object.assign({}, bar.spec, { filter: parent.modelData.index }); list.visible = false; }
              }
            }
          }
        }
      }
    }

    PickButton { label: "Cancel"; onClicked: bar.cancelled() }
    PickButton { label: bar.acceptLabel; primary: true; on: bar.result !== null; onClicked: bar.accepted() }
  }
}
