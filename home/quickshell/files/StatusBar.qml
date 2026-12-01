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
  color: "#252930"
  Rectangle { anchors { left: parent.left; right: parent.right; top: parent.top } height: 1; color: Pal.edge }

  RowLayout {
    anchors { fill: parent; leftMargin: 14; rightMargin: 14 }
    spacing: bar.compact ? 12 : 18
    Mono {
      color: Pal.muted
      text: bar.browser.loading ? "reading…"
        : bar.browser.shown.length + (bar.browser.shown.length === 1 ? " item" : " items") + (bar.browser.hidden || bar.compact ? "" : " · hidden off")
    }
    Row {
      visible: bar.browser.repo !== null && !!bar.browser.repo
      spacing: 6
      PhIcon { anchors.verticalCenter: parent.verticalCenter; name: "git-branch"; font.pixelSize: 12; color: Pal.orange }
      Mono {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        color: Pal.orange
        text: !bar.browser.repo ? "" : bar.browser.repo.branch + (bar.browser.repo.ahead ? " ↑" + bar.browser.repo.ahead : "")
          + (bar.browser.repo.behind ? " ↓" + bar.browser.repo.behind : "")
          + (bar.browser.repo.changed && !bar.compact ? " · " + bar.browser.repo.changed + " changed" : "")
      }
    }
    Mono { visible: bar.going; color: Pal.yellow; text: "g ─ h home · d Downloads · n .nixos · p Pictures · D Documents" }
    Item { Layout.fillWidth: true }
    Mono { visible: !bar.compact && bar.browser.free !== null; color: Pal.muted; text: bar.browser.free === null ? "" : F.size(bar.browser.free) + " free" }
    Hints { items: bar.compact ? [["?", "keys"]] : [["/", "filter"], ["?", "keys"]]; Layout.preferredWidth: bar.compact ? 60 : 140 }
  }
}
