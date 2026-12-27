import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

import "./buttons"
import "./dropdowns"
import "../island"
import "../island/sources"
import "../desktop/data"
import "../services"
import "../widgets"

// One PanelWindow per screen, same Variants-over-Quickshell.screens pattern
// as Border.qml (which already did this) -- Panel used to be a single bare
// PanelWindow with no `screen` set, so it only ever rendered on whichever
// screen Quickshell picked as the default, unlike Border which already
// spans every monitor. shell.qml's own `Panel { colors: ...; bgColor: ...;
// fgColor: ... }` usage doesn't need to change for this -- those three
// properties just moved from the PanelWindow itself up to this file's new
// top-level Scope, which is what shell.qml is actually binding to either
// way.
//
// `id: root` staying on the PanelWindow (not the outer Scope) is
// deliberate: every child file (Workspaces.qml, Buttons.qml -> Button.qml
// -> Cpu/Battery/Bluetooth/Network/Volume.qml) reaches panel state via an
// unqualified `root.fgColor`/`root.colors`/`root.workspaceCount` -- that
// resolves through QML's context-parent chain to whichever object actually
// has `id: root`, wherever it's declared, so keeping it directly on the
// PanelWindow (same relative position as before) is what keeps all of
// that working unchanged. The `Component { }` wrapper Variants requires
// gives this PanelWindow its own separate id-scope, so reusing "root"
// here doesn't clash with anything outside it.
Scope {
  id: panelScope

  property var bgColor: Pal.base
  property var fgColor: Pal.subtext1
  property var mutedColor: Pal.overlay1
  property var hoverColor: Pal.surface2
  property var colors: [
    Pal.blue,  // Blue
    Pal.red,  // Red
    Pal.yellow,  // Yellow
    Pal.green,  // Green
    Pal.mauve   // Purple
  ]
  property int barHeight: 36
  // The one process-wide NotificationsBackend instance (Notifications.qml,
  // instantiated once in shell.qml) -- threaded down the same way as
  // bgColor/fgColor/colors above, read by Bell.qml (badge/dnd icon) and
  // NotificationsDropdown.qml (real history/actions) via root.notifications.
  property var notifications: null

  // Fed from Border.qml's own readyScreens (threaded through shell.qml) --
  // this Variants' model used to be Quickshell.screens directly, racing
  // Border's own identical Variants for which one's per-screen window the
  // compositor saw created first (what decides same-layer stacking order).
  // Gating this one's model on "screens Border has already created a
  // window for" makes Panel's window structurally always-later, hence
  // always on top, instead of leaving it to chance -- see Border.qml's
  // own readyScreens comment for the full story (confirmed live: correct
  // on the primary monitor, backwards on the secondary).
  property var readyScreens: []

  // Bubbled up from whichever screen's Logo button was clicked, since
  // shell.qml owns the actual Launcher open/closed state (one launcher
  // instance shared across every screen, not per-screen state like
  // openPopup below) and needs to know which screen to show it on.
  signal launcherToggleRequested(var screen)
  // The reverse direction -- shell.qml calls this (via LauncherPanel's
  // "panels" category) to open a specific dropdown on a specific screen,
  // same as clicking that screen's own bar button would. A signal rather
  // than a settable property because openPopup lives per-screen inside
  // the Variants delegate below, not on panelScope itself.
  signal openPanelRequested(var screen, string name)

  // Suppresses every dropdown's own focus-grab auto-close (Popup.qml)
  // while a screenshot is in progress -- coel-screenshot.sh's
  // wayfreeze/slurp steal keyboard/pointer focus to do their job, which
  // would otherwise close whatever popup is open right as it's being
  // screenshotted. coel-screenshot.sh brackets its whole run with
  // `quickshell ipc call screenshot start`/`stop`; the Timer below is a
  // safety net so a killed/crashed screenshot script can't leave popups
  // permanently unable to close.
  property bool screenshotting: false

  IpcHandler {
    target: "screenshot"
    function start(): void { panelScope.screenshotting = true; }
    function stop(): void { panelScope.screenshotting = false; }
  }

  // `ipc call panel open network` (bluetooth, network, audio, system, power,
  // calendar, notifications) on the focused monitor's bar; `close` shuts it.
  IpcHandler {
    target: "panel"
    function open(name: string): void { panelScope.openPanelRequested(panelScope.focusedScreen(), name); }
    function close(): void { panelScope.openPanelRequested(panelScope.focusedScreen(), ""); }
  }
  function focusedScreen() {
    const m = Hyprland.focusedMonitor;
    return Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0];
  }

  // ---- live-activity island (../island/) ----
  // One engine for every bar; each screen's IslandView below mirrors it.
  IslandEngine {
    id: island
    dnd: panelScope.notifications ? panelScope.notifications.quiet : false
    sources: [printerSource, assistantSource, calendarSource, musicSource, demoSource, systemSource, shareSource, diskSource]
  }
  // A glance the desktop made redundant: flash its card instead.
  Connections {
    target: island
    function onCardFlash(cardId) { DeskState.flash(cardId); }
  }
  // The greeting, when it lands on windows: one 5 s glance (desktop/Greeting.qml).
  Connections {
    target: DeskState
    function onGreetGlance(parts) { island.glance({ id: "greeting", ms: 5000, accent: Pal.yellow, force: true, parts: parts }); }
  }
  PrinterSource { id: printerSource; engine: island }
  AssistantSource { id: assistantSource; engine: island }
  AnswerTooltip { id: answerTooltip }
  RegionPicker { id: regionPicker; barHeight: panelScope.barHeight; onCancelled: assistantSource.clear() }
  CalendarSource { id: calendarSource; engine: island }
  MusicSource { id: musicSource; engine: island }
  DemoSource { id: demoSource; engine: island }
  SystemJobSource { id: systemSource; engine: island; screenFn: () => panelScope.focusedScreen() }
  ShareSource { id: shareSource; engine: island }
  DiskSource { id: diskSource; engine: island }

  // coel-ask-screen (scripts/coel-ask-screen.sh) calls these; keep the names.
  IpcHandler {
    target: "assistant"
    function working(): void { regionPicker.stop(); answerTooltip.close(); assistantSource.working(); }
    function done(preview: string): void { assistantSource.done(preview); }
    function fail(message: string): void { assistantSource.fail(message); }
    function clear(): void { regionPicker.stop(); answerTooltip.close(); assistantSource.clear(); }
    function region(replyPath: string, color: string): void { answerTooltip.close(); assistantSource.region(); regionPicker.start(replyPath, color); }
    function regionLC(replyPath: string, color: string): void { answerTooltip.close(); regionPicker.start(replyPath, color); }
    function tooltip(answer: string, x: int, y: int, color: string): void { answerTooltip.show(answer, x, y, color); }
  }

  // Mock states for the hardcoded-UI pass:
  //   island demo print|heat|pause|fault|fail|done|clear|live (printer; live = back to the real one)
  //   island demo rec|clear-demo                          (recording chip; no real source yet)
  //   island demo ai|ai-done|ai-fail                     (assistant)
  //   island demo job-build|job-queued|job-purge|job-done|job-fail|job-evalfail|job-live (system jobs)
  IpcHandler {
    target: "island"
    function demo(what: string): void {
      if (what === "ai") assistantSource.working();
      else if (what === "ai-done") assistantSource.done("Clone the key before the loop, then self.items.remove(&k)");
      else if (what === "ai-fail") assistantSource.fail("claude failed");
      else if (what === "rec") demoSource.demo(what);
      else if (what === "clear-demo") demoSource.demo("clear");
      else if (what.startsWith("job-")) SystemJob.demo(what.slice(4));
      else printerSource.demo(what);
    }
    function dismiss(): void { island.cancel(); island.dismissInterrupt(""); }
    function card(): void { island.openCard("auto", true, panelScope.focusedScreen()); }
    // `ipc call island system job|purge|log`: the system card on its own.
    function system(tab: string): void { SystemJob.showCard(tab); }
  }

  Timer {
    interval: 10000
    running: panelScope.screenshotting
    onTriggered: panelScope.screenshotting = false
  }

  Variants {
    model: panelScope.readyScreens

    delegate: Component {
      PanelWindow {
        id: root
        required property var modelData
        screen: modelData

        property var bgColor: panelScope.bgColor
        property var fgColor: panelScope.fgColor
        property var mutedColor: panelScope.mutedColor
        property var hoverColor: panelScope.hoverColor
        property var colors: panelScope.colors
        property int barHeight: panelScope.barHeight
        property var notifications: panelScope.notifications

        // Which dropdown (if any) is open, by name -- "" means none.
        // A single string rather than one bool per button so opening one
        // popup always closes any other (matches the design mock's own
        // togglePwr/toggleBt/etc, each of which zeroes out every other
        // *Open flag) without an O(n^2) tangle of "close everyone else"
        // calls as more dropdowns get wired up across phases 3-6.
        property string openPopup: ""
        // Calendar dropdown pilot: lazy-loaded (LazyLoader below) so its
        // SQLite connection, live clock Timer, and 42-cell month grid only
        // exist while actually open, not permanently resident on both
        // monitors for the whole session. calAlive mirrors openPopup with a
        // grace period past close matching Popup.qml's own 150ms slide-out
        // (Behavior on slide), so the closing animation still plays before
        // the LazyLoader tears the item down. Reopening always lands back
        // on "today": todos themselves persist in SQLite (reloaded fresh on
        // each recreation via loadTodos()), only the transient
        // selected-day/todo-index navigation state resets.
        property bool calAlive: false
        function calSync() {
          if (root.openPopup === "calendar") { calCloseTimer.stop(); calAlive = true; }
          else calCloseTimer.restart();
        }
        Timer { id: calCloseTimer; interval: 180; onTriggered: root.calAlive = false }

        // Same lazy-load pattern as calendar above, for the dropdowns that
        // have nothing needing to survive being closed (no background
        // socket/listener, no "always running so the graph is full on open"
        // timer -- bluetooth/power/system all have one of those and are
        // deliberately left eager for now, see that audit's own notes).
        property bool notifAlive: false
        function notifSync() {
          if (root.openPopup === "notifications") { notifCloseTimer.stop(); notifAlive = true; }
          else notifCloseTimer.restart();
        }
        Timer { id: notifCloseTimer; interval: 180; onTriggered: root.notifAlive = false }

        property bool trayAlive: false
        function traySync() {
          if (root.openPopup === "tray") { trayCloseTimer.stop(); trayAlive = true; }
          else trayCloseTimer.restart();
        }
        Timer { id: trayCloseTimer; interval: 180; onTriggered: root.trayAlive = false }

        property bool networkAlive: false
        function networkSync() {
          if (root.openPopup === "network") { networkCloseTimer.stop(); networkAlive = true; }
          else networkCloseTimer.restart();
        }
        Timer { id: networkCloseTimer; interval: 180; onTriggered: root.networkAlive = false }

        property bool audioAlive: false
        function audioSync() {
          if (root.openPopup === "audio") { audioCloseTimer.stop(); audioAlive = true; }
          else audioCloseTimer.restart();
        }
        Timer { id: audioCloseTimer; interval: 180; onTriggered: root.audioAlive = false }

        // Bluetooth's own backend (adapter/pairing state, agent socket) now
        // lives in BluetoothBackend (services/), always alive regardless of
        // this dropdown -- see its own header comment -- so the dropdown
        // itself is safe to lazy-load the same way as the five above.
        property bool btAlive: false
        function btSync() {
          if (root.openPopup === "bluetooth") { btCloseTimer.stop(); btAlive = true; }
          else btCloseTimer.restart();
        }
        Timer { id: btCloseTimer; interval: 180; onTriggered: root.btAlive = false }
        // An agent question can arrive at any time, including while this
        // dropdown doesn't exist -- BluetoothBackend.attentionRequested
        // (not the dropdown's own, now-removed signal of the same name)
        // reopens it.
        Connections { target: BluetoothBackend; function onAttentionRequested() { root.openPopup = "bluetooth"; } }

        function syncAllPopups() {
          calSync(); notifSync(); traySync(); networkSync(); audioSync(); btSync();
        }
        onOpenPopupChanged: syncAllPopups()
        Component.onCompleted: syncAllPopups()
        // Which SystemTrayItem (Quickshell.Services.SystemTray) the tray's
        // shared dropdown below is currently showing -- Tray.qml sets this
        // right before setting openPopup = "tray", since a single Popup
        // instance is reused for every tray icon rather than giving each
        // one its own (there can be any number of them, unlike the fixed
        // bluetooth/network/audio/system buttons).
        property var trayMenuItem: null
        // Centre x (in this bar window) of the button whose popup is opening:
        // Popup.qml grows the dropdown out of that point. Set by the button.
        property real popupOriginX: width / 2

        Connections {
          target: panelScope
          function onOpenPanelRequested(screen, name) {
            if (screen === root.screen) root.openPopup = name;
          }
        }

        // Workspaces are a grid in rows of 100 (see home/hyprland/hyprland.lua): row 0 is
        // 1..100, row 1 is 101..200. The grid is shared by every monitor; each monitor sits on
        // a row of it (all on the same one by default), and each bar shows the row of its own
        // monitor, with that monitor's workspace as the active chip.
        readonly property var barMonitor: Hyprland.monitorFor(root.screen)
        readonly property int barWsId: barMonitor && barMonitor.activeWorkspace ? barMonitor.activeWorkspace.id : -1
        property int workspaceRow: barWsId >= 1 ? Math.floor((barWsId - 1) / 100) : 0
        // 1-based column of the monitor's workspace within its row (the active chip).
        property int workspaceCol: barWsId >= 1 ? (barWsId - 1) % 100 + 1 : 1
        // Rows with at least one window open (row index -> true).
        property var workspaceRowsInUse: {
          const used = ({});
          for (const ws of Hyprland.workspaces.values) {
            if (ws.id >= 1 && ws.toplevels.values.length > 0) used[Math.floor((ws.id - 1) / 100)] = true;
          }
          return used;
        }
        property int workspaceCount: {
          let maxCol = 5;
          for (const ws of Hyprland.workspaces.values) {
            if (ws.id >= 1 && Math.floor((ws.id - 1) / 100) === workspaceRow)
              maxCol = Math.max(maxCol, (ws.id - 1) % 100 + 1);
          }
          return maxCol;
        }

        anchors {
          top: true
          left: true
          right: true
        }

        // Taller than the bar: the extra rows draw the frame's top line right
        // below it (formerly its own window in Border.qml). Only the bar
        // itself takes input and reserves space.
        implicitHeight: root.barHeight + 4
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: root.barHeight
        mask: Region { item: barArea }
        color: "transparent"

        // Top, not Overlay -- Overlay is wlr-layer-shell's "never
        // hidden, even by a fullscreen client" layer, which is why the
        // bar was staying visible over a fullscreen video player (real
        // user-reported bug). Border.qml is already correctly on Top
        // (and correctly disappears behind fullscreen content); this
        // brings the bar in line with it. Doesn't affect the popups'
        // own stacking above Border's frame -- Popup.qml sets its own
        // WlrLayershell.layer (still Overlay) independently on its own
        // separate PanelWindow, unrelated to what layer this one, the
        // bar strip itself, is on.
        WlrLayershell.layer: WlrLayer.Top

        Rectangle {
          width: parent.width
          height: root.barHeight
          color: root.bgColor
        }
        // The frame's top edge, between the rounded corners that Border.qml's
        // side strips draw (their inset is its ringSpan). Its Canvas puts the
        // line at y = borderWidth + 1 below the frame's top, 4px above the bar's
        // bottom edge, with 1.5px width and 13% Pal.text.
        Rectangle {
          x: 22
          width: parent.width - 44
          y: root.barHeight
          height: 1
          color: root.bgColor
        }
        Rectangle {
          x: 22
          width: parent.width - 44
          y: root.barHeight + 0.25
          height: 1.5
          antialiasing: true
          color: Qt.alpha(Pal.text, 0.13)
        }

        // Everything below lays out against the bar's own height, not the
        // taller window.
        Item {
          id: barArea
          width: parent.width
          height: root.barHeight

        RowLayout {
          anchors.verticalCenter: parent.verticalCenter
          spacing: 14

          Logo {
            Layout.leftMargin: 12
            onClicked: panelScope.launcherToggleRequested(root.screen)
          }

          Workspaces {  }
        }

        // The clock sits at the exact centre and never moves; the island docks
        // against its left edge (IslandView below), the bell hangs off its right.
        Clock {
          id: clock
          anchors.centerIn: parent
          active: root.openPopup === "calendar"
          onClicked: root.openPopup = root.openPopup === "calendar" ? "" : "calendar"
        }

        Bell {
          anchors.left: clock.right
          anchors.leftMargin: 4
          anchors.verticalCenter: parent.verticalCenter
          active: root.openPopup === "notifications"
          unreadCount: root.notifications ? root.notifications.unreadCount : 0
          dnd: root.notifications ? root.notifications.quiet : false
          onClicked: root.openPopup = root.openPopup === "notifications" ? "" : "notifications"
        }

        // Declared before the Popups: same Overlay layer, so dropdowns stack above it.
        IslandView {
          screen: root.screen
          barWindow: root
          engine: island
          barHeight: root.barHeight
          dockRight: clock.x - 4
          fullscreen: !!(root.barMonitor && root.barMonitor.activeWorkspace && root.barMonitor.activeWorkspace.hasFullscreen)
          emptyWs: !!(root.barMonitor && root.barMonitor.activeWorkspace && root.barMonitor.activeWorkspace.toplevels.values.length === 0)
          monitorFocused: Hyprland.focusedMonitor === root.barMonitor
        }

        Buttons {
          anchors.verticalCenter: parent.verticalCenter
          anchors.right: parent.right
          anchors.rightMargin: 12
        }

        // Popup is a PanelWindow (its own layer-shell surface), same Window
        // case as ShareModal/DiskModal/NetModal's LazyLoader wrapping, not
        // the plain-Item case that broke Launcher's own anchors -- no
        // anchors/sizing gotcha here, Popup sizes itself independently via
        // contentWidth/implicitHeight regardless of this LazyLoader.
        LazyLoader {
          active: root.calAlive

        Popup {
          id: calPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          // Starts closed (not bound straight to root.openPopup) so the
          // very first Popup this LazyLoader ever creates actually has a
          // false -> true *change* in `open` for slide's Behavior to
          // animate -- bound directly, a freshly created Popup's `open`
          // initializes already-true (calAlive and openPopup flip together,
          // same tick), which a Behavior never animates, only genuine
          // changes after creation. Re-bound live one tick later
          // (Qt.callLater) once this has rendered its closed frame, so
          // every open/close after that first one still tracks normally.
          open: false
          Component.onCompleted: Qt.callLater(() => { calPopup.open = Qt.binding(() => root.openPopup === "calendar"); })
          barHeight: root.barHeight
          centerHorizontally: true
          // 32px more than CalendarDropdown.qml's own implicitWidth (660)
          // -- Popup.qml's fixed 16px-per-side content padding, same
          // contract as every other dropdown here.
          contentWidth: 692
          onCloseRequested: root.openPopup = ""

          CalendarDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            popupOpen: root.openPopup === "calendar"
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        LazyLoader {
          active: root.notifAlive

        Popup {
          id: notifPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: false
          Component.onCompleted: Qt.callLater(() => { notifPopup.open = Qt.binding(() => root.openPopup === "notifications"); })
          barHeight: root.barHeight
          centerHorizontally: true
          // 0 (auto-size), not a fixed value like every other dropdown --
          // NotificationsDropdown.qml's own width legitimately changes
          // between its list (480) and split (700) view modes, and a fixed
          // contentWidth here would clip the wider one instead of letting
          // the frame track it.
          contentWidth: 0
          onCloseRequested: root.openPopup = ""

          NotificationsDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            popupOpen: root.openPopup === "notifications"
            backend: root.notifications
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        LazyLoader {
          active: root.trayAlive

        Popup {
          id: trayPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: false
          Component.onCompleted: Qt.callLater(() => { trayPopup.open = Qt.binding(() => root.openPopup === "tray"); })
          barHeight: root.barHeight
          // Rough estimate, same caveat as every other rightMargin here:
          // Tray sits *before* Bluetooth in Buttons.qml with no divider
          // between them, so this is bluetooth's own 230 plus its icon-only
          // chip width (~30px, per that comment) plus Buttons.qml's 8px
          // RowLayout spacing. A single fixed position for the whole tray
          // group, not one that tracks the specific icon clicked -- with a
          // variable number of tray icons there's no fixed pixel offset
          // that could track a specific one anyway.
          rightMargin: 268
          // 260 clipped real menu text (Steam's "Steam Linux Runtime 1.0
          // (scout)" lost its closing paren) -- widened. Popup.qml's
          // contentWidth is the *whole* frame including its fixed 32px
          // side padding, so this leaves ~308px for row content, not 340.
          contentWidth: 340
          onCloseRequested: root.openPopup = ""

          TrayDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            trayItem: root.trayMenuItem
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        Popup {
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: root.openPopup === "power"
          barHeight: root.barHeight
          rightMargin: 8
          contentWidth: 470
          onCloseRequested: root.openPopup = ""

          PowerDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            onCloseRequested: root.openPopup = ""
          }
        }

        LazyLoader {
          active: root.btAlive

        Popup {
          id: btPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: false
          Component.onCompleted: Qt.callLater(() => { btPopup.open = Qt.binding(() => root.openPopup === "bluetooth"); })
          barHeight: root.barHeight
          // Rough estimate of where the bluetooth button sits (it's not
          // the rightmost bar button, unlike power/battery, so this can't
          // just be a small fixed offset from the bar's right edge).
          // First guess (260) landed with the popup's right edge flush
          // against the button's *left* edge instead of under the
          // button -- short by roughly one button's width (icon-only, no
          // label, so just ~30px: 14px padding + ~16px glyph).
          rightMargin: 230
          contentWidth: 480
          onCloseRequested: root.openPopup = ""

          BluetoothDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        LazyLoader {
          active: root.networkAlive

        Popup {
          id: networkPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: false
          Component.onCompleted: Qt.callLater(() => { networkPopup.open = Qt.binding(() => root.openPopup === "network"); })
          barHeight: root.barHeight
          // Same rough-estimate caveat as bluetooth's rightMargin above.
          // First guess (195) was short by another button-unit the same
          // way bluetooth's first guess was -- shifted right by one more
          // increment on top of that correction.
          rightMargin: 145
          // Follows the dropdown: the ethernet tab is wider than wifi/hotspot.
          contentWidth: networkDropdown.implicitWidth + 32
          onCloseRequested: root.openPopup = ""

          NetworkDropdown {
            id: networkDropdown
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            popupOpen: root.openPopup === "network"
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        LazyLoader {
          active: root.audioAlive

        Popup {
          id: audioPopup
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: false
          Component.onCompleted: Qt.callLater(() => { audioPopup.open = Qt.binding(() => root.openPopup === "audio"); })
          barHeight: root.barHeight
          // Same rough-estimate caveat as bluetooth/network above --
          // Volume sits between Network and Cpu in Buttons.qml, so this
          // should land somewhere short of network's 145, not yet
          // confirmed against the real bar.
          rightMargin: 90
          // Widened from the mock's 540 -- this machine's real ALSA
          // device names ("Radeon High Definition Audio Controller Pro
          // 7") run considerably longer than the mock's placeholder
          // names, and 540 wasn't leaving the name column enough room.
          contentWidth: 600
          onCloseRequested: root.openPopup = ""

          AudioDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            popupOpen: root.openPopup === "audio"
            onCloseRequested: root.openPopup = ""
          }
        }
        }

        Popup {
          screen: root.screen
          barWindow: root
          screenshotting: panelScope.screenshotting
          open: root.openPopup === "system"
          barHeight: root.barHeight
          // Same rough-estimate caveat as every other dropdown above --
          // Cpu sits directly before Battery (the rightmost button) in
          // Buttons.qml, so this should be small, just enough to clear
          // Battery's own width, not yet confirmed against the real bar.
          rightMargin: 50
          // 32px more than SystemDropdown.qml's own implicitWidth (788)
          // -- that's Popup.qml's fixed 16px-per-side content padding,
          // not a separate number (see AudioDropdown's own header
          // comment for why getting this relationship wrong overflows
          // the window's own surface).
          contentWidth: 820
          onCloseRequested: root.openPopup = ""

          SystemDropdown {
            fgColor: root.fgColor
            mutedColor: root.mutedColor
            hoverColor: root.hoverColor
            colors: root.colors
            popupOpen: root.openPopup === "system"
            onCloseRequested: root.openPopup = ""
          }
        }
        }
      }
    }
  }
}
