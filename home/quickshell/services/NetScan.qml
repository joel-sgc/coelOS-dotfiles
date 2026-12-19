pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import ".."
import "../lan/Lan.js" as L

// The network map's state (lan/NetModal.qml) and its side of coel-lan
// (modules/lan): one helper process, JSON lines both ways. The helper keeps the
// scan and the names; this only holds what is on screen.
Singleton {
  id: root

  property bool open: false
  property bool missing: false        // coel-lan isn't installed (needs a rebuild)
  property var net: null              // { state: home | public | offline, name, iface, cidr, gw, known, size, scanned }
  property var hosts: []
  property int scanned: 0             // when the last scan finished (unix seconds)
  property string sel: ""             // mac
  property string filter: ""
  property bool filtering: false
  property bool naming: false
  property string draft: ""
  property bool guardAsk: false
  property string waking: ""          // mac being woken
  property var toast: null            // { icon, color, text }
  property int now: Math.floor(Date.now() / 1000)

  // The sweep: the arm turns once while arp-scan answers; a node appears when
  // it passes. With eye candy off there is no arm, results just appear.
  property bool scanning: false       // arp-scan is running
  property bool sweeping: false       // the arm is out
  property real arm: 360

  readonly property string state: net ? net.state : "offline"
  // A network that isn't yours is scanned once on request and not remembered: the map shows, but only this visit.
  property bool once: false
  readonly property string mode: state === "offline" ? "offline" : state === "home" || once ? "map" : "guard"
  readonly property var current: hosts.find(h => h.mac === sel) || null
  readonly property var shown: L.order(hosts, filter)
  // mac -> angle on the map, for what the arm has passed
  readonly property var angles: {
    const out = {};
    for (const p of L.place(hosts, 0, 0, 1, 2)) out[p.h.mac] = p.a;
    return out;
  }
  readonly property int upCount: hosts.filter(h => h.up).length
  readonly property int newCount: hosts.filter(h => h.new).length

  function say(icon, color, text, ms) {
    toast = { icon: icon, color: color, text: text };
    toastTimer.interval = ms || 2400;
    toastTimer.restart();
  }
  Timer { id: toastTimer; onTriggered: root.toast = null }

  // ---- open / close ----
  function toggle() { if (open) close(); else openModal(); }
  function openModal() {
    open = true;
    filter = "";
    filtering = false;
    naming = false;
    guardAsk = false;
    once = false;
    now = Math.floor(Date.now() / 1000);
    send({ op: "hello" });
  }
  function close() { open = false; naming = false; filtering = false; }

  // ---- the helper ----
  property var queued: []
  property bool up: false
  Process {
    id: helper
    command: ["sh", "-c", "command -v coel-lan >/dev/null || exit 127; exec coel-lan helper"]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: line => {
        let e;
        try { e = JSON.parse(line); } catch (err) { return; }
        root.handle(e);
      }
    }
    stderr: SplitParser { onRead: line => console.log("coel-lan: " + line) }
    onStarted: {
      root.up = true;
      for (const q of root.queued) helper.write(q);
      root.queued = [];
    }
    onExited: (code) => {
      root.up = false;
      root.queued = [];
      root.missing = code === 127;
      root.endSweep();
      root.scanning = false;
    }
  }
  function send(req) {
    const line = JSON.stringify(req) + "\n";
    if (up) helper.write(line);
    else {
      queued = queued.concat([line]);
      missing = false;
      helper.running = true;
    }
  }

  function handle(e) {
    if (e.ev === "net") {
      net = e;
      scanned = e.scanned || 0;
      if (e.state !== "home") guardAsk = false;
    } else if (e.ev === "hosts") {
      hosts = e.hosts;
      if (!current) sel = (hosts.find(h => h.new) || hosts.find(h => !h.you) || hosts[0] || { mac: "" }).mac;
      if (e.done) {
        scanning = false;
        scanned = e.scanned;
        now = Math.floor(Date.now() / 1000);
        if (!sweeping) arm = 360;
        say("graph", "blue", hosts.filter(h => h.up).length + " devices up", 1800);
      } else if (net && net.state === "home" && !scanning && Math.floor(Date.now() / 1000) - scanned > 120) scan();
    } else if (e.ev === "scanning") {
      scanning = true;
      startSweep();
    } else if (e.ev === "scanfail") {
      scanning = false;
      endSweep();
      if (e.reason !== "not yours") say("warning", "orange", "the scan failed · " + e.reason, 4000);
    } else if (e.ev === "name") {
      hosts = hosts.map(h => h.mac === e.mac && !h.label ? Object.assign({}, h, { name: e.name, src: e.src }) : h);
    } else if (e.ev === "label") {
      hosts = hosts.map(h => h.mac === e.mac ? Object.assign({}, h, { label: e.label, src: e.label ? "yours" : h.src, new: e.label ? false : h.new }) : h);
    } else if (e.ev === "forgot") {
      hosts = hosts.filter(h => h.mac !== e.mac);
      if (sel === e.mac) sel = (hosts.find(h => h.gw) || hosts[0] || { mac: "" }).mac;
    } else if (e.ev === "waking") {
      waking = e.mac;
    } else if (e.ev === "woke") {
      waking = "";
      hosts = hosts.map(h => h.mac === e.mac ? Object.assign({}, h, { up: true, wol: true }) : h);
      const h = hosts.find(x => x.mac === e.mac);
      say("power", "green", (h ? L.shown(h) : e.mac) + " is up · answered after " + e.seconds + " s", 3000);
    } else if (e.ev === "wakefail") {
      waking = "";
      say("warning", "orange", "no answer after two minutes", 3200);
    }
  }

  // ---- the sweep ----
  function startSweep() {
    if (Globals.eyeCandyOff) { arm = 360; sweeping = false; return; }
    arm = 0;
    sweeping = true;
  }
  function endSweep() { sweeping = false; arm = 360; }
  Timer {
    interval: 40
    running: root.sweeping
    repeat: true
    onTriggered: {
      if (root.arm < 360) root.arm = Math.min(360, root.arm + 6);
      else if (!root.scanning) root.endSweep();
    }
  }

  // ---- what the keys do ----
  function scan() { if (!scanning && mode === "map") send({ op: "scan", once: once }); }
  function scanOnce() { guardAsk = false; once = true; send({ op: "scan", once: true }); say("graph", "peach", "Scanning " + (net ? net.name : "the network") + " once · forgotten when you leave", 3000); }
  function trust() { send({ op: "trust" }); say("shield-check", "green", (net ? net.name : "network") + " marked as yours · scans won't ask again here", 2800); }
  function select(mac) { sel = mac; naming = false; }
  function move(d) { select(L.step(hosts, filter, sel, d)); }
  function startName() {
    const h = current;
    if (!h || h.you) return;
    draft = h.label || h.name || "";
    naming = true;
  }
  function saveName() {
    if (current) send({ op: "label", mac: current.mac, name: draft });
    naming = false;
  }
  function copy(text, what) {
    Quickshell.execDetached(["wl-copy", text]);
    say("copy", "green", "Copied · " + (what || text), 1800);
  }
  function copyIp() { if (current) copy(current.ip); }
  function copyMac() { if (current) copy(current.mac); }
  function wake() {
    const h = current;
    if (h && !h.up && !waking) send({ op: "wake", mac: h.mac, ip: h.ip });
  }
  function forget() {
    const h = current;
    if (h && !h.up) send({ op: "forget", mac: h.mac });
  }
}
