import QtQuick
import QtQuick.Layouts
import "../widgets"
import "Files.js" as F

Rectangle {
  id: bar
  required property var browser
  property bool compact: false
  property bool going: false

  height: 30
  color: Pal.base
  Rectangle { anchors { left: parent.left; right: parent.right; top: parent.top } height: 1; color: Pal.surface1 }

  RowLayout {
    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
    spacing: bar.compact ? 12 : 18
    Mono {
      color: Pal.overlay1
      text: bar.browser.loading ? "reading…"
        : bar.browser.shown.length + (bar.browser.shown.length === 1 ? " item" : " items") + (bar.browser.hidden || bar.compact ? "" : " · hidden off")
    }
    Row {
      visible: bar.browser.repo !== null && !!bar.browser.repo
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "git-branch"; font.pixelSize: 12; color: Pal.peach }
      Mono {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        color: Pal.peach
        text: !bar.browser.repo ? "" : bar.browser.repo.branch + (bar.browser.repo.ahead ? " ↑" + bar.browser.repo.ahead : "")
          + (bar.browser.repo.behind ? " ↓" + bar.browser.repo.behind : "")
          + (bar.browser.repo.changed && !bar.compact ? " · " + bar.browser.repo.changed + " changed" : "")
      }
    }
    Mono { visible: bar.going; color: Pal.yellow; text: "g ─ h home · d Downloads · n .nixos · p Pictures · D Documents" }
    Mono {
      visible: bar.browser.markedCount > 0
      color: Pal.blue
      text: bar.browser.markedCount + " selected" + (bar.compact || bar.browser.targetsSize === 0 ? "" : " · " + F.size(bar.browser.targetsSize))
    }
    Row {
      visible: bar.browser.clip !== null && !bar.compact
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: bar.browser.clip && bar.browser.clip.mode === "cut" ? "scissors" : "copy"; font.pixelSize: 12; color: Pal.yellow }
      Mono { anchors.verticalCenter: parent.verticalCenter; color: Pal.overlay1; text: bar.browser.clip ? bar.browser.clip.uris.length + " " + (bar.browser.clip.mode === "cut" ? "cut" : "copied") + " · " : "" }
      Mono { anchors.verticalCenter: parent.verticalCenter; color: Pal.yellow; text: "ctrl V" }
      Mono { anchors.verticalCenter: parent.verticalCenter; color: Pal.overlay1; text: "paste" }
    }
    Row {
      id: jobRow
      visible: bar.browser.active !== null
      spacing: 8
      readonly property var job: bar.browser.active
      readonly property real percent: !job ? 0 : job.total > 0 ? Math.min(100, Math.round(100 * job.done / job.total)) : Math.min(100, Math.round(100 * job.count / Math.max(1, job.of)))
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "arrow-square-out"; font.pixelSize: 13; color: Pal.blue; visible: false }
      Mono { anchors.verticalCenter: parent.verticalCenter; visible: !bar.compact; text: jobRow.job ? jobRow.job.label : ""; textFormat: Text.PlainText }
      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: bar.compact ? 60 : 90; height: 4; radius: 1
        color: Pal.surface1
        Rectangle { width: parent.width * jobRow.percent / 100; height: 4; radius: 1; color: Pal.blue }
      }
      Mono { anchors.verticalCenter: parent.verticalCenter; color: Pal.overlay1; text: jobRow.percent + "%" }
      Mono {
        anchors.verticalCenter: parent.verticalCenter
        text: "[×]"
        color: Pal.overlay1
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: bar.browser.stopJob() }
      }
    }
    Item { Layout.fillWidth: true }
    Mono { visible: !bar.compact && bar.browser.free !== null; color: Pal.overlay1; text: bar.browser.free === null ? "" : F.size(bar.browser.free) + " free" }
    Hints { items: bar.compact ? [["?", "keys"]] : [["/", "filter"], ["?", "keys"]]; Layout.preferredWidth: bar.compact ? 60 : 140 }
  }
}
