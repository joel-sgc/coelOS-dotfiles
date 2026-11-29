import QtQuick
import Quickshell.Io
import "../../services"
import ".."
import "../Parts.js" as P

// The job's log, followed live while the card shows it.
Column {
  id: logView
  property bool errorsOnly: false
  property bool follow: true
  property var lines: []
  property var fresh: []
  spacing: 8

  Process {
    running: !SystemJob.mock
    command: ["tail", "-n", "300", "-F", SystemJob.logPath]
    stdout: SplitParser { onRead: data => { logView.fresh.push(data); batch.start(); } }
  }
  // Nix prints thousands of lines a second at times: redraw in batches.
  Timer {
    id: batch
    interval: 200
    onTriggered: { logView.lines = logView.lines.concat(logView.fresh).slice(-300); logView.fresh = []; }
  }

  Rectangle {
    width: parent.width
    height: 280
    radius: 5
    color: "#21252b"
    ListView {
      id: view
      anchors.fill: parent
      anchors.margins: 8
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      model: logView.errorsOnly ? logView.lines.filter(l => /error|warning|fail/i.test(l)) : logView.lines
      onModelChanged: if (logView.follow) Qt.callLater(view.positionViewAtEnd)
      // Scrolling up to read stops the following.
      onMovementEnded: logView.follow = view.atYEnd
      delegate: JobText {
        required property string modelData
        width: view.width
        font.pixelSize: 11
        text: modelData
        color: /error/i.test(modelData) ? P.C.err : /warning/i.test(modelData) ? P.C.ye
          : /^copying/.test(modelData) ? P.C.cy : /^(building|these|\$)/.test(modelData) ? P.C.fg : P.C.mu
      }
    }
  }
  Row {
    spacing: 6
    IslandButton { icon: "arrow-left"; text: "summary"; onClicked: SystemJob.tab = "job" }
    IslandButton { icon: "funnel"; text: "errors only"; primary: logView.errorsOnly; onClicked: logView.errorsOnly = !logView.errorsOnly }
    IslandButton {
      icon: "arrow-down"; text: "follow"; tint: P.C.bl; primary: logView.follow
      onClicked: { logView.follow = !logView.follow; if (logView.follow) view.positionViewAtEnd(); }
    }
    IslandButton { icon: "app-window"; text: "open in Ghostty"; onClicked: SystemJob.openLog() }
  }
}
