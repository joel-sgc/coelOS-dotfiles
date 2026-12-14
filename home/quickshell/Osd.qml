import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import QtQuick
import QtQuick.Layouts

import "./sysPanel/Phosphor.js" as Phosphor
import "./services"
import "./widgets"

// ===== OSD =====
// Replaces swayosd: a volume/brightness/media on-screen-display, ported
// from example/OSD.dc.html. Real data throughout, no hardcoded-UI-first
// pass needed here (simple enough, like the power menu's own "real
// commands went in directly during the port" precedent) -- every data
// source below is already a proven pattern elsewhere in this project:
//   - volume: Pipewire.defaultAudioSink, same API sysPanel/buttons/
//     Volume.qml already uses (PwObjectTracker required -- a PwNode's
//     audio properties stay inert until tracked).
//   - brightness: a FileView against HostConfig.backlight,
//     the exact same device + FileView quirks (blockWrites/atomicWrites
//     both false, or writes silently never take effect against a sysfs
//     pseudo-file) sysPanel/dropdowns/PowerDropdown.qml's own slider
//     already established.
//   - media: Quickshell.Services.Mpris -- genuinely new, the first real
//     MPRIS integration anywhere in this repo (the lock screen's own
//     MediaWidget.qml is explicitly fake/demo-driven, by its own
//     comment).
// Mic-mute is deliberately not covered here (stays launcher-only, per
// explicit scope decision) -- no mic state, no keybind added for it.
Scope {
  id: osdScope

  // ----- real volume -----
  readonly property var sink: Pipewire.defaultAudioSink
  readonly property bool muted: sink && sink.audio ? sink.audio.muted : false
  readonly property real vol: sink && sink.audio ? sink.audio.volume : 0
  PwObjectTracker { objects: osdScope.sink ? [osdScope.sink] : [] }

  // ----- real brightness -----
  readonly property string backlightDevice: HostConfig.backlight
  FileView {
    id: brightnessFile
    path: osdScope.backlightDevice ? osdScope.backlightDevice + "/brightness" : ""
    watchChanges: true
    onFileChanged: reload()
    blockWrites: false
    atomicWrites: false
  }
  FileView {
    id: maxBrightnessFile
    path: osdScope.backlightDevice ? osdScope.backlightDevice + "/max_brightness" : ""
  }
  readonly property int maxBrightness: parseInt(maxBrightnessFile.text()) || 0
  readonly property int brightnessPct: maxBrightness > 0
    ? Math.round((parseInt(brightnessFile.text()) || 0) / maxBrightness * 100)
    : 0
  function setBrightnessPct(pct) {
    if (maxBrightness <= 0) return;
    const clamped = Math.max(1, Math.min(100, pct));
    brightnessFile.setText(String(Math.round(clamped / 100 * maxBrightness)));
  }

  // ----- real media -----
  // Prefers whichever player is actually playing, then one that at least
  // has real track metadata, falling back to just the first one Mpris
  // knows about -- there's no single "active" player concept in the MPRIS
  // spec itself. The metadata-first fallback is real, not theoretical:
  // confirmed live with two simultaneous kdeconnect.mpris_* players (one
  // per phone-side media session), one of them a genuinely empty
  // placeholder with no trackTitle/artist/art at all -- plain `list[0]`
  // picked that empty one every time instead of the real one.
  readonly property var player: {
    const list = Mpris.players.values;
    for (const p of list) if (p.isPlaying) return p;
    for (const p of list) if (p.trackTitle && p.trackTitle.length > 0) return p;
    return list.length > 0 ? list[0] : null;
  }
  function fmtTime(sec) {
    const s = Math.max(0, Math.floor(sec || 0));
    return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
  }

  // ----- show/hide -----
  property string kind: "vol" // "vol" | "bri" | "media" | "caps" | "fn"
  property bool shown: false
  readonly property bool isLock: kind === "caps" || kind === "fn"
  Timer { id: hideTimer; interval: 1500; onTriggered: osdScope.shown = false }
  function flash(k) {
    osdScope.kind = k;
    osdScope.shown = true;
    hideTimer.restart();
  }

  // ----- lock keys -----
  // Caps lock is real: Hyprland's bind (home/hyprland.nix) only says "the key
  // was pressed", so after a beat to let the compositor flip the keyboard LED
  // we read that LED from sysfs. Fn lock comes from the patched Framework EC:
  // it taps F13 (lock on) / F14 (lock off), which home/hyprland.nix binds to
  // fnLockOn / fnLockOff, and /run/fnlock/state (kept current by the root
  // fnlockd service, modules/fnlock/nixos/fnlock.nix) is read once at startup
  // and on fnLockSync so a reload doesn't lose track of it.
  property bool caps: false
  property bool fnLock: false
  Timer { id: capsDelay; interval: 60; onTriggered: capsRead.running = true }
  Process {
    id: capsRead
    command: ["sh", "-c", "cat /sys/class/leds/*capslock/brightness 2>/dev/null"]
    stdout: StdioCollector {
      onStreamFinished: {
        osdScope.caps = text.split("\n").some(function (l) { return l.trim() !== "" && l.trim() !== "0"; });
        osdScope.flash("caps");
      }
    }
  }
  function capsLockPressed() { capsDelay.restart(); }
  Process {
    id: fnRead
    command: ["cat", "/run/fnlock/state"]
    stdout: StdioCollector {
      onStreamFinished: {
        const t = text.trim();
        if (t === "locked") osdScope.fnLock = true;
        else if (t === "unlocked") osdScope.fnLock = false;
      }
    }
  }
  Component.onCompleted: fnRead.running = true
  function fnLockSet(on) { fnLock = on; Sounds.toggle(on); flash("fn"); }

  // ----- real actions, called from the IpcHandler below -----
  // Volume moves on a 5% grid. A level off the grid (set by an app, or from
  // before) is first rounded DOWN to it: up then lands on the next step,
  // down on the step just below.
  function volSteps(v) { return Math.floor(v * 20 + 1e-3); }   // 0..20
  function setVolSteps(n) {
    const v = Math.max(0, Math.min(20, n)) / 20;
    sink.audio.volume = v;
    Sounds.volumeTick(v);
  }
  function volumeUp() {
    if (sink && sink.audio) {
      sink.audio.muted = false;
      setVolSteps(volSteps(sink.audio.volume) + 1);
    }
    flash("vol");
  }
  function volumeDown() {
    if (sink && sink.audio) {
      const n = volSteps(sink.audio.volume);
      setVolSteps(Math.abs(sink.audio.volume - n / 20) < 1e-3 ? n - 1 : n);
    }
    flash("vol");
  }
  function volumeMuteToggle() {
    if (sink && sink.audio) {
      const muted = !sink.audio.muted;
      sink.audio.muted = muted;
      Sounds.toggle(!muted);
    }
    flash("vol");
  }
  // Brightness keys use the same 5% grid as volume (rounding down onto it), and
  // never go below 1% (0 turns the panel off).
  function brightnessUp() { setBriSteps(Math.floor(brightnessPct / 5 + 1e-3) + 1); flash("bri"); }
  function brightnessDown() {
    const n = Math.floor(brightnessPct / 5 + 1e-3);
    setBriSteps(brightnessPct === n * 5 ? n - 1 : n);
    flash("bri");
  }
  function setBriSteps(n) {
    const pct = Math.max(1, Math.min(100, n * 5));
    setBrightnessPct(pct);
    Sounds.levelTick(pct / 100);
  }
  function mediaPlayPause() {
    if (player) { Sounds.toggle(!player.isPlaying); player.togglePlaying(); }
    flash("media");
  }
  function mediaNext() { if (player && player.canGoNext) { Sounds.play("launcher"); player.next(); } flash("media"); }
  function mediaPrevious() { if (player && player.canGoPrevious) { Sounds.play("launcher"); player.previous(); } flash("media"); }

  // `quickshell ipc -p ~/.nixos/home/quickshell call osd <fn>` -- what
  // home/hyprland.nix's XF86* media/volume/brightness keys call now,
  // replacing swayosd-client (volume/brightness) and a playerctl+
  // notify-send pipeline (media, which never had a real OSD before this).
  IpcHandler {
    target: "osd"
    function volumeUp(): void { osdScope.volumeUp(); }
    function volumeDown(): void { osdScope.volumeDown(); }
    function volumeMuteToggle(): void { osdScope.volumeMuteToggle(); }
    function brightnessUp(): void { osdScope.brightnessUp(); }
    function brightnessDown(): void { osdScope.brightnessDown(); }
    function mediaPlayPause(): void { osdScope.mediaPlayPause(); }
    function mediaNext(): void { osdScope.mediaNext(); }
    function mediaPrevious(): void { osdScope.mediaPrevious(); }
    function capsLock(): void { osdScope.capsLockPressed(); }
    function fnLockOn(): void { osdScope.fnLockSet(true); }
    function fnLockOff(): void { osdScope.fnLockSet(false); }
    function fnLockSync(): void { fnRead.running = true; }
  }

  // One per screen, shown on all of them simultaneously (not just the
  // focused one) -- matches real swayosd's own behavior, and unlike
  // Launcher/Notifications' click-or-keybind-triggered toggle, there's no
  // single "screen you meant" to resolve for a plain media-key press.
  Variants {
    model: Quickshell.screens

    delegate: Component {
      PanelWindow {
        id: osdWin
        required property var modelData
        screen: modelData

        // No left/right anchor -- same "omit the cross anchor to get
        // automatic horizontal centering" convention Popup.qml's own
        // centerHorizontally relies on.
        anchors { bottom: true }
        margins.bottom: 72

        implicitWidth: pill.implicitWidth
        implicitHeight: pill.implicitHeight

        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        visible: osdScope.shown

        Rectangle {
          id: pill
          implicitWidth: osdScope.kind === "media" ? 400 : osdScope.isLock ? 390 : 340
          // Directly off whichever row is actually active, +28 (14px top
          // and bottom) -- no intermediate wrapper Item in between anymore.
          // That wrapper's own `centerIn` still wasn't actually centering
          // the real rendered content (confirmed live, twice: a visible
          // top/bottom gap mismatch persisted even after switching to
          // centerIn), which turned out to mean the problem was never the
          // centering *mechanism* -- it was that both rows, pill, and the
          // wrapper were all separately guessing at the same height
          // instead of one one thing owning it. Each row now anchors its
          // own verticalCenter directly to `pill` (safe -- pill is a plain
          // Rectangle, not a Row/Column positioner, so this doesn't hit
          // the anchoring-a-positioner's-own-child issue documented
          // elsewhere in this project), and pill's own height is driven
          // by that exact same row, not a separate guess.
          implicitHeight: (osdScope.kind === "media" ? mediaRow.implicitHeight : osdScope.isLock ? lockRow.implicitHeight : levelRow.implicitHeight) + 28
          radius: Globals.eyeCandyOff ? 0 : 16
          color: Pal.base
          border.width: 1
          border.color: Pal.surface2
          opacity: osdScope.shown ? 1 : 0
          scale: osdScope.shown ? 1 : 0.98
          Behavior on opacity { NumberAnimation { duration: Globals.eyeCandyOff ? 0 : 180 } }
          Behavior on scale { NumberAnimation { duration: Globals.eyeCandyOff ? 0 : 180 } }

          // ----- level view (volume/brightness) -----
          RowLayout {
              id: levelRow
              visible: osdScope.kind !== "media" && !osdScope.isLock
              anchors.verticalCenter: parent.verticalCenter
              x: 14
              width: parent.width - 28
              spacing: 12

              Text {
                text: osdScope.kind === "bri"
                  ? (osdScope.brightnessPct < 35 ? Phosphor.icon("sun-dim") : Phosphor.icon("sun"))
                  : (osdScope.muted || osdScope.vol === 0 ? Phosphor.icon("speaker-x") : osdScope.vol < 0.5 ? Phosphor.icon("speaker-low") : Phosphor.icon("speaker-high"))
                font.family: "Phosphor"
                font.pixelSize: 20
                color: osdScope.kind === "bri" ? Pal.yellow : (osdScope.muted ? Pal.overlay1 : Pal.blue)
              }

              ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
                  Layout.fillWidth: true
                  spacing: 8
                  Text { text: osdScope.kind === "bri" ? "brightness" : (osdScope.muted ? "muted" : "volume"); color: Pal.overlay2; font.family: "JetBrains Mono"; font.pixelSize: 13 }
                  Item { Layout.fillWidth: true }
                  Text {
                    visible: osdScope.kind === "vol" && osdScope.sink !== null && osdScope.sink.description
                    text: osdScope.sink && osdScope.sink.description ? osdScope.sink.description : ""
                    color: Pal.overlay1
                    font.family: "JetBrains Mono"
                    font.pixelSize: 12
                    elide: Text.ElideRight
                    Layout.maximumWidth: 150
                  }
                }

                Rectangle {
                  Layout.fillWidth: true
                  height: 6
                  radius: Globals.eyeCandyOff ? 0 : 1
                  color: Pal.track
                  Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    radius: Globals.eyeCandyOff ? 0 : 1
                    width: parent.width * (osdScope.kind === "bri" ? osdScope.brightnessPct / 100 : (osdScope.muted ? 0 : osdScope.vol))
                    color: osdScope.kind === "bri" ? Pal.yellow : Pal.blue
                  }
                }
              }

              Text {
                text: osdScope.kind === "bri" ? (osdScope.brightnessPct + "%") : (osdScope.muted ? "—" : Math.round(osdScope.vol * 100) + "%")
                color: osdScope.kind === "bri" ? Pal.subtext1 : (osdScope.muted ? Pal.overlay1 : Pal.subtext1)
                font.family: "JetBrains Mono"
                font.pixelSize: 13
                Layout.alignment: Qt.AlignRight
              }
            }

          // ----- lock view (caps lock / fn lock) -----
          RowLayout {
            id: lockRow
            visible: osdScope.isLock
            anchors.verticalCenter: parent.verticalCenter
            x: 14
            width: parent.width - 28
            spacing: 12

            readonly property bool isCaps: osdScope.kind === "caps"
            readonly property bool on: isCaps ? osdScope.caps : osdScope.fnLock
            readonly property color accent: isCaps ? Pal.yellow : Pal.teal
            readonly property color tone: on ? accent : Pal.overlay2

            // keycap: 1px border, thicker bottom edge, status LED top-left
            Rectangle {
              width: 40; height: 40
              radius: Globals.eyeCandyOff ? 0 : 6
              color: lockRow.on ? lockRow.accent : Pal.surface2
              Rectangle {
                anchors { fill: parent; leftMargin: 1; rightMargin: 1; topMargin: 1; bottomMargin: 3 }
                radius: Globals.eyeCandyOff ? 0 : 5
                color: Pal.mantle
              }
              Text {
                x: (parent.width - width) / 2
                y: (parent.height - 2 - height) / 2
                text: Phosphor.icon(lockRow.isCaps ? "text-aa" : "keyboard")
                font.family: lockRow.on && Qt.fontFamilies().indexOf("Phosphor-Fill") >= 0 ? "Phosphor-Fill" : "Phosphor"
                font.pixelSize: 18
                color: lockRow.tone
              }
              Rectangle {
                x: 5; y: 4; width: 5; height: 5
                radius: Globals.eyeCandyOff ? 0 : 3
                color: lockRow.on ? lockRow.accent : Pal.track
              }
            }

            ColumnLayout {
              Layout.fillWidth: true
              spacing: 0
              RowLayout {
                spacing: 6
                Text { text: lockRow.isCaps ? "caps lock" : "fn lock"; color: Pal.overlay2; font.family: "JetBrains Mono"; font.pixelSize: 13 }
                Text { text: lockRow.on ? "on" : "off"; color: lockRow.tone; font.family: "JetBrains Mono"; font.pixelSize: 13 }
              }
              Text {
                Layout.fillWidth: true
                text: lockRow.isCaps
                  ? (lockRow.on ? "TYPING IN CAPITALS" : "typing in lowercase")
                  : (lockRow.on ? "f1–f12 send function keys" : "f1–f12 send media keys")
                color: Pal.overlay1
                font.family: "JetBrains Mono"
                font.pixelSize: 12
                elide: Text.ElideRight
              }
            }

            RowLayout {
              spacing: 4
              Repeater {
                model: [
                  { id: "caps", label: "caps", color: Pal.yellow },
                  { id: "fn", label: "fn", color: Pal.teal }
                ]
                delegate: Rectangle {
                  id: chip
                  required property var modelData
                  readonly property bool active: modelData.id === osdScope.kind
                  readonly property bool v: modelData.id === "caps" ? osdScope.caps : osdScope.fnLock
                  implicitWidth: chipRow.implicitWidth + 12
                  implicitHeight: chipRow.implicitHeight
                  radius: Globals.eyeCandyOff ? 0 : 2
                  color: active ? Pal.surface1 : "transparent"
                  Row {
                    id: chipRow
                    anchors.centerIn: parent
                    spacing: 5
                    Rectangle {
                      anchors.verticalCenter: parent.verticalCenter
                      width: 5; height: 5
                      radius: Globals.eyeCandyOff ? 0 : 3
                      color: chip.v ? chip.modelData.color : Pal.surface2
                    }
                    Text {
                      text: chip.modelData.label
                      color: chip.active ? Pal.subtext1 : chip.v ? Pal.overlay2 : Pal.overlay1
                      font.family: "JetBrains Mono"
                      font.pixelSize: 11
                    }
                  }
                }
              }
            }
          }

          // ----- media view -----
          RowLayout {
              id: mediaRow
              visible: osdScope.kind === "media"
              anchors.verticalCenter: parent.verticalCenter
              x: 14
              width: parent.width - 28
              spacing: 12

              Rectangle {
                width: 44; height: 44; radius: Globals.eyeCandyOff ? 0 : 8
                color: Pal.mantle
                clip: true
                Image {
                  id: artImg
                  anchors.fill: parent
                  source: osdScope.player && osdScope.player.trackArtUrl ? osdScope.player.trackArtUrl : ""
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  visible: status === Image.Ready
                }
                Text {
                  visible: artImg.status !== Image.Ready
                  anchors.centerIn: parent
                  text: Phosphor.icon("music-notes")
                  font.family: "Phosphor"
                  font.pixelSize: 20
                  color: Pal.overlay1
                }
              }

              ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                RowLayout {
                  Layout.fillWidth: true
                  spacing: 6
                  Text {
                    text: osdScope.player && osdScope.player.isPlaying ? "▶" : "❚❚"
                    color: osdScope.player && osdScope.player.isPlaying ? Pal.green : Pal.yellow
                    font.family: "JetBrains Mono"
                    font.pixelSize: 12
                  }
                  Text {
                    Layout.fillWidth: true
                    text: osdScope.player ? osdScope.player.trackTitle : "no player"
                    color: Pal.text
                    font.family: "JetBrains Mono"
                    font.pixelSize: 13
                    elide: Text.ElideRight
                  }
                }
                Text {
                  Layout.fillWidth: true
                  text: osdScope.player ? (osdScope.player.trackArtist + " · " + osdScope.player.identity) : ""
                  color: Pal.overlay2
                  font.family: "JetBrains Mono"
                  font.pixelSize: 12
                  elide: Text.ElideRight
                }
                RowLayout {
                  Layout.fillWidth: true
                  spacing: 8
                  Text { text: osdScope.player ? osdScope.fmtTime(osdScope.player.position) : "0:00"; color: Pal.overlay1; font.family: "JetBrains Mono"; font.pixelSize: 11 }
                  Rectangle {
                    Layout.fillWidth: true
                    height: 3
                    radius: Globals.eyeCandyOff ? 0 : 1
                    color: Pal.track
                    Rectangle {
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.bottom: parent.bottom
                      radius: Globals.eyeCandyOff ? 0 : 1
                      width: osdScope.player && osdScope.player.length > 0 ? parent.width * Math.max(0, Math.min(1, osdScope.player.position / osdScope.player.length)) : 0
                      color: Pal.blue
                    }
                  }
                  Text { text: osdScope.player ? osdScope.fmtTime(osdScope.player.length) : "0:00"; color: Pal.overlay1; font.family: "JetBrains Mono"; font.pixelSize: 11 }
                }
              }

              // Matches the mock's own transport cluster: prev/next are
              // plain icon buttons, play/pause gets a visible accent
              // border so the primary action actually stands out instead
              // of all three looking identical.
              RowLayout {
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                Rectangle {
                  width: 28; height: 28; radius: Globals.eyeCandyOff ? 0 : 6
                  color: prevMouse.containsMouse ? Pal.surface1 : "transparent"
                  Text {
                    anchors.centerIn: parent
                    text: Phosphor.icon("skip-back")
                    font.family: "Phosphor"
                    font.pixelSize: 15
                    color: Pal.overlay2
                  }
                  MouseArea { id: prevMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: osdScope.mediaPrevious() }
                }
                Rectangle {
                  width: 28; height: 28; radius: Globals.eyeCandyOff ? 0 : 6
                  color: toggleMouse.containsMouse ? Pal.surface1 : "transparent"
                  border.width: 1
                  border.color: Pal.blue
                  Text {
                    anchors.centerIn: parent
                    text: osdScope.player && osdScope.player.isPlaying ? Phosphor.icon("pause") : Phosphor.icon("play")
                    font.family: "Phosphor"
                    font.pixelSize: 15
                    color: Pal.blue
                  }
                  MouseArea { id: toggleMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: osdScope.mediaPlayPause() }
                }
                Rectangle {
                  width: 28; height: 28; radius: Globals.eyeCandyOff ? 0 : 6
                  color: nextMouse.containsMouse ? Pal.surface1 : "transparent"
                  Text {
                    anchors.centerIn: parent
                    text: Phosphor.icon("skip-forward")
                    font.family: "Phosphor"
                    font.pixelSize: 15
                    color: Pal.overlay2
                  }
                  MouseArea { id: nextMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: osdScope.mediaNext() }
                }
              }
            }
          }
        }
      }
    }
  }
