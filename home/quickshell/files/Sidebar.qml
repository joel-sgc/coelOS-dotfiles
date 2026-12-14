import QtQuick
import "../widgets"
import "Files.js" as F

// Places that exist, drives that are mounted, and the Trash; an icon rail when the
// window is narrow. Right-click a row for its menu (the window builds it).
Rectangle {
  id: side
  required property var browser
  property bool rail: false
  color: Pal.base

  readonly property var looks: ({
    "~": ["house", "home"], "~/.nixos": ["snowflake", ".nixos"], "~/Downloads": ["download-simple", "Downloads"],
    "~/Documents": ["file-doc", "Documents"], "~/Pictures": ["image", "Pictures"], "~/Projects": ["code", "Projects"]
  })

  Rectangle { anchors { top: parent.top; bottom: parent.bottom; right: parent.right } width: 1; color: Pal.surface1 }

  readonly property var shownDrives: browser.devices.filter(d => d.kind !== "network")
  readonly property var shownNetwork: browser.devices.filter(d => d.kind === "network")

  // One row. `data` is what its menu and click act on.
  component SideRow: Item {
    id: row
    property string icon
    property string label
    property string sub: ""              // a small second line
    property string meta: ""             // small, at the right of the name (free space)
    property real usage: -1              // 0..1 of a drive that is full; past 0.85 it is flagged
    property bool here: false
    property string count: ""
    property string kind                 // "place" | "drive" | "trash"
    property var payload   // what its menu acts on (not "data": that is an Item's own)
    property bool ejectable: false
    property bool dim: false
    property string dropUri: ""            // where a drop on this row goes ("" = it takes none)
    signal activated()
    signal ejected()

    width: parent.width
    height: side.rail ? 36 : (sub !== "" || usage >= 0 ? 42 : 32)
    opacity: dim ? 0.55 : 1

    Rectangle {
      anchors.centerIn: parent
      width: side.rail ? 36 : parent.width - 16
      height: parent.height - (side.rail ? 2 : 0)
      radius: side.rail ? 8 : 7
      color: row.here ? Pal.track : area.containsMouse ? Pal.surface1 : "transparent"
      Rectangle { visible: row.here; width: 2; height: parent.height - 8; anchors.verticalCenter: parent.verticalCenter; color: Pal.blue }
      PhIcon {
        x: side.rail ? (parent.width - width) / 2 : 10
        anchors.verticalCenter: parent.verticalCenter
        name: row.icon
        font.pixelSize: side.rail ? 17 : 15
        color: row.here ? Pal.blue : Pal.overlay2
      }
      Column {
        visible: !side.rail
        x: 35
        width: parent.width - 43 - (row.ejectable || row.count !== "" ? 26 : 0)
        anchors.verticalCenter: parent.verticalCenter
        spacing: 3
        Item {
          width: parent.width
          height: nameText.implicitHeight
          Mono {
            id: nameText
            width: parent.width - (metaText.visible ? metaText.implicitWidth + 10 : 0)
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: row.label
            font.pixelSize: 13
            color: row.here ? Pal.subtext1 : Pal.subtext0
          }
          Mono {
            id: metaText
            visible: row.meta !== ""
            anchors.right: parent.right
            anchors.baseline: nameText.baseline
            text: row.meta
            textFormat: Text.PlainText
            font.pixelSize: 11
            color: row.usage > 0.85 ? Pal.peach : Pal.overlay1
          }
        }
        Mono { visible: row.sub !== ""; width: parent.width; elide: Text.ElideRight; textFormat: Text.PlainText; text: row.sub; font.pixelSize: 11; color: Pal.overlay1 }
        // how full it is, right under the name
        Rectangle {
          visible: row.usage >= 0
          width: parent.width; height: 3; radius: 1.5
          color: Pal.surface1
          Rectangle { width: parent.width * Math.min(1, row.usage); height: 3; radius: 1.5; color: row.usage > 0.85 ? Pal.peach : Pal.blue }
        }
      }
      // a nearly full drive is flagged even on the rail
      Rectangle { visible: side.rail && row.usage > 0.85; x: parent.width - 11; y: 5; width: 5; height: 5; radius: 3; color: Pal.peach }
      Mono { visible: !side.rail && row.count !== ""; anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter } text: row.count; color: Pal.overlay1; font.pixelSize: 11 }
      PhIcon {
        z: 2   // above the row's own click area: a click here ejects, it does not open the drive
        visible: !side.rail && row.ejectable && (area.containsMouse || ejectArea.containsMouse)
        anchors { right: parent.right; rightMargin: 10; verticalCenter: parent.verticalCenter }
        name: "eject"
        font.pixelSize: 13
        color: ejectArea.containsMouse ? Pal.subtext1 : Pal.overlay1
        MouseArea {
          id: ejectArea
          anchors.fill: parent
          anchors.margins: -5
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: row.ejected()
        }
      }
      Loader {
        active: row.dropUri !== ""
        anchors.fill: parent
        sourceComponent: FolderDrop { browser: side.browser; dest: row.dropUri; trash: row.kind === "trash" }
      }
      MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: row.activated()
      }
      TapHandler {
        acceptedButtons: Qt.RightButton
        onTapped: (point) => {
          if (row.kind === "action") return;
          const at = row.mapToItem(null, point.position.x, point.position.y);
          side.browser.sidebarMenuAsked(row.kind, row.payload, at.x, at.y);
        }
      }
    }
  }

  Column {
    width: parent.width - 1
    topPadding: side.rail ? 6 : 0

    Mono { visible: !side.rail; text: "places"; color: Pal.overlay1; font.pixelSize: 11; leftPadding: 18; topPadding: 14; bottomPadding: 6 }

    Repeater {
      model: side.browser.places
      SideRow {
        id: place
        required property var modelData
        readonly property var look: side.looks[modelData.path] || ["folder", modelData.path]
        kind: "place"
        icon: look[0]
        label: look[1]
        here: F.sameFolder(modelData.uri, side.browser.uri)
        dropUri: modelData.uri
        payload: ({ uri: modelData.uri, name: look[1], path: modelData.path })
        onActivated: side.browser.go(modelData.uri)
      }
    }

    // disks in this computer, then drives you plug in
    Mono { visible: !side.rail && side.shownDrives.length > 0; text: "devices"; color: Pal.overlay1; font.pixelSize: 11; leftPadding: 18; topPadding: 14; bottomPadding: 6 }
    Rectangle { visible: side.rail && side.shownDrives.length > 0; width: 24; height: 1; color: Pal.surface1; anchors.horizontalCenter: parent.horizontalCenter }

    Repeater {
      model: side.shownDrives
      SideRow {
        id: drive
        required property var modelData
        readonly property bool inside: modelData.kind === "internal"
        kind: "drive"
        icon: modelData.kind === "phone" ? "device-mobile" : inside ? "hard-drive" : (modelData.removable ? "usb" : "hard-drive")
        label: modelData.role || modelData.label
        // (a phone's name needs the width: what is free, or "tap to open", goes on a second line)
        meta: modelData.gvfs ? "" : modelData.mounted === false ? "not mounted" : modelData.total && modelData.free !== null ? F.size(modelData.free) + " free" : ""
        sub: modelData.gvfs ? (modelData.mounted === false ? "tap to open" : modelData.total && modelData.free !== null ? F.size(modelData.free) + " free" : "connected")
          : modelData.mounted === false ? modelData.fstype + " · " + F.size(modelData.total) : ""
        usage: modelData.total && modelData.free !== null ? 1 - modelData.free / modelData.total : -1
        // (a phone stays lit anywhere inside it: opening one goes straight into its storage)
        here: modelData.mounted !== false && (F.sameFolder(modelData.uri, side.browser.uri)
          || (modelData.kind === "phone" && side.browser.uri.indexOf(modelData.uri.replace(/\/+$/, "") + "/") === 0))
        ejectable: (modelData.kind === "removable" || modelData.gvfs === true) && modelData.mounted !== false
        dropUri: modelData.mounted === false ? "" : modelData.uri
        payload: modelData
        onActivated: modelData.mounted === false ? side.browser.mountDrive(modelData) : side.browser.go(modelData.uri, { enter: true })
        onEjected: side.browser.eject(modelData)
      }
    }

    // servers and shares: listed whether or not they are connected
    Mono { visible: !side.rail; text: "network"; color: Pal.overlay1; font.pixelSize: 11; leftPadding: 18; topPadding: 14; bottomPadding: 6 }
    Rectangle { visible: side.rail; width: 24; height: 1; color: Pal.surface1; anchors.horizontalCenter: parent.horizontalCenter }

    Repeater {
      model: side.shownNetwork
      SideRow {
        id: share
        required property var modelData
        kind: "drive"
        icon: modelData.state === "offline" ? "cloud-slash" : "hard-drives"
        label: modelData.label
        // one line: the name, and how much is free, small, beside it
        // (a server found by gvfs has a longer name: its size goes on a second line)
        meta: modelData.gvfs ? "" : modelData.state === "offline" ? "not connected" : modelData.state === "stale" ? "not answering"
          : modelData.total && modelData.free !== null ? F.sizePair(modelData.free, modelData.total) + " free" : "connected"
        sub: !modelData.gvfs ? "" : modelData.state === "stale" ? "not answering"
          : modelData.total && modelData.free !== null ? F.sizePair(modelData.free, modelData.total) + " free" : "connected"
        usage: modelData.state === "mounted" && modelData.total && modelData.free !== null ? 1 - modelData.free / modelData.total : -1
        dim: modelData.state === "offline"
        ejectable: modelData.gvfs === true && modelData.mounted !== false
        dropUri: modelData.state === "offline" ? "" : modelData.uri
        here: modelData.state !== "offline" && F.sameFolder(modelData.uri, side.browser.uri)
        payload: modelData
        onActivated: modelData.state === "offline" ? side.browser.networkOffline(modelData) : side.browser.go(modelData.uri)
        onEjected: side.browser.eject(modelData)
      }
    }

    SideRow {
      kind: "action"
      icon: "plugs-connected"
      label: "Connect to server…"
      dim: true
      onActivated: side.browser.connectOpen()
    }

    Rectangle { visible: side.rail; width: 24; height: 1; color: Pal.surface1; anchors.horizontalCenter: parent.horizontalCenter }
    Item { visible: !side.rail; width: 1; height: 8 }

    SideRow {
      kind: "trash"
      icon: "trash"
      label: "Trash"
      count: side.browser.trash.count > 0 ? String(side.browser.trash.count) : ""
      here: side.browser.inTrash
      dropUri: side.browser.trash.uri || ""
      payload: ({ uri: side.browser.trash.uri, name: "Trash" })
      onActivated: if (side.browser.trash.uri) side.browser.go(side.browser.trash.uri)
    }
  }
}
