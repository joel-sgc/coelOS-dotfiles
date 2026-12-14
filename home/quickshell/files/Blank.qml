import QtQuick
import "../widgets"
import "Files.js" as F

// Why there is nothing to see: loading shows nothing; an empty, filtered-out or
// unreadable folder says so.
Column {
  id: blank
  required property var browser
  readonly property var failure: browser.failure

  visible: !browser.loading && browser.shown.length === 0
  spacing: 12

  PhIcon {
    anchors.horizontalCenter: parent.horizontalCenter
    name: !blank.failure ? (blank.browser.filter ? "funnel" : "folder-open") : blank.failure.code === "denied" ? "lock-simple" : "warning"
    font.pixelSize: 40
    color: blank.failure ? Pal.peach : Pal.overlay0
  }
  Mono {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    font.pixelSize: 15
    text: !blank.failure && blank.browser.connecting ? "connecting to " + blank.browser.connecting.label + "…" : !blank.failure ? (blank.browser.filter ? "nothing matches “" + blank.browser.filter + "”" : blank.browser.chooser && blank.browser.entries.length ? "nothing to choose here" : "empty folder")
      : blank.failure.code === "denied" ? F.pretty(blank.browser.uri, blank.browser.home) + " can’t be read"
      : blank.failure.code === "not-found" ? F.pretty(blank.browser.uri, blank.browser.home) + " isn’t there"
      : blank.failure.code === "not-mounted" ? "not connected"
      : "can’t open this folder"
  }
  Mono {
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    color: Pal.overlay1
    text: blank.failure ? blank.failure.message : blank.browser.filter ? "esc clears the filter" : blank.browser.chooser && blank.browser.entries.length ? "files that don’t fit what is asked for are hidden" : blank.browser.entries.length ? "only hidden files here · . shows them" : ""
  }
}
