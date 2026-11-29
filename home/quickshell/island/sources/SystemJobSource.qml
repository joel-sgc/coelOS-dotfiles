import QtQuick
import Quickshell
import "../../services"
import "../Parts.js" as P
import "../Job.js" as Job

// System jobs on the pill (System Jobs board), from services/SystemJob:
//   authorizing   ambient: lock, "authorize" (while the Polkit dialog is up)
//   running       ambient: spinner / ring / bolt + what it is doing, "+n" queued
//   done          glance 4 s (8 s when a reboot is recommended); purple for rollbacks
//   failed        interrupt (open / retry / explain / dismiss)
//   card          tabs job · purge; also on its own from the launcher
Scope {
  id: src
  property var engine

  property bool opening: false    // asked to show the card, not up yet
  property bool holding: false    // the card is up: keep its chip while it is
  property bool refused: false

  readonly property var s: SystemJob.state
  readonly property bool busy: SystemJob.running || SystemJob.authorizing

  readonly property var chips: {
    if (!busy && !refused && !opening && !holding) return [];
    let parts, label = "System", value = "", tint = P.C.bl;
    if (s && s.status === "running") {
      const c = Job.chip(s);
      tint = P.C[c.tint];
      const glyph = c.glyph === "ring" ? P.ring(c.pct, tint)
        : c.glyph === "bolt" ? P.icon("lightning", tint, 13, true) : P.spin(tint, 12);
      parts = [glyph, P.text(c.label, s.kind === "switch" || s.kind === "boot" ? tint : P.C.fg, 12)];
      if (c.meta) parts.push(P.muted(c.meta, 12));
      label = Job.verb(s.kind);
      value = c.meta || c.label;
    } else if (SystemJob.authorizing) {
      tint = P.C.ye;
      parts = [P.icon("lock-key", tint, 13, true), P.text("authorize", tint, 12)];
      value = "authorize";
    } else if (refused) {
      tint = P.C.err;
      parts = [P.icon("lock-key", tint, 13, true), P.text("not authorized", tint, 12)];
      value = "not authorized";
    } else {
      const done = s && s.status === "done", failed = s && s.status === "failed";
      tint = done ? P.C.gr : failed ? P.C.err : P.C.bl;
      const word = done ? ({ rebuild: "rebuilt", update: "updated", purge: "purged" }[s.kind] || "switched")
        : failed ? "failed" : "system";
      parts = [P.icon(done ? "check-circle" : failed ? "warning-octagon" : "gear-six", tint, 13, done || failed),
               P.text(word, failed ? tint : P.C.fg, 12)];
      value = word;
    }
    return [{ id: "system", source: SystemJob, prio: 35, card: cardComp, parts: [parts],
              label: label, value: value, valueColor: tint }];
  }

  Component { id: cardComp; SystemJobCard {} }
  Component { id: failDrop; SystemJobFailDrop {} }

  function showsSystem() {
    const id = engine.cardId;
    return id === "system" || (id === "auto" && engine.chips.length === 1 && engine.chips[0].id === "system");
  }
  Connections {
    target: src.engine
    function onCardIdChanged() { src.holding = src.showsSystem(); }
  }

  // A moment's delay: opening straight from the launcher, its focus grab is
  // still closing and would take the card with it.
  Timer {
    id: openDelay
    interval: 150
    onTriggered: {
      src.engine.openCard("system", true, src.screenFn ? src.screenFn() : null);
      src.opening = false;
    }
  }
  property var screenFn: null   // the focused monitor (Panel.qml)

  Timer { id: refusedTimer; interval: 4000; onTriggered: src.refused = false }

  Connections {
    target: SystemJob
    function onCardRequested() {
      src.engine.dismissInterrupt("system-failed");
      src.opening = true;
      openDelay.restart();
    }
    function onDenied() { src.refused = true; refusedTimer.restart(); }
    function onRunningChanged() { if (SystemJob.running) src.engine.withdraw("system-failed"); }
    function onEnded(st) {
      src.engine.withdraw("system-failed");
      if (st.status === "failed") {
        const parts = [P.icon("warning-octagon", P.C.err, 14, true),
                       P.text(Job.verb(st.kind) + " failed", P.C.err),
                       P.muted("· " + Job.errorWhere(st.error), 13, 420)];
        src.engine.interrupt({ id: "system-failed", source: SystemJob, accent: P.C.err, drop: failDrop, parts: parts });
        return;
      }
      const g = Job.glance(st), tint = P.C[g.tint];
      const parts = [P.icon(g.icon, tint, 14, g.icon === "check-circle"), P.text(g.title)];
      if (g.meta) parts.push(P.muted(g.meta));
      if (g.reboot) parts.push(P.icon("arrow-clockwise", P.C.ye, 13), P.text(g.reboot, P.C.ye));
      src.engine.glance({ id: "system-done", source: SystemJob, accent: tint, ms: g.ms, parts: parts,
                          activate: () => { src.engine.dismissGlance(); SystemJob.showCard("job"); } });
    }
  }
}
