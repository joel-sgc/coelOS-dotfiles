import QtQuick
import Quickshell
import "../../services"
import ".."
import "../Parts.js" as P
import "../Job.js" as Job

// Detail under the "… failed" interrupt: the error in a sentence and what to do.
Column {
  id: drop
  property var source
  property var engine
  property var screen
  property var entry

  readonly property var s: SystemJob.state
  readonly property var e: (s && s.error) || ({})
  width: 480
  spacing: 8

  JobText {
    width: parent.width
    wrapMode: Text.Wrap
    maximumLineCount: 4
    lineHeight: 1.3
    text: {
      const e = drop.e;
      let line = e.type === "eval" ? e.message + " at " + e.file + ":" + e.line + ":" + e.col
        : e.type === "build" ? e.drv + ": " + e.message : (e.message || "");
      if (e.unchanged) line += ". Nothing was changed; you’re still on generation " + e.generation + ".";
      return line;
    }
  }
  Flow {
    width: parent.width
    spacing: 6
    IslandButton {
      visible: drop.e.type === "eval"
      icon: "code"
      text: "open"
      onClicked: SystemJob.openError()
    }
    IslandButton {
      icon: "arrow-clockwise"
      text: "retry"
      onClicked: { drop.engine.dismissInterrupt("system-failed"); SystemJob.retry(); }
    }
    IslandButton {
      icon: "sparkle"
      iconFill: true
      tint: P.C.pu
      text: "explain"
      // The assistant reads the screen, so show it the full error first.
      onClicked: { SystemJob.showCard("job"); SystemJob.explain(); }
    }
    IslandButton { icon: "terminal-window"; text: "log"; onClicked: SystemJob.showCard("log") }
    IslandButton { text: "dismiss"; tint: P.C.mu; onClicked: drop.engine.dismissInterrupt("system-failed") }
  }
}
