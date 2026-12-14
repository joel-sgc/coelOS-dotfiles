import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

// At the top of the folder that holds a flake (~/.nixos): which system this is and
// the two things you do with it, rebuild and update. They go through coel-job, the same
// as the panel's, so Polkit asks and the island shows the progress; this strip only
// shows the state of a running job, and stays out of the way otherwise.
Rectangle {
  id: bar
  required property var browser
  property bool compact: false
  readonly property var repo: browser.repo
  readonly property bool shown: !!repo && repo.atRoot === true && repo.flake === true && !browser.inTrash

  visible: shown
  height: shown ? 38 : 0
  color: Qt.alpha(Pal.teal, 0.05)
  clip: true
  Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Pal.surface1 }

  // ---- what this system is ----
  property string host: ""
  property var generation: null
  FileView {
    path: "/proc/sys/kernel/hostname"
    onLoaded: bar.host = text().trim()
    printErrors: false
  }
  Process {
    id: generations
    command: ["coel-job", "generations"]
    stdout: StdioCollector {
      onStreamFinished: { try { bar.generation = JSON.parse(text).find(g => g.current) || null; } catch (e) {} }
    }
  }
  onShownChanged: if (shown) generations.running = true

  // ---- a job in progress (the root job writes this file; anyone can read it) ----
  property var job: null
  FileView {
    id: stateFile
    path: (Quickshell.env("COEL_JOB_DIR") || "/var/lib/coel-job") + "/state.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { try { bar.job = JSON.parse(text()); } catch (e) {} }
  }
  Timer { interval: 3000; repeat: true; running: bar.shown; onTriggered: stateFile.reload() }
  readonly property bool busy: !!job && job.status === "running"
  property bool wasBusy: false
  onBusyChanged: {
    if (wasBusy && !busy) generations.running = true;   // the new generation
    wasBusy = busy;
  }
  readonly property string jobText: !job ? "" : job.status === "running"
    ? job.kind + " · " + (job.phase || "") + (job.pct !== null && job.pct !== undefined ? " " + Math.round(job.pct) + "%" : "")
    : ""

  // ---- asking for one ----
  Process {
    id: client
    stderr: SplitParser { onRead: data => console.log("coel-job: " + data) }
    onExited: (code) => {
      if (code === 127) bar.browser.say("warning", "not allowed: the password prompt was refused", 3500);
      stateFile.reload();
    }
  }
  function start(kind) {
    if (client.running || busy) return;
    client.command = ["coel-job", kind];
    client.running = true;
  }

  function showDiff() {
    const dir = browser.localPath(browser.uri);
    if (dir) Quickshell.execDetached(["ghostty", "--working-directory=" + dir, "-e", "sh", "-c", "git --no-optional-locks diff --color=always | less -R"]);
  }

  component Button: Rectangle {
    id: button
    property string icon
    property string label
    property color tint: Pal.subtext1
    property bool on: true
    signal clicked()
    implicitWidth: bar.compact ? 28 : row.implicitWidth + 20
    implicitHeight: 24
    radius: 5
    color: on && area.containsMouse ? Pal.surface2 : "transparent"
    border { width: 1; color: Pal.surface2 }
    opacity: on ? 1 : 0.4
    Row {
      id: row
      anchors.centerIn: parent
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: button.icon; color: button.tint; font.pixelSize: 12 }
      Mono { visible: !bar.compact; anchors.verticalCenter: parent.verticalCenter; text: button.label; color: button.on ? button.tint : Pal.overlay1 }
    }
    MouseArea {
      id: area
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: button.on ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: if (button.on) button.clicked()
    }
  }

  RowLayout {
    anchors { fill: parent; leftMargin: bar.compact ? 10 : 16; rightMargin: bar.compact ? 10 : 16 }
    spacing: bar.compact ? 8 : 12
    PhIcon { name: "snowflake"; color: Pal.teal; font.pixelSize: 15 }
    Mono { text: "flake"; font.weight: Font.Medium }
    Mono { visible: bar.host !== ""; text: bar.host; color: Pal.teal; textFormat: Text.PlainText }
    Mono {
      visible: !bar.compact && bar.generation !== null
      color: Pal.overlay1
      textFormat: Text.PlainText
      text: bar.generation ? "· nixos " + String(bar.generation.nixos).split(".").slice(0, 2).join(".") + " · gen " + bar.generation.generation : ""
    }
    Item { Layout.fillWidth: true }
    Mono { visible: bar.busy; color: Pal.yellow; textFormat: Text.PlainText; text: bar.jobText }
    Row {
      visible: !bar.compact && !!bar.repo && !bar.busy
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "git-branch"; font.pixelSize: 12; color: Pal.peach }
      Mono {
        anchors.verticalCenter: parent.verticalCenter
        color: Pal.peach
        textFormat: Text.PlainText
        text: !bar.repo ? "" : bar.repo.branch + (bar.repo.ahead ? " ↑" + bar.repo.ahead : "") + (bar.repo.behind ? " ↓" + bar.repo.behind : "")
          + " · " + bar.repo.changed + " changed"
      }
    }
    Button { icon: "arrow-counter-clockwise"; label: "rebuild"; on: !bar.busy; onClicked: bar.start("rebuild") }
    Button { icon: "arrows-clockwise"; label: "update"; on: !bar.busy; onClicked: bar.start("update") }
    Button { icon: "arrows-left-right"; label: "diff"; tint: Pal.peach; on: !!bar.repo && bar.repo.changed > 0; onClicked: bar.showDiff() }
  }
}
