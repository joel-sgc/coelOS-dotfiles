import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"
import "../polkit"
import "Fingerprint.js" as Fp

// ===== FINGERPRINT ENROLLMENT (modal) =====
// Enroll and remove fingerprints, opened from the launcher's system tab. Shares
// the polkit dialog's look and its FingerprintRing. Drives fprintd's own tools
// (fprintd-list / -enroll / -delete); their output is parsed in Fingerprint.js.
//
// Enrolling and deleting need the user's password (polkit's default for
// net.reactivated.fprint.device.enroll), asked by Polkit.qml's dialog; this
// hides while that is up. The tool already holds the sensor by then, so the
// prompt can't be answered with a finger. The tools give up if the password
// takes longer than the D-Bus call timeout (about 25 s).
//
// The sensor is exclusive. While this holds it, the lock screen and polkit
// can't use it, so an enrollment nobody touches is dropped after idleTimer.
PanelWindow {
  id: root

  property bool shown: false
  property string mode: "enroll"        // enroll | remove: what Enter does
  property string phase: "pick"         // pick | enroll | done | error
  property int sel: 6                   // index into Fp.FINGERS (right index)

  property var enrolled: []
  property bool listed: false
  property string device: ""
  property string listError: ""

  property string finger: ""            // being enrolled
  property int stages: 0                // 0: unknown
  property int passed: 0
  property string status: ""
  property string tone: "listening"     // listening | good | bad
  property string output: ""
  property string armed: ""             // finger id or "all", awaiting a second press
  property string note: ""
  property bool noteIsError: false

  readonly property string user: Quickshell.env("USER") || ""
  readonly property var fingers: Fp.FINGERS
  readonly property var selected: fingers[sel]
  readonly property bool selEnrolled: enrolled.indexOf(selected.id) >= 0
  readonly property bool deleting: deleteProc.running
  readonly property real progress: phase === "done" ? 1 : phase === "error" ? 1
    : stages > 0 ? Math.min(passed, stages - 1) / stages : 0
  readonly property color ringColor: phase === "done" || tone === "good" ? Pal.green
    : phase === "error" || tone === "bad" ? Pal.red : Pal.blue

  function refresh() { if (!listProc.running) listProc.running = true; }

  function openFor(wanted) {
    const mon = Hyprland.focusedMonitor;
    if (mon) for (const s of Quickshell.screens) if (s.name === mon.name) root.screen = s;
    mode = wanted;
    phase = "pick";
    armed = "";
    note = "";
    sel = 6;
    listed = false;
    shown = true;
    refresh();
    Qt.callLater(() => keys.forceActiveFocus());
  }
  function close() {
    if (deleting) return;
    stopEnroll();
    phase = "pick";
    shown = false;
  }

  // Remove mode starts on something that can be removed.
  function selectEnrolled() {
    if (mode !== "remove" || selEnrolled || enrolled.length === 0) return;
    const i = fingers.findIndex(f => enrolled.indexOf(f.id) >= 0);
    if (i >= 0) sel = i;
  }
  function move(delta) {
    const hand = sel < 5 ? 0 : 5;
    sel = hand + (sel - hand + delta + 5) % 5;
    armed = "";
    note = "";
  }
  function switchHand() {
    sel = (sel + 5) % 10;
    armed = "";
    note = "";
  }

  function activate() {
    if (!listed || listError !== "" || deleting) return;
    if (mode === "remove") { remove(selected.id); return; }
    if (selEnrolled) {
      note = "already enrolled · x removes it";
      noteIsError = false;
      return;
    }
    startEnroll(selected.id);
  }

  // ----- enroll -----
  function startEnroll(id) {
    if (enrollProc.running) return;
    finger = id;
    passed = 0;
    output = "";
    armed = "";
    note = "";
    status = "touch the sensor";
    tone = "listening";
    phase = "enroll";
    stagesProc.running = true;
    enrollProc.command = ["stdbuf", "-oL", "fprintd-enroll", "-f", id, user];
    enrollProc.running = true;
    idleTimer.restart();
  }
  function stopEnroll() {
    idleTimer.stop();
    // Ending the process releases the sensor.
    if (enrollProc.running) enrollProc.running = false;
  }
  function cancelEnroll() {
    stopEnroll();
    phase = "pick";
    note = "enrollment cancelled";
    noteIsError = false;
  }
  function fail(reason) {
    stopEnroll();
    status = reason;
    phase = "error";
    refresh();
  }
  function onEnrollLine(line) {
    output += line + "\n";
    if (phase !== "enroll") return;
    const result = Fp.parseResult(line);
    if (result === "") return;
    const r = Fp.describe(result);
    if (r.kind === "fail") { fail(r.text); return; }
    status = r.text;
    if (r.kind === "done") {
      idleTimer.stop();
      phase = "done";
      refresh();
      return;
    }
    if (r.kind === "stage") passed += 1;
    tone = r.kind === "stage" ? "good" : "bad";
    idleTimer.restart();
    toneTimer.restart();
  }

  // ----- remove -----
  function remove(id) {
    if (deleting || !listed) return;
    if (id === "all" ? enrolled.length === 0 : enrolled.indexOf(id) < 0) {
      note = "nothing enrolled there";
      noteIsError = false;
      return;
    }
    const what = id === "all" ? "all fingerprints" : Fp.nameOf(id);
    if (armed !== id) {
      armed = id;
      note = "press again to remove " + what;
      noteIsError = true;
      return;
    }
    armed = "";
    note = "removing " + what + "…";
    noteIsError = false;
    deleteProc.target = id;
    // The tool prints its errors on stdout as well as stderr.
    deleteProc.command = ["sh", "-c", "exec fprintd-delete \"$@\" 2>&1", "sh", user]
      .concat(id === "all" ? [] : ["-f", id]);
    deleteProc.running = true;
  }

  Process {
    id: listProc
    command: ["sh", "-c", "fprintd-list \"$1\" 2>&1", "sh", root.user]
    stdout: StdioCollector {
      onStreamFinished: {
        const r = Fp.parseList(text);
        root.listError = r.ok ? "" : Fp.errorText(text);
        root.enrolled = r.enrolled;
        if (r.device !== "") root.device = r.device;
        const first = !root.listed;
        root.listed = true;
        if (first) root.selectEnrolled();
      }
    }
  }
  Process {
    id: stagesProc
    command: ["sh", "-c", "b='busctl --system'; s=net.reactivated.Fprint; "
      + "p=$($b call $s /net/reactivated/Fprint/Manager $s.Manager GetDefaultDevice | cut -d'\"' -f2); "
      + "$b get-property $s \"$p\" $s.Device num-enroll-stages"]
    stdout: StdioCollector { onStreamFinished: root.stages = Fp.parseStages(text) }
  }
  Process {
    id: enrollProc
    stdout: SplitParser { onRead: (line) => root.onEnrollLine(line) }
    stderr: SplitParser { onRead: (line) => root.onEnrollLine(line) }
    // Deferred so that the last lines are handled first.
    onExited: Qt.callLater(() => {
      if (root.phase === "enroll" && !enrollProc.running) root.fail(Fp.errorText(root.output));
    })
  }
  Process {
    id: deleteProc
    property string target: ""
    stdout: StdioCollector { id: deleteOut }
    onExited: (code) => {
      root.noteIsError = code !== 0;
      root.note = code !== 0 ? Fp.errorText(deleteOut.text)
        : "removed " + (deleteProc.target === "all" ? "all fingerprints" : Fp.nameOf(deleteProc.target));
      root.refresh();
    }
  }

  Timer { id: toneTimer; interval: 700; onTriggered: root.tone = "listening" }
  Timer { id: idleTimer; interval: 30000; onTriggered: root.fail("timed out waiting for a touch") }

  Connections {
    target: Globals
    function onPolkitActiveChanged() {
      if (root.phase !== "enroll") return;
      // Time spent typing the password doesn't count as an untouched sensor.
      if (Globals.polkitActive) idleTimer.stop();
      else idleTimer.restart();
    }
  }

  visible: shown && !Globals.polkitActive
  onVisibleChanged: if (visible) Qt.callLater(() => keys.forceActiveFocus())
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
  WlrLayershell.namespace: "coel-fingerprint"

  Rectangle {
    anchors.fill: parent
    color: Qt.alpha(Pal.scrim, 0.62)
    MouseArea { anchors.fill: parent }
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true
    Keys.onPressed: (e) => {
      e.accepted = true;
      if (e.key === Qt.Key_Escape) {
        if (root.phase === "enroll") root.cancelEnroll();
        else if (root.phase === "pick") root.close();
        else root.phase = "pick";
        return;
      }
      const enter = e.key === Qt.Key_Return || e.key === Qt.Key_Enter;
      if (root.phase === "done" || root.phase === "error") {
        if (enter) root.phase = "pick";
        return;
      }
      if (root.phase !== "pick") return;
      if (e.key === Qt.Key_Up || e.key === Qt.Key_K) root.move(-1);
      else if (e.key === Qt.Key_Down || e.key === Qt.Key_J) root.move(1);
      else if (e.key === Qt.Key_Left || e.key === Qt.Key_Right || e.key === Qt.Key_H || e.key === Qt.Key_L || e.key === Qt.Key_Tab) root.switchHand();
      else if (enter && !e.isAutoRepeat) root.activate();
      else if ((e.key === Qt.Key_X || e.key === Qt.Key_Delete) && !e.isAutoRepeat) root.remove(root.selected.id);
      else if (e.key === Qt.Key_A && !e.isAutoRepeat) root.remove("all");
      else e.accepted = false;
    }
  }

  Rectangle {
    id: dialog
    width: Math.min(460, root.width - 32)
    x: (root.width - width) / 2
    y: Math.max(24, (root.height - height) / 2)
    height: body.implicitHeight + 20
    radius: Globals.eyeCandyOff ? 0 : 16
    color: Pal.base
    border.width: 1
    border.color: root.phase === "done" ? Pal.green : Pal.surface2
    Behavior on border.color { ColorAnimation { duration: Globals.eyeCandyOff ? 0 : 200 } }

    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: body
      anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 16; rightMargin: 16; topMargin: 10 }
      spacing: 0

      // header
      RowLayout {
        Layout.fillWidth: true
        Layout.bottomMargin: 8
        spacing: 8
        PhIcon { name: "fingerprint"; font.pixelSize: 15; color: Pal.blue }
        Mono { text: root.mode === "remove" ? "remove fingerprint" : "enroll fingerprint"; font.weight: Font.Medium; color: Pal.blue }
        Mono { text: "─ fprintd ─"; color: Pal.overlay1 }
        Item { Layout.fillWidth: true }
        TextButton {
          onClicked: root.close()
          Mono { text: "[×]"; color: parent.parent.hovered ? Pal.red : Pal.overlay1 }
        }
      }

      Mono {
        Layout.fillWidth: true
        elide: Text.ElideRight
        text: root.device !== "" ? root.device : "fingerprint sensor"
        color: Pal.overlay1
      }

      // finger picker
      RowLayout {
        visible: root.phase === "pick"
        Layout.fillWidth: true
        Layout.topMargin: 16
        spacing: 10

        Repeater {
          model: ["left", "right"]
          delegate: Box {
            id: handBox
            required property string modelData
            required property int index
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            padTop: 14; padSide: 6; padBottom: 8
            legend: modelData + " hand"
            borderColor: Math.floor(root.sel / 5) === index ? Pal.blue : Pal.surface2

            Repeater {
              model: root.fingers.slice(handBox.index * 5, handBox.index * 5 + 5)
              delegate: Rectangle {
                id: fingerRow
                required property var modelData
                required property int index
                readonly property int at: handBox.index * 5 + index
                readonly property bool isSel: root.sel === at
                readonly property bool has: root.enrolled.indexOf(modelData.id) >= 0
                Layout.fillWidth: true
                implicitHeight: 24
                radius: Globals.eyeCandyOff ? 0 : 2
                color: root.armed === modelData.id || root.armed === "all" && has ? Qt.alpha(Pal.red, 0.18)
                  : isSel ? Pal.surface1 : "transparent"

                Mono {
                  anchors { left: parent.left; leftMargin: 6; verticalCenter: parent.verticalCenter }
                  text: (fingerRow.isSel ? "❯ " : "  ") + fingerRow.modelData.label
                  color: fingerRow.has ? Pal.green : fingerRow.isSel ? Pal.subtext1 : Pal.overlay2
                }
                PhIcon {
                  visible: fingerRow.has
                  anchors { right: parent.right; rightMargin: 6; verticalCenter: parent.verticalCenter }
                  name: "fingerprint"
                  font.pixelSize: 14
                  color: Pal.green
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (root.sel !== fingerRow.at) { root.sel = fingerRow.at; root.armed = ""; root.note = ""; }
                  }
                  onDoubleClicked: if (root.mode === "enroll") root.activate()
                }
              }
            }
          }
        }
      }

      Mono {
        visible: root.phase === "pick"
        Layout.fillWidth: true
        Layout.topMargin: 8
        wrapMode: Text.Wrap
        text: !root.listed ? "reading enrolled fingers…"
          : root.listError !== "" ? root.listError
          : root.note !== "" ? root.note
          : root.enrolled.length + " enrolled"
        color: root.listError !== "" || root.note !== "" && root.noteIsError ? Pal.red : Pal.overlay2
      }

      // sensor
      Box {
        visible: root.phase !== "pick"
        Layout.fillWidth: true
        Layout.topMargin: 16
        padTop: 20; padSide: 10; padBottom: 16
        legend: Fp.nameOf(root.finger); legendColor: root.ringColor
        rightLegend: root.phase === "enroll" && root.stages > 0 ? root.passed + " / " + root.stages : ""
        borderColor: root.ringColor

        FingerprintRing {
          Layout.alignment: Qt.AlignHCenter
          diameter: 84; glyphSize: 40
          progress: root.progress
          arcColor: root.ringColor
          glyphColor: root.phase === "enroll" && root.tone === "listening" ? Pal.overlay2 : root.ringColor
          halo: root.phase === "enroll" && root.tone === "listening"
        }
        Mono {
          Layout.fillWidth: true
          Layout.topMargin: 10
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.Wrap
          text: root.status
          color: root.phase === "enroll" && root.tone === "listening" ? Pal.subtext1 : root.ringColor
        }
        Mono {
          Layout.alignment: Qt.AlignHCenter
          text: root.user
          color: Pal.overlay1
        }
      }

      Hints {
        Layout.fillWidth: true
        Layout.topMargin: 14
        items: root.phase === "enroll" ? [["touch", "sensor, repeatedly"], ["esc", "cancel"]]
          : root.phase !== "pick" ? [["⏎", "back"], ["esc", "back"]]
          : (root.mode === "enroll" ? [["⏎", "enroll"], ["x", "remove"]] : [["⏎", "remove"]])
              .concat([["a", "remove all"], ["h/j/k/l", "select"], ["esc", "close"]])
      }

      RowLayout {
        Layout.fillWidth: true
        Layout.topMargin: 8
        spacing: 6
        Item { Layout.fillWidth: true }
        TextButton {
          hPad: 10
          onClicked: {
            if (root.phase === "enroll") root.cancelEnroll();
            else if (root.phase === "pick") root.close();
            else root.phase = "pick";
          }
          Mono { text: root.phase === "enroll" ? "< cancel >" : root.phase === "pick" ? "< close >" : "< back >"; color: parent.parent.hovered ? Pal.subtext1 : Pal.overlay2 }
        }
        Rectangle {
          id: primary
          visible: root.phase === "pick"
          readonly property bool usable: root.listed && root.listError === "" && !root.deleting
            && (root.mode === "remove" ? root.selEnrolled : !root.selEnrolled)
          Layout.preferredWidth: primaryText.implicitWidth + 20
          Layout.preferredHeight: primaryText.implicitHeight
          radius: Globals.eyeCandyOff ? 0 : 2
          color: !usable ? Pal.overlay1 : root.mode === "remove" ? Pal.red : Pal.blue
          opacity: usable ? 1 : 0.5
          Mono {
            id: primaryText
            anchors.centerIn: parent
            text: root.mode === "remove" ? (root.armed === root.selected.id ? "< confirm remove >" : "< remove >") : "< enroll >"
            font.weight: Font.Medium
            color: Pal.base
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: { if (primary.usable) root.activate(); keys.forceActiveFocus(); }
          }
        }
      }
    }
  }
}
