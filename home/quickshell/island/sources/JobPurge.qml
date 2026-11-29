import QtQuick
import "../../services"
import ".."
import "../Parts.js" as P
import "../Job.js" as Job

// The purge tab before anything runs: what would go, what it frees, then the button.
Column {
  id: purge
  property var engine
  spacing: 10

  readonly property var est: SystemJob.estimate
  readonly property var preview: Job.previewRows(SystemJob.generations, est ? est.delete : [], 6)
  readonly property bool nothing: !!est && est.delete.length === 0 && est.bytes === 0

  Component.onCompleted: { SystemJob.refreshGenerations(); SystemJob.refreshEstimate(); }
  Component.onDestruction: SystemJob.wantEstimate = false

  Row {
    spacing: 8
    JobText { anchors.verticalCenter: parent.verticalCenter; text: "keep the last" }
    IslandButton { text: "–"; tint: P.C.mu; enabled: SystemJob.keep > 1; onClicked: SystemJob.keep-- }
    JobText { anchors.verticalCenter: parent.verticalCenter; text: SystemJob.keep; color: P.C.or; font.pixelSize: 16; font.weight: Font.Medium }
    IslandButton { text: "+"; tint: P.C.mu; enabled: SystemJob.keep < 99; onClicked: SystemJob.keep++ }
    JobText { anchors.verticalCenter: parent.verticalCenter; text: "generations" }
  }
  JobText { text: "current and booted always stay"; color: P.C.mu }

  Column {
    width: parent.width
    spacing: 3
    Repeater {
      model: purge.preview.rows
      Item {
        id: row
        required property var modelData
        width: parent.width
        height: 16
        readonly property color tint: modelData.gone ? P.C.mu : P.C.fg
        JobText { text: row.modelData.generation; color: row.tint; font.strikeout: row.modelData.gone; font.weight: Font.Medium }
        JobText { x: 42; text: Job.when(row.modelData.date, new Date()); color: P.C.mu; font.strikeout: row.modelData.gone }
        JobText { x: 168; text: row.modelData.kind; color: row.modelData.gone ? P.C.mu : P.C[Job.KIND_TINT[row.modelData.kind] || "mu"] }
        JobText { x: 244; text: row.modelData.kernel; color: P.C.mu; font.strikeout: row.modelData.gone }
        JobText {
          anchors.right: parent.right
          text: row.modelData.current ? "● current" : row.modelData.booted ? "◆ booted" : ""
          color: row.modelData.current ? P.C.gr : P.C.ye
        }
      }
    }
    JobText { visible: purge.preview.more !== ""; text: purge.preview.more; color: P.C.mu }
  }

  Row {
    spacing: 8
    JobText { text: SystemJob.optimise ? "[x]" : "[ ]"; color: SystemJob.optimise ? P.C.gr : P.C.mu }
    JobText { text: "optimise the store" }
    JobText { text: "· dedupe, slow"; color: P.C.mu }
    TapHandler { onTapped: SystemJob.optimise = !SystemJob.optimise }
    HoverHandler { cursorShape: Qt.PointingHandCursor }
  }

  Column {
    width: parent.width
    spacing: 2
    JobText {
      text: !purge.est ? "measuring…" : purge.nothing ? "nothing to free" : "frees about " + purge.est.text
      color: P.C.or
      font.pixelSize: 14
      font.weight: Font.Medium
    }
    JobText {
      visible: !!purge.est && !purge.nothing
      text: purge.est ? purge.est.delete.length + " generations · store " + (purge.est.store / 1e9).toFixed(1)
        + " → ~" + (Math.max(0, purge.est.store - purge.est.bytes) / 1e9).toFixed(1) + " GB" : ""
      color: P.C.mu
    }
  }
  Row {
    spacing: 6
    IslandButton {
      icon: "trash"
      text: SystemJob.running ? "queue purge" : "purge"
      tint: P.C.or
      primary: true
      enabled: !!purge.est && !purge.nothing && !SystemJob.authorizing
      onClicked: {
        const args = ["purge", SystemJob.keep];
        if (SystemJob.optimise) args.push("--optimise");
        if (SystemJob.start(args)) { SystemJob.tab = "job"; purge.engine.closeCard(); }
      }
    }
    IslandButton { text: "cancel"; tint: P.C.mu; onClicked: purge.engine.closeCard() }
  }
}
