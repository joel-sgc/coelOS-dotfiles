import QtQuick
import Quickshell
import "../../services"
import "../Parts.js" as P
import "../../share/Share.js" as Share

// File sharing on the pill (example/Share.dc.html, "In the pill"), from
// services/ShareHub:
//   sending     ambient: ring in the network's colour; spins while a stranger
//               hasn't answered; one chip for several devices
//   receiving   ambient: "← sender"
//   endings     glance 4 s (sent / declined / failed), received 6 s
//   incoming    interrupt with accept / decline, until answered or withdrawn
//   card        every running transfer, with cancel
Scope {
  id: src
  property var engine

  function colorOf(id) {
    const d = ShareHub.device(id);
    const net = d ? Share.TRANSPORTS[ShareHub.via(d)] : null;
    return net ? net.color : P.C.bl;
  }

  readonly property var chips: {
    const out = [];
    const ids = ShareHub.busyIds;
    if (ids.length) {
      const st = ShareHub.status;
      const pct = Share.percent(st);
      const one = ids.length === 1 ? ids[0] : "";
      const d = one ? ShareHub.device(one) : null;
      const tint = colorOf(ids[0]);
      const name = d ? d.name : ids.length + " devices";
      const waiting = ids.every(id => st[id].st === "waiting" || st[id].st === "queued");
      const meta = waiting ? "waiting" : pct + "%";
      out.push({ id: "share-send", source: src, prio: 15, card: cardComp,
        parts: [[waiting ? P.spin(tint, 12) : P.ring(pct, tint), P.text(name, P.C.fg, 12, 160), P.muted(meta, 12)]],
        label: "Sending to " + name, value: meta, valueColor: tint });
    }
    for (const id in ShareHub.receiving) {
      const r = ShareHub.receiving[id];
      out.push({ id: "share-recv-" + id, source: src, prio: 16, card: cardComp,
        parts: [[r.p < 0 ? P.spin(P.C.bl, 12) : P.ring(r.p, P.C.bl), P.text("← " + r.from, P.C.fg, 12, 180), P.muted(r.what, 12)]],
        label: "Receiving from " + r.from, value: r.p < 0 ? r.what : r.p + "%", valueColor: P.C.bl });
    }
    return out;
  }

  Component { id: cardComp; ShareCard {} }
  Component { id: incomingDrop; ShareIncomingDrop {} }

  Connections {
    target: ShareHub
    function onEnded(i) {
      const ok = i.st === "done";
      const tint = ok ? P.C.gr : P.C.red;
      const title = ok ? "Sent " + i.what + " to " + i.name
        : i.st === "declined" ? i.name + " declined" : "Couldn’t send to " + i.name;
      const meta = ok ? "· " + [i.size, i.secs ? i.secs + " s" : ""].filter(x => x).join(" · ")
        : "· " + (i.st === "declined" ? i.what : i.why);
      src.engine.glance({ id: "share-end-" + i.id, source: src, accent: tint, ms: 4000,
        parts: [P.icon(ok ? "check-circle" : i.st === "declined" ? "x-circle" : "warning-circle", tint, 14, true),
                P.text(title, P.C.fg, 13, 360), P.muted(meta)],
        activate: () => { src.engine.dismissGlance(); } });
    }
    function onReceived(i) {
      src.engine.glance({ id: "share-got-" + i.id, source: src, accent: P.C.gr, ms: 6000,
        parts: [P.icon(i.link ? "link-simple" : "download-simple", P.C.gr, 14),
                P.text(i.what + " from " + i.from, P.C.fg, 13, 360),
                P.muted(i.link ? "· copied to the clipboard" : "· " + i.folder + (i.path ? " · click to open" : ""))],
        activate: () => {
          if (i.path) Quickshell.execDetached(["xdg-open", i.path]);
          src.engine.dismissGlance();
        } });
    }
    function onReceiveFailed(i) {
      src.engine.glance({ id: "share-got-" + i.id, source: src, accent: P.C.red, ms: 4000,
        parts: [P.icon("warning-circle", P.C.red, 14, true), P.text("Couldn’t receive from " + i.from, P.C.fg, 13, 320),
                P.muted("· " + i.why, 13, 240)],
        activate: () => { src.engine.dismissGlance(); } });
    }
    function onAsked(r) {
      const net = Share.TRANSPORTS[r.via];
      const link = !r.items.length;
      const what = link ? "a link" : Share.what({ kind: "files", items: r.items });
      const size = link ? "" : Share.size(r.bytes || Share.total({ items: r.items }));
      src.engine.interrupt({ id: "share-in-" + r.id, requestId: r.id, source: src, accent: P.C.err, drop: incomingDrop,
        parts: [P.icon("share-fat", net.color, 14, true), P.text(r.from, P.C.fg, 13, 220),
                P.muted("wants to send " + what + (size ? " · " + size : ""))] });
    }
    function onWithdrawn(id) { src.engine.withdraw("share-in-" + id); }
  }
}
