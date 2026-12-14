import QtQuick
import "../.."
import QtQuick.Layouts
import Quickshell.Widgets
import Quickshell.Io
import Quickshell.Services.SystemTray
import "../../widgets"

// ===== TRAY =====
// Ported from home/waybar.nix's group/tray-expander -- no expand/collapse
// drawer here (that was purely a "hide icons behind a caret" space-saving
// trick, not core behavior), just every registered StatusNotifierItem laid
// out plainly. Left click activates the item (its usual primary action);
// right click opens the item's real DBusMenu when it has one -- most tray
// apps (NetworkManager, audio mixers, etc.) only populate their actual
// menu on secondaryActivate/right click, not on the primary activate().
// Falls back to a ContextMenu(x,y) D-Bus call for the apps with no DBusMenu
// (hasMenu false) -- that's the SNI spec's way of telling the item to show
// its own native menu itself. Wine's built-in XEmbed-to-SNI bridge (used by
// the Genshin/HoYoPlay launcher's tray icon, among others) is exactly this:
// no DBusMenu, but ContextMenu still pops its real win32 menu. Quickshell's
// own display() looks like it should cover this but only ever renders a
// real DBusMenu -- for a menu-less item it just logs "No menu present" and
// does nothing, and ContextMenu itself isn't exposed to QML at all. So this
// shells out to scripts/coel-tray-contextmenu.sh, which re-finds the item's
// D-Bus address (QML only exposes id/title, not that) and calls it directly.
//
// Genshin specifically is special-cased past that fallback into the real
// dropdown instead (see TrayDropdown.qml): calling its ContextMenu also
// un-minimizes its main window into the fixed 1280x720 floating state from
// hyprland.lua's window rule, which then sits behind (and dwarfs) the
// actual small popup. Its menu is only ever "Open Main Window"/"Exit
// Program" anyway, so TrayDropdown just hardcodes those two instead of
// invoking Wine's native popup at all.
//
// The menu itself is TrayDropdown.qml (sysPanel/dropdowns), a real
// Popup.qml-chrome dropdown like every other bar button here -- not
// QsMenuAnchor's native platform popup (tried first: needs `//@ pragma
// UseQApplication` + a full quickshell restart just to call .open(), and
// even then opened flush against the very top of the screen, blocking
// everything, with none of this panel's own styling). root.trayMenuItem
// (Panel.qml) carries which SystemTrayItem was right-clicked over to that
// shared dropdown, since a single Popup instance is reused for every tray
// icon rather than giving each one its own.
//
// Chip chrome (26px, radius 5, hover background, dim-until-hovered color)
// and the trailing separator both match the mock exactly -- 2px between
// icons, 8px before the divider, 4px after it. The separator reuses
// root.hoverColor rather than a hardcoded hex: the mock's border-right and
// its hover background are the same #404754, not a coincidence worth
// duplicating as a second magic value.
RowLayout {
  id: trayRoot
  spacing: 2

  readonly property string contextMenuScript: Qt.resolvedUrl("../../scripts/coel-tray-contextmenu.sh").toString().replace("file://", "")

  Process { id: contextMenuProc }

  Repeater {
    model: SystemTray.items

    delegate: Item {
      id: trayItem
      required property var modelData

      implicitWidth: 26
      implicitHeight: 26

      Rectangle {
        anchors.fill: parent
        radius: Globals.eyeCandyOff ? 0 : 5
        color: trayMouseArea.containsMouse ? root.hoverColor : "transparent"
      }

      IconImage {
        anchors.centerIn: parent
        source: trayItem.modelData.icon
        implicitSize: 16
      }

      MouseArea {
        id: trayMouseArea
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: (mouse) => {
          if (mouse.button === Qt.RightButton) {
            // Genshin's launcher has no DBusMenu either, but gets the real
            // dropdown anyway -- see the file-level comment for why.
            const useDropdown = trayItem.modelData.hasMenu || trayItem.modelData.title === "Genshin Impact";
            if (useDropdown) {
              // Right-clicking a *different* icon while another's menu is
              // already open should switch straight to it, not close --
              // only re-right-clicking the same icon that's already open
              // toggles closed. Checking trayMenuItem too, not just
              // openPopup === "tray", is what tells those two cases apart.
              if (root.openPopup === "tray" && root.trayMenuItem === trayItem.modelData) {
                root.openPopup = "";
              } else {
                root.trayMenuItem = trayItem.modelData;
                root.popupOriginX = trayItem.mapToItem(null, trayItem.width / 2, 0).x;
                root.openPopup = "tray";
              }
            } else {
              // No DBusMenu -- see the file-level comment for why this
              // shells out instead of using Quickshell's own display().
              const pt = trayItem.mapToItem(null, mouse.x, mouse.y);
              contextMenuProc.exec(["bash", trayRoot.contextMenuScript,
                trayItem.modelData.id, trayItem.modelData.title,
                String(Math.round(pt.x)), String(Math.round(pt.y))]);
            }
          } else {
            trayItem.modelData.activate();
          }
        }
      }
    }
  }

  Rectangle {
    visible: SystemTray.items.values.length > 0
    Layout.preferredWidth: 1
    Layout.fillHeight: true
    Layout.topMargin: 4
    Layout.bottomMargin: 4
    Layout.leftMargin: 8
    Layout.rightMargin: 4
    color: root.hoverColor
  }
}
