import Quickshell
import Quickshell.Widgets
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

import "./sysPanel"
import "./desktop"
import "./services"
import "./share"
import "./du"
import "./lan"
import "./widgets"

ShellRoot {
  id: root
  // UI sounds: created now (not on first use) so `ipc call sounds ...` works
  // from the start and the samples are preloaded.
  readonly property bool soundsActive: Sounds.active
  property var bgColor: Pal.base
  property var fgColor: Pal.subtext1
  // Dimmed/secondary text -- tray icons at rest, separators between button
  // groups. Same value the design mock uses for both roles.
  property var mutedColor: Pal.overlay1
  // Hover background for every bar chip (workspace, logo, clock, tray,
  // bt/net/audio/sys/pwr) -- also doubles as the tray group's separator
  // line color in the mock, which is the same #404754.
  property var hoverColor: Pal.surface2
  property var colors: [
    Pal.blue,  // Blue
    Pal.red,  // Red
    Pal.yellow,  // Yellow
    Pal.green,  // Green
    Pal.mauve   // Purple
  ]
  // Single source of truth for the bar's height -- Border needs it too
  // (its overlay leaves a barHeight-tall gap at the top), and Popup.qml's
  // instances anchor their top margin to it as well.
  property int barHeight: 36

  // One shared Launcher instance across every screen (not per-screen state
  // like Panel's own openPopup) -- launcherScreen is which screen it should
  // actually render on, set by whichever screen's Logo button opened it
  // (or, for the Hyprland-keybind path, Launcher.qml's own IpcHandler).
  property bool launcherOpen: false
  property var launcherScreen: null
  // Forces the launcher onto a specific category on open (currently just
  // "clipboard", via super+V) -- cleared on a plain toggle so a later
  // super+space doesn't keep re-forcing whatever category super+V last set.
  property string launcherRequestedCategory: ""
  // Restricts what the launcher searches at all while open (currently just
  // "emoji", via super+.) -- same clear-on-plain-toggle rule, and mutually
  // exclusive with launcherRequestedCategory (opening one clears the other,
  // so e.g. super+. after a super+V doesn't leave a stale clipboard jump
  // active underneath an emoji-only search).
  property string launcherRequestedScope: ""
  function toggleLauncher(screen) {
    launcherRequestedCategory = "";
    launcherRequestedScope = "";
    if (launcherOpen && launcherScreen === screen) launcherOpen = false;
    else { launcherScreen = screen; launcherOpen = true; }
  }
  function openLauncherCategory(screen, catId) {
    launcherRequestedScope = "";
    if (launcherOpen && launcherScreen === screen && launcherRequestedCategory === catId) {
      launcherOpen = false;
    } else {
      launcherScreen = screen;
      launcherRequestedCategory = catId;
      launcherOpen = true;
    }
  }
  function openLauncherScope(screen, scope) {
    launcherRequestedCategory = "";
    if (launcherOpen && launcherScreen === screen && launcherRequestedScope === scope) {
      launcherOpen = false;
    } else {
      launcherScreen = screen;
      launcherRequestedScope = scope;
      launcherOpen = true;
    }
  }

  // Wraparound border -- borderColor is intentionally bound to the opaque
  // bgColor here rather than left at Border.qml's own translucent default;
  // confirmed with the user, not an oversight.
  //
  // Declared *before* Panel below, deliberately: both are on WlrLayer.Top
  // now (Panel used to be Overlay, moved to Top to fix a real "bar stays
  // visible over fullscreen" bug -- see Panel.qml's own comment on its
  // WlrLayershell.layer). Two windows sharing one wlr-layer-shell layer
  // stack by creation order (confirmed live via `hyprctl -j layers`: both
  // show up on level 2, in the same order they're instantiated here, and
  // paint order follows that list with the later one on top) -- with
  // Panel declared first as it used to be, Border ended up rendering over
  // it. Border first, Panel second puts the bar back on top while both
  // stay correctly coverable by a fullscreen client.
  Border {
    id: border
    borderColor: root.bgColor
    barHeight: root.barHeight
  }

  // Waybar-like panel
  Panel {
    id: panel
    colors: root.colors
    bgColor: root.bgColor
    fgColor: root.fgColor
    mutedColor: root.mutedColor
    hoverColor: root.hoverColor
    barHeight: root.barHeight
    notifications: notifications.backend
    // See Border.qml/Panel.qml's own readyScreens comments -- this is
    // what makes Panel's per-screen window always get created after
    // Border's for that same screen, instead of racing it.
    readyScreens: border.readyScreens
    onLauncherToggleRequested: (screen) => root.toggleLauncher(screen)
  }

  // Singletons load on first use; the mic level locks must apply from the start.
  readonly property var volumeLocks: VolumeLocks.locks

  // The wallpaper itself, with its swap animation -- see Wallpaper.qml
  Wallpaper {}

  // The context-aware desktop (mode chip, hero / rail / shelf cards) -- see desktop/Desktop.qml
  Desktop {
    readyScreens: border.readyScreens
    barHeight: root.barHeight
  }

  // Polkit authentication agent -- see Polkit.qml
  Polkit {}

  // Volume/brightness/media OSD (replaces swayosd) -- see Osd.qml
  Osd {}

  // Notification toast stack + global toggle keybind -- see Notifications.qml
  Notifications {
    id: notifications
    onToggleRequested: (screen) => panel.openPanelRequested(screen, "notifications")
  }

  // Share modal (AirDrop, Quick Share, LocalSend) -- see share/ShareModal.qml
  ShareModal {}

  // Disk usage (super+D, or `ipc call diskusage toggle`) -- see du/DiskModal.qml
  DiskModal {}

  // Network map (super+shift+N, or `ipc call netscan toggle`) -- see lan/NetModal.qml
  NetModal {}

  // Workspace overview (four-finger swipe up) -- see Overview.qml
  Overview {}

  // Spotlight-style launcher (rofi replacement) -- see Launcher.qml
  Launcher {
    open: root.launcherOpen
    activeScreen: root.launcherScreen
    bgColor: root.bgColor
    fgColor: root.fgColor
    mutedColor: root.mutedColor
    hoverColor: root.hoverColor
    colors: root.colors
    notifications: notifications.backend
    requestedCategory: root.launcherRequestedCategory
    requestedScope: root.launcherRequestedScope
    onCloseRequested: root.launcherOpen = false
    onToggleRequested: (screen) => root.toggleLauncher(screen)
    onOpenCategoryRequested: (screen, catId) => root.openLauncherCategory(screen, catId)
    onOpenScopeRequested: (screen, scope) => root.openLauncherScope(screen, scope)
    // "panels" category items (Network/Bluetooth/.../Calendar) -- forward
    // straight into Panel's own openPopup state, same as clicking that
    // bar button directly would.
    onOpenPanelRequested: (screen, name) => panel.openPanelRequested(screen, name)
  }
}
