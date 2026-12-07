import QtQuick
import Quickshell
import Quickshell.Io
import "../../services"
import "../Parts.js" as P
import "../../du/Du.js" as D

// Disk usage on the pill (Disk Usage board, "in the pill"):
//   scanning, modal closed   ambient: ring + percent; the card has cancel
//   finished while closed    glance with open
//   a filesystem under 10 %  interrupt, once (coel-du alert, every 10 minutes)
Scope {
  id: src
  property var engine

  readonly property var p: DiskUsage.progress
  readonly property bool showing: DiskUsage.scanning && !DiskUsage.open
  readonly property int pct: p && p.total > 0 ? Math.min(99, Math.round(100 * p.size / p.total)) : -1

  readonly property var chips: {
    if (!showing) return [];
    const where = D.tilde(DiskUsage.scanPath, DiskUsage.home);
    const name = where === "~" || where === "/" ? where : D.baseName(where);
    const value = pct >= 0 ? pct + "%" : p ? D.fmt(p.size) : "";
    return [{ id: "disk", source: src, prio: 85, card: cardComp,
              parts: [[pct >= 0 ? P.ring(pct, P.C.bl) : P.spin(P.C.bl, 12), P.text("scan " + name, P.C.fg, 12, 120), P.muted(value, 12)]],
              label: "Disk scan", value: value, valueColor: P.C.bl, activate: () => DiskUsage.openModal() }];
  }

  Component {
    id: cardComp
    DiskCard {}
  }

  Connections {
    target: DiskUsage
    function onFinished(s) {
      src.engine.glance({ id: "disk-done", source: src, accent: P.C.gr, ms: 5000,
        parts: [P.icon("chart-pie-slice", P.C.bl, 14), P.text("Scan finished"),
                P.muted("· " + D.tilde(s.root, DiskUsage.home) + " · " + D.fmt(s.size) + " in " + D.count(s.items) + " files", 13, 420)],
        activate: () => { src.engine.dismissGlance(); DiskUsage.openModal(); } });
    }
    function onOpenChanged() { if (DiskUsage.open) src.engine.withdraw("disk-done"); }
  }

  // ---- disk almost full ----
  Timer { interval: 600000; repeat: true; running: true; triggeredOnStart: true; onTriggered: check.running = true }
  Process {
    id: check
    command: ["sh", "-c", "command -v coel-du >/dev/null && exec coel-du alert"]
    stdout: StdioCollector {
      onStreamFinished: {
        let alerts = [];
        try { alerts = JSON.parse(text).alerts; } catch (e) { return; }
        for (const a of alerts) src.warn(a);
      }
    }
  }
  function warn(a) {
    const id = "disk-full:" + a.path;
    const parts = [P.icon("warning", P.C.or, 14, true), P.text(a.path + " is " + a.percent + "% full"),
                   P.muted("· " + D.fmt(a.free) + " left" + (a.down > 0 ? ", down " + D.fmt(a.down) + " this week" : ""))];
    engine.interrupt({ id: id, source: src, accent: P.C.err, drop: fullDrop, parts: parts, alert: a });
  }
  Component {
    id: fullDrop
    DiskFullDrop {}
  }
}
