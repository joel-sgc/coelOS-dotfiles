import QtQuick
import Quickshell

// Demo share backend: the devices and endings of example/Share.dc.html, on
// timers. Nothing is discovered, sent or received. See ShareHub.qml for the
// message contract; a real backend replaces this file's role.
Scope {
  id: demoBackend
  readonly property bool demo: true
  signal event(var msg)

  // Listed in the fixed order tiles appear in. `after`: ms until it answers.
  property var devices: [
    { id: "iphone", name: "Joel’s iPhone", kind: "phone", own: true, via: ["airdrop", "localsend"], prefer: "airdrop", after: 1400 },
    { id: "pixel", name: "Pixel 9", kind: "android", own: true, via: ["quickshare", "localsend"], prefer: "quickshare", after: 700 },
    { id: "thinkpad", name: "thinkpad", kind: "laptop", own: true, via: ["localsend"], prefer: "", after: 300 },
    { id: "macbook", name: "Maya’s MacBook Air", kind: "laptop", own: false, via: ["airdrop"], prefer: "", after: 3600 },
    { id: "galaxy", name: "Galaxy S24", kind: "android", own: false, via: ["quickshare"], prefer: "", after: 900 },
    { id: "lab", name: "lab-desktop", kind: "desktop", own: false, via: ["localsend"], prefer: "", after: 500 },
    { id: "ipad", name: "Sam’s iPad", kind: "tablet", own: false, via: ["airdrop", "localsend"], prefer: "", after: 2600 },
  ]
  property var visibility: ({ airdrop: "everyone", quickshare: "everyone", localsend: "on" })
  property var off: ({})

  readonly property var files: ({ kind: "files", title: "3 files", items: [
    { name: "IMG_2041.png", size: 4100000 }, { name: "lab-report.pdf", size: 1200000 }, { name: "dots.tar.gz", size: 19300000 }] })
  readonly property var shot: ({ kind: "files", title: "screenshot", items: [{ name: "screenshot-14-02-11.png", size: 2300000 }] })
  readonly property var link: ({ kind: "link", title: "link", text: "https://github.com/joel-sgc/coelos-dotfiles" })
  property var current: null

  property var found: ({})      // id -> answered
  property bool discovering: false
  property var runs: ({})       // send target -> {wait, p, secs}
  property var asks: ({})       // incoming id -> request
  property var pulls: ({})      // incoming id -> {p, req}
  property int serial: 0

  function emit(msg) { event(msg); }
  function announce(d) {
    emit({ ev: "device", id: d.id, name: d.name, kind: d.kind, own: d.own, via: d.via, prefer: d.prefer, here: !!found[d.id] });
  }
  function networks() {
    emit({ ev: "networks", off: off, visibility: visibility,
           fixes: off.airdrop === "wrong channel" ? { airdrop: "switch to channel 149 for AirDrop (reconnects Wi-Fi)" } : ({}) });
  }

  function request(m) {
    switch (m.op) {
    case "hello":
      emit({ ev: "sources", shot: { name: "screenshot-14-02-11.png", size: "2.3 MB", taken: "14:02", res: "2256 × 1504", ago: "2 min ago" },
             clipboard: { kind: "link", text: link.text } });
      networks();
      devices.forEach(announce);
      break;
    case "discover":
      discovering = m.on;
      clock.stop();
      if (m.on) { found = ({}); devices.forEach(announce); clock.elapsed = 0; clock.start(); }
      emit({ ev: "looking", on: m.on });
      break;
    case "payload":
      if (m.from === "add" && current && current.kind === "files") {
        const items = current.items.concat([{ name: "notes-" + current.items.length + ".txt", size: 4000 }]);
        current = { kind: "files", title: items.length + " files", items: items };
      } else current = m.from === "shot" ? shot : m.from === "clipboard" ? link : files;
      emit({ ev: "payload", payload: current });
      break;
    case "send": {
      const next = Object.assign({}, runs);
      for (const id of m.to) {
        const d = devices.find(x => x.id === id);
        next[id] = { wait: d.own ? 0 : 10, p: 0, secs: 0, rate: m.via[id] === "airdrop" ? "1 MB/s" : "18 MB/s" };
        emit(d.own ? { ev: "progress", to: id, p: 0, rate: next[id].rate } : { ev: "waiting", to: id });
      }
      runs = next;
      break;
    }
    case "cancel":
      for (const id in runs) emit({ ev: "cancelled", to: id });
      runs = ({});
      break;
    case "accept": {
      const req = asks[m.id];
      if (!req) break;
      dropAsk(m.id);
      if (m.own) setOwn(req.device, true);
      startPull(req);
      break;
    }
    case "decline": dropAsk(m.id); break;
    case "visibility": {
      const v = Object.assign({}, visibility);
      v[m.net] = m.value;
      visibility = v;
      const o = Object.assign({}, off);
      if (m.value === "off") o[m.net] = "off"; else delete o[m.net];
      off = o;
      if (m.net === "airdrop") { if (m.value === "off") airdropExpiry.stop(); else airdropExpiry.restart(); }
      networks();
      break;
    }
    case "own": setOwn(m.id, true); break;
    case "fix": off = ({}); networks(); break;
    case "unown": setOwn(m.id, false); break;
    }
  }

  function setOwn(id, own) {
    devices = devices.map(d => d.id === id ? Object.assign({}, d, { own: own }) : d);
    const d = devices.find(x => x.id === id);
    if (d) announce(d);
  }

  // "Everyone for 10 minutes", as on an iPhone.
  Timer { id: airdropExpiry; interval: 600000; onTriggered: demoBackend.request({ op: "visibility", net: "airdrop", value: "off" }) }

  Timer {
    id: clock
    property int elapsed: 0
    interval: 100; repeat: true
    onTriggered: {
      elapsed += interval;
      for (const d of demoBackend.devices) {
        if (demoBackend.found[d.id] || elapsed < d.after) continue;
        demoBackend.found = Object.assign({}, demoBackend.found, { [d.id]: true });
        demoBackend.announce(d);
      }
      if (elapsed >= 4000) { stop(); demoBackend.emit({ ev: "looking", on: false }); }
    }
  }

  // Sends: strangers take 2.5 s to answer; galaxy declines, lab drops out.
  Timer {
    interval: 250; repeat: true
    running: Object.keys(demoBackend.runs).length > 0
    onTriggered: {
      const next = Object.assign({}, demoBackend.runs);
      for (const id in next) {
        const r = Object.assign({}, next[id]);
        next[id] = r;
        r.secs += 0.25;
        if (r.wait > 0) {
          if (--r.wait > 0) continue;
          if (id === "galaxy") { demoBackend.emit({ ev: "declined", to: id }); delete next[id]; continue; }
        }
        r.p = Math.min(100, r.p + 4);
        if (id === "lab" && r.p >= 40) { demoBackend.emit({ ev: "failed", to: id, why: "went offline" }); delete next[id]; }
        else if (r.p >= 100) { demoBackend.emit({ ev: "done", to: id, secs: Math.round(r.secs) }); delete next[id]; }
        else demoBackend.emit({ ev: "progress", to: id, p: r.p, rate: r.rate });
      }
      demoBackend.runs = next;
    }
  }

  // ---- incoming (`ipc call share demo incoming|airdrop|own`) ----
  function ask(device, via, pin, names, timeout) {
    const d = devices.find(x => x.id === device);
    const req = { ev: "incoming", id: "rx" + (++serial), device: device, from: d.name, via: via, pin: pin,
                  items: names.map(n => ({ name: n, size: 4100000 })), timeout: timeout };
    // Your own devices skip the prompt, except over AirDrop.
    if (d.own && via !== "airdrop") { startPull(req); return; }
    asks = Object.assign({}, asks, { [req.id]: Object.assign({ left: timeout }, req) });
    emit(req);
  }
  function dropAsk(id) {
    const next = Object.assign({}, asks);
    delete next[id];
    asks = next;
  }
  Timer {
    interval: 1000; repeat: true
    running: Object.keys(demoBackend.asks).length > 0
    onTriggered: {
      for (const id of Object.keys(demoBackend.asks)) {
        const r = demoBackend.asks[id];
        if (--r.left > 0) continue;
        demoBackend.dropAsk(id);
        demoBackend.emit({ ev: "withdrawn", id: id });
      }
    }
  }
  function startPull(req) {
    pulls = Object.assign({}, pulls, { [req.id]: { p: 0, req: req } });
  }
  Timer {
    interval: 250; repeat: true
    running: Object.keys(demoBackend.pulls).length > 0
    onTriggered: {
      const next = Object.assign({}, demoBackend.pulls);
      for (const id in next) {
        const p = next[id].p + 5, req = next[id].req;
        const what = req.items.length + " photo" + (req.items.length === 1 ? "" : "s");
        if (p >= 100) {
          delete next[id];
          demoBackend.emit({ ev: "received", id: id, from: req.from, what: what, folder: "Shared/" + req.device });
        } else {
          next[id] = { p: p, req: req };
          demoBackend.emit({ ev: "receiving", id: id, from: req.from, what: what, via: req.via, p: p });
        }
      }
      demoBackend.pulls = next;
    }
  }

  function trigger(what) {
    if (what === "incoming") ask("galaxy", "quickshare", "4821", ["PXL_20261129_1402.jpg", "PXL_20261129_1403.jpg"], 60);
    else if (what === "airdrop") ask("iphone", "airdrop", "", ["IMG_0412.heic", "IMG_0413.heic"], 60);
    else if (what === "own") ask("pixel", "quickshare", "", ["PXL_20261129_1410.jpg", "PXL_20261129_1411.jpg"], 60);
    else if (what === "no-airdrop") {
      off = off.airdrop ? ({}) : ({ airdrop: "wrong channel" });
      networks();
    }
  }
}
