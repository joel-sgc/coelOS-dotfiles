import QtQuick
import Quickshell
import "../../services"
import "../../widgets"
import "../.."
import QtQuick.Layouts
import ".."
import "../Parts.js" as P
import "../Job.js" as Job

// The system card: header with two tabs, then the job (live phases, what
// changed, or the error), its log, a generation diff, or the purge preview.
// 1 / 2 switch tabs while the card is pinned.
Column {
  id: card
  property var source
  property var engine
  property var screen

  readonly property var s: SystemJob.state
  readonly property string tab: SystemJob.tab
  // From `s` itself: another binding on SystemJob.state may update first.
  readonly property bool running: !!s && s.status === "running"
  readonly property bool purging: running && s.kind === "purge"
  readonly property var r: (s && s.status === "done" && s.result) || null
  readonly property var e: (s && s.status === "failed" && s.error) || null
  readonly property bool isBuild: !!s && s.kind !== "purge"
  property real now: Date.now() / 1000

  width: tab === "log" ? 720 : 460
  spacing: 12
  focus: true
  Component.onCompleted: forceActiveFocus()
  Keys.onPressed: (event) => {
    if (event.key === Qt.Key_1) SystemJob.tab = "job";
    else if (event.key === Qt.Key_2) SystemJob.tab = "purge";
    else return;
    event.accepted = true;
  }

  Timer { interval: 1000; repeat: true; running: card.running; triggeredOnStart: true; onTriggered: card.now = Date.now() / 1000 }

  Item {
    width: parent.width
    height: 22
    CardHead {
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width - tabs.width - 12
      icon: "gear-six"
      tint: card.e ? P.C.err : card.purging ? P.C.or : P.C.bl
      title: "System"
      sub: card.tab === "purge" ? (card.purging ? "· purging" : "· purge")
        : card.tab === "diff" ? "· diff" : !card.s ? ""
        : "· " + card.s.kind + (card.tab === "log" ? " · log" : card.s.status === "running" ? "" : " · " + card.s.status)
    }
    Row {
      id: tabs
      anchors.right: parent.right
      spacing: 4
      Repeater {
        model: [{ id: "job", key: "1" }, { id: "purge", key: "2" }]
        Rectangle {
          id: tabChip
          required property var modelData
          readonly property bool on: card.tab === modelData.id || (modelData.id === "job" && card.tab !== "purge")
          width: tabRow.implicitWidth + 16
          height: 22
          radius: 5
          color: on ? P.C.sf : "transparent"
          Row {
            id: tabRow
            anchors.centerIn: parent
            spacing: 6
            Rectangle {
              visible: tabChip.modelData.id === "job" && !!card.s
              anchors.verticalCenter: parent.verticalCenter
              width: 5; height: 5; radius: 3
              color: card.e ? P.C.err : card.running ? (card.purging ? P.C.or : P.C.bl) : P.C.gr
            }
            JobText { text: tabChip.modelData.id; color: tabChip.on ? P.C.fg : P.C.mu }
            JobText { text: tabChip.modelData.key; color: P.C.mu; font.pixelSize: 10; anchors.verticalCenter: parent.verticalCenter }
          }
          MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: SystemJob.tab = tabChip.modelData.id }
        }
      }
    }
  }

  Loader {
    width: parent.width
    sourceComponent: card.tab === "purge" ? (card.purging ? jobView : purgeView)
      : card.tab === "log" ? logView : card.tab === "diff" ? diffView : jobView
  }

  Component { id: purgeView; JobPurge { engine: card.engine } }
  Component { id: logView; JobLog {} }

  // ---- a generation against the running one (launcher, ctrl+enter) ----
  Component {
    id: diffView
    Column {
      spacing: 10
      readonly property var d: SystemJob.diffs[SystemJob.wantDiff] || null
      JobText {
        text: "current → generation " + SystemJob.wantDiff
        color: P.C.pu
        font.pixelSize: 14
      }
      JobText { text: !parent.d ? "comparing…" : parent.d.error || Job.counts(parent.d); color: P.C.mu }
      JobDiff { width: parent.width; visible: !!parent.d && !parent.d.error; diff: parent.d && !parent.d.error ? parent.d : null; limit: 14 }
    }
  }

  Component {
    id: jobView
    Column {
      spacing: 12

      JobText { visible: !card.s; text: "no job has run yet"; color: P.C.mu }

      // ---- result headline ----
      Column {
        visible: !!card.r || !!card.e || (!!card.s && card.s.status === "cancelled")
        width: parent.width
        spacing: 2
        JobText {
          font.pixelSize: 16
          font.weight: Font.Medium
          color: card.e ? P.C.err : card.r ? P.C.gr : P.C.mu
          text: card.e ? card.e.title : !card.r ? "Cancelled"
            : card.s.kind === "purge" ? "Freed " + card.r.freedText
            : card.s.kind === "boot" ? "Generation " + card.r.generation + " boots next" : "Generation " + card.r.generation
        }
        JobText {
          color: P.C.mu
          width: parent.width
          text: {
            if (card.e) return card.e.built ? card.e.built + " · still on generation " + card.e.generation
              : card.e.unchanged ? "nothing was changed" : "generation " + card.e.generation + " is current";
            if (!card.r) return "";
            const at = card.s.ended ? Qt.formatTime(new Date(card.s.ended * 1000), "HH:mm") : "";
            const what = card.s.kind === "purge" ? card.r.deleted + " generations deleted · kept " + card.r.kept
              : card.s.kind === "update" ? "updated + switched" : card.s.kind === "boot" ? "set as boot default" : "switched";
            return what + " · " + card.r.duration + (at ? " · " + at : "");
          }
        }
      }

      JobPhases { visible: card.running; width: parent.width; phases: card.running ? card.s.phases : [] }

      // ---- progress ----
      Column {
        visible: card.running && card.s.pct !== null
        width: parent.width
        spacing: 4
        Rectangle {
          width: parent.width
          height: 5
          radius: 2
          color: P.C.sf
          Rectangle {
            width: parent.width * (card.running ? card.s.pct || 0 : 0) / 100
            height: parent.height
            radius: 2
            color: card.purging ? P.C.or : P.C.bl
            Behavior on width {
              enabled: !Globals.eyeCandyOff
              NumberAnimation { duration: 300; easing.type: Easing.BezierSpline; easing.bezierCurve: P.enter }
            }
          }
        }
        JobText {
          color: P.C.mu
          text: card.running ? (card.s.pct || 0) + "% · " + Job.seconds(card.now - card.s.started) + " in" : ""
        }
      }

      Box {
        visible: card.running && card.s.building.length > 0
        width: parent.width
        legend: "building now"
        Repeater {
          model: card.running ? card.s.building : []
          Item {
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: 18
            JobText { width: parent.width - 70; text: modelData.name + "  " + modelData.version }
            JobText { anchors.right: parent.right; text: Job.seconds(modelData.seconds); color: P.C.mu }
          }
        }
      }

      JobText {
        visible: card.running && card.s.phase === "switch"
        width: parent.width
        wrapMode: Text.Wrap
        color: P.C.mu
        text: "The bar may blink while services restart. The job runs in its own unit, so this card comes straight back."
      }

      Box {
        visible: card.running && card.s.queue.length > 0
        width: parent.width
        legend: "up next"
        rightLegend: "one job at a time"
        Repeater {
          model: card.running ? card.s.queue : []
          JobText { required property string modelData; text: modelData }
        }
        IslandButton { text: "drop"; tint: P.C.mu; onClicked: SystemJob.drop() }
      }

      // ---- what changed ----
      Box {
        visible: !!card.r && !!card.r.inputs
        width: parent.width
        legend: "inputs"
        rightLegend: card.r && card.r.inputs ? card.r.inputs.filter(i => i.moved).length + " of " + card.r.inputs.length + " moved" : ""
        Repeater {
          model: card.r && card.r.inputs ? card.r.inputs : []
          Item {
            required property var modelData
            Layout.fillWidth: true
            implicitHeight: 17
            JobText { text: (modelData.moved ? "↑  " : "·  ") + modelData.name; color: modelData.moved ? P.C.fg : P.C.mu }
            JobText {
              anchors.right: parent.right
              color: modelData.moved ? P.C.bl : P.C.mu
              text: modelData.moved ? modelData.old + " old → " + modelData.new : modelData.pinned ? "frozen by hand" : "unchanged"
            }
          }
        }
      }
      Box {
        visible: !!card.r && !!card.r.diff
        width: parent.width
        legend: "what changed"
        rightLegend: card.r && card.r.diff ? Job.counts(card.r.diff) : ""
        JobDiff { Layout.fillWidth: true; diff: card.r ? card.r.diff || null : null }
      }
      JobText {
        visible: !!card.r && !!card.r.diff
        width: parent.width
        wrapMode: Text.Wrap
        color: P.C.mu
        text: !card.r || !card.r.diff ? "" : [card.r.diff.disk ? "closure " + card.r.diff.disk : "",
          card.r.units.length ? "restarted " + card.r.units.join(", ") : ""].filter(x => x).join(" · ")
        maximumLineCount: 3
      }
      Row {
        visible: !!card.r && !!card.r.reboot
        spacing: 8
        JobText {
          anchors.verticalCenter: parent.verticalCenter
          color: P.C.ye
          text: !card.r || !card.r.reboot ? "" : card.r.reboot === "systemd" ? "systemd changed: reboot to use it"
            : "kernel changed: reboot to use " + card.r.reboot
        }
        IslandButton {
          property bool armed: false
          text: armed ? "really reboot?" : "reboot"
          tint: P.C.ye
          primary: armed
          onClicked: {
            if (armed) Quickshell.execDetached(["systemctl", "reboot"]);
            else { armed = true; disarm.restart(); }
          }
          Timer { id: disarm; interval: 3000; onTriggered: parent.armed = false }
        }
      }

      // ---- the error ----
      Box {
        visible: !!card.e
        width: parent.width
        legend: "error"
        legendColor: P.C.err
        borderColor: P.C.err
        spacing: 4
        JobText {
          Layout.fillWidth: true
          wrapMode: Text.Wrap
          maximumLineCount: 6
          text: !card.e ? "" : card.e.type === "build" ? card.e.drv + " · " + card.e.message : card.e.message
        }
        JobText {
          visible: !!card.e && card.e.type === "eval"
          color: P.C.bl
          text: card.e && card.e.type === "eval" ? card.e.file + ":" + card.e.line + ":" + card.e.col : ""
        }
        Repeater {
          model: card.e && card.e.excerpt ? card.e.excerpt : []
          JobText {
            required property var modelData
            Layout.fillWidth: true
            text: modelData.n + "  " + modelData.text
            color: modelData.hit ? P.C.err : P.C.mu
          }
        }
        Repeater {
          model: card.e && card.e.logTail ? card.e.logTail.slice(-8) : []
          JobText {
            required property string modelData
            Layout.fillWidth: true
            font.pixelSize: 11
            text: modelData
            color: /error:|Error|FAILED/.test(modelData) ? P.C.err : P.C.mu
          }
        }
      }

      // ---- actions ----
      Flow {
        width: parent.width
        spacing: 6
        IslandButton { visible: !!card.s; icon: "terminal-window"; text: "log"; onClicked: SystemJob.tab = "log" }
        IslandButton {
          visible: card.running
          enabled: card.running && card.s.cancellable
          text: "cancel"
          tint: P.C.red
          onClicked: SystemJob.cancel()
        }
        IslandButton {
          visible: !!card.e && card.e.type === "eval"
          icon: "code"
          text: card.e && card.e.type === "eval" ? "open at " + card.e.line + ":" + card.e.col : ""
          onClicked: { card.engine.closeCard(); SystemJob.openError(); }
        }
        IslandButton { visible: !!card.e; icon: "arrow-clockwise"; text: "retry"; onClicked: SystemJob.retry() }
        IslandButton { visible: !!card.e; icon: "sparkle"; iconFill: true; tint: P.C.pu; text: "explain"; onClicked: SystemJob.explain() }
        IslandButton {
          visible: !!card.e
          icon: "copy"
          text: "copy error"
          onClicked: Quickshell.execDetached(["wl-copy", Job.errorText(card.e)])
        }
        IslandButton {
          visible: !!card.r && card.s.kind !== "purge"
          icon: "clock-counter-clockwise"
          text: "generations"
          onClicked: { card.engine.closeCard(); SystemJob.generationsRequested(); }
        }
      }
      JobText {
        visible: !!card.s && card.s.kind === "update" && !!card.r && !!card.r.inputs && card.r.inputs.some(i => i.moved)
        text: "flake.lock changed · not committed"
        color: P.C.mu
      }
      JobText {
        visible: card.running
        color: P.C.mu
        text: !card.running ? "" : card.s.cancellable ? "closing this card doesn’t stop it"
          : card.purging ? "can’t cancel once deleting" : "can’t cancel while switching"
      }
    }
  }
}
