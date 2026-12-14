import QtQuick
import QtQuick.Layouts
import ".."
import "../services"
import "../widgets"
import "Du.js" as D

// The questions asked inside the modal: trash, delete, the Nix store, info, and
// a cleanup row's confirmation. Keys are handled by DiskModal.
Rectangle {
  id: scrim
  visible: DiskUsage.overlay !== ""
  color: Qt.alpha(Pal.scrim, 0.66)

  readonly property string kind: DiskUsage.overlay
  readonly property var rows: DiskUsage.acting
  readonly property real bytes: rows.reduce((a, r) => a + r.size, 0)
  readonly property int files: rows.reduce((a, r) => a + r.items, 0)
  readonly property bool rooted: rows.some(r => r.root)
  readonly property string many: rows.length === 1 ? "it" : rows.length + " items"
  readonly property var heads: ({
    trash: { icon: "trash", color: Pal.peach, title: "move " + many + " to Trash?" },
    delete: { icon: "warning", color: Pal.red, title: "delete " + many + " forever?" },
    nix: { icon: "lock-simple", color: Pal.teal, title: "that’s the Nix store" },
    info: { icon: "info", color: Pal.blue, title: DiskUsage.info ? DiskUsage.info.name : "info" },
    clean: { icon: "broom", color: Pal.yellow, title: DiskUsage.cleanAsk ? DiskUsage.cleanAsk.label : "" },
  })
  readonly property var head: heads[kind] || heads.info

  MouseArea { anchors.fill: parent; hoverEnabled: true; onClicked: DiskUsage.overlay = "" }

  component Facts: GridLayout {
    property var pairs: []
    columns: 2
    columnSpacing: 14
    rowSpacing: 4
    Repeater {
      model: parent.pairs.length * 2
      Mono {
        required property int index
        readonly property bool key: index % 2 === 0
        Layout.fillWidth: !key
        Layout.preferredWidth: key ? 130 : -1
        textFormat: Text.PlainText
        wrapMode: Text.WrapAnywhere
        color: key ? Pal.overlay1 : Pal.subtext1
        text: parent.pairs[Math.floor(index / 2)] ? parent.pairs[Math.floor(index / 2)][index % 2] : ""
      }
    }
  }

  Rectangle {
    anchors.centerIn: parent
    width: scrim.kind === "nix" ? 600 : 560
    height: body.implicitHeight + 32
    radius: Globals.eyeCandyOff ? 0 : 14
    color: Pal.base
    border.width: 1
    border.color: Pal.surface2

    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; margins: 16 }
      spacing: 12

      RowLayout {
        Layout.fillWidth: true
        spacing: 10
        PhIcon { name: scrim.head.icon; color: scrim.head.color; font.pixelSize: 16 }
        Mono { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: scrim.head.title; color: scrim.head.color; font.weight: Font.Medium }
        Mono { text: "[esc]"; color: Pal.overlay1 }
      }

      // ---- what is about to go ----
      Rectangle {
        visible: scrim.kind === "trash" || scrim.kind === "delete"
        Layout.fillWidth: true
        implicitHeight: list.implicitHeight + 16
        radius: Globals.eyeCandyOff ? 0 : 6
        color: Pal.crust
        Column {
          id: list
          anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8; leftMargin: 10; rightMargin: 10 }
          spacing: 2
          Repeater {
            model: scrim.rows.slice(0, 5)
            RowLayout {
              id: item
              required property var modelData
              width: list.width
              spacing: 10
              PhIcon { name: item.modelData.dir ? "folder" : "file"; fill: item.modelData.dir; color: Pal[D.colorName(item.modelData.cat || "other")]; font.pixelSize: 13 }
              Mono { Layout.fillWidth: true; elide: Text.ElideMiddle; textFormat: Text.PlainText; text: item.modelData.path }
              Mono { text: D.fmt(item.modelData.size); color: Pal.overlay1 }
            }
          }
          Mono { visible: scrim.rows.length > 5; text: "+ " + (scrim.rows.length - 5) + " more"; color: Pal.overlay1 }
        }
      }

      Mono {
        visible: scrim.kind === "trash"
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: D.fmt(scrim.bytes) + " · " + D.count(scrim.files) + " files. "
          + (DiskUsage.emptyAfter ? "With this ticked they are gone for good: no undo." : "They wait in the Trash; space comes back when it is emptied.")
      }
      Row {
        visible: scrim.kind === "trash"
        spacing: 10
        Mono { text: DiskUsage.emptyAfter ? "[x]" : "[ ]"; color: Pal.green }
        Mono { text: "empty these from the Trash afterwards, to actually free the space" }
        TapHandler { onTapped: DiskUsage.emptyAfter = !DiskUsage.emptyAfter }
      }

      Mono {
        visible: scrim.kind === "delete"
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: D.fmt(scrim.bytes) + " · " + D.count(scrim.files) + " files, gone immediately. No Trash, no undo."
          + (scrim.rooted ? " Not yours: your polkit agent will ask." : "")
      }
      RowLayout {
        visible: scrim.kind === "delete"
        Layout.fillWidth: true
        spacing: 10
        Mono { text: "type"; color: Pal.overlay1 }
        Mono { Layout.maximumWidth: 220; elide: Text.ElideMiddle; textFormat: Text.PlainText; color: Pal.red; text: scrim.rows.length ? scrim.rows[0].name : "" }
        Mono { text: "to confirm"; color: Pal.overlay1 }
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: 28
          radius: Globals.eyeCandyOff ? 0 : 5
          color: Pal.crust
          border.width: 1
          border.color: Qt.rgba(Pal.red.r, Pal.red.g, Pal.red.b, 0.55)
          Mono {
            anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideLeft
            textFormat: Text.PlainText
            text: DiskUsage.typed + "▏"
          }
        }
      }

      // ---- the Nix store ----
      Mono {
        visible: scrim.kind === "nix"
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: "Everything in /nix/store is managed by Nix, and your running system is built from it. Deleting paths here by hand breaks generations and can stop the machine from booting."
      }
      Facts {
        visible: scrim.kind === "nix"
        Layout.fillWidth: true
        pairs: {
          const n = DiskUsage.nix;
          if (!n) return [["store", "asking Nix…"]];
          if (n.error) return [["store", n.error]];
          return [["store", D.fmt(n.store)], ["live", "~" + D.fmt(n.live) + " used by what is kept"],
                  ["dead now", "~" + D.fmt(n.dead) + " nothing points at"], ["older gens", "~" + D.fmt(n.old) + " more if you keep only the last 5"]];
        }
      }

      // ---- info ----
      Facts {
        visible: scrim.kind === "info"
        Layout.fillWidth: true
        pairs: {
          const i = DiskUsage.info;
          if (!i) return [["", "reading…"]];
          return [["path", i.path], ["disk usage", D.fmt(i.size)], ["apparent size", D.fmt(i.asize) + " · what ls -l adds up to"],
                  ["items", D.count(i.items) + (i.dir ? " · " + D.count(i.folders) + " folders" : "")],
                  ["hard links", i.links ? D.count(i.links) + " shared (counted once)" : "none"],
                  ["modified", i.modified ? Qt.formatDateTime(new Date(i.modified * 1000), "yyyy-MM-dd hh:mm") : "—"],
                  ["owner", i.owner || "—"]];
        }
      }

      // ---- a cleanup row ----
      Mono {
        visible: scrim.kind === "clean"
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: DiskUsage.cleanAsk ? DiskUsage.cleanAsk.command + " · about " + D.fmt(DiskUsage.cleanAsk.size) + ". There is no undo." : ""
      }
      Column {
        visible: scrim.kind === "clean" && !!DiskUsage.cleanAsk && DiskUsage.cleanAsk.files.length > 0
        Layout.fillWidth: true
        Repeater {
          model: DiskUsage.cleanAsk ? DiskUsage.cleanAsk.files : []
          Mono { required property string modelData; width: parent.width; elide: Text.ElideMiddle; textFormat: Text.PlainText; color: Pal.overlay1; text: D.tilde(modelData, DiskUsage.home) }
        }
      }

      // ---- buttons ----
      RowLayout {
        Layout.fillWidth: true
        spacing: 8
        Mono {
          color: Pal.overlay1
          text: scrim.kind === "trash" ? "⏎ trash · space tick · esc cancel" : scrim.kind === "nix" ? "d and D do nothing in /nix" : scrim.kind === "clean" ? "⏎ run · esc cancel" : ""
        }
        Item { Layout.fillWidth: true }
        DuButton { text: scrim.kind === "info" || scrim.kind === "nix" ? "close" : "cancel"; tint: Pal.overlay2; onClicked: DiskUsage.overlay = "" }
        DuButton { visible: scrim.kind === "trash"; primary: true; tint: Pal.peach; text: "trash " + D.fmt(scrim.bytes); onClicked: DiskUsage.remove() }
        DuButton { visible: scrim.kind === "delete"; primary: true; tint: Pal.red; off: !DiskUsage.confirmed; text: "delete forever"; onClicked: DiskUsage.remove() }
        DuButton { visible: scrim.kind === "nix"; primary: true; tint: Pal.teal; icon: "broom"; text: "open purge"; onClicked: DiskUsage.purge() }
        DuButton { visible: scrim.kind === "clean"; primary: true; tint: Pal.yellow; text: "run"; onClicked: DiskUsage.confirmClean() }
      }
    }
  }
}
