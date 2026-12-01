pragma Singleton
import QtQuick
import Quickshell
import "../share/Share.js" as Share

// The shell's side of file sharing. The modal (share/), the pill
// (island/sources/ShareSource) and the launcher only ever talk to this; it
// talks to one `backend` in JSON-shaped messages: ShareDaemon (coel-shared,
// modules/share), or ShareDemo when COEL_SHARE_DEMO=1.
//
// A backend has `readonly property bool demo`, `function request(msg)` and
// `signal event(msg)`.
//
// requests (msg.op):
//   hello    {}              send me everything
//   sources  {}              refresh the launcher rows
//   discover {on}            start / stop looking (the backend decides how long
//                            a radio stays up after "off")
//   payload  {from}          what to share: "shot" | "clipboard" | "files" | "add"
//   send     {to:[id], via:{id:net}, payload}
//   cancel   {}              every running send
//   accept   {id, own}       own: also add the sender to your devices
//   decline  {id}
//   visibility {net, value}
//   own      {id, own}       add to your devices
//   fix      {net}           do what networks.fixes[net] offers (switch something on, change channel)
//   unown    {id}
// events (msg.ev):
//   sources  {shot, clipboard}                         for the launcher rows
//   networks {off:{net:reason}, visibility:{net:value}, fixes:{net:label}}
//   device   {id, name, kind, own, via:[net], prefer, here}   add or update
//   gone     {id}
//   looking  {on}
//   payload  {payload:{kind, title, items:[{name,size,path}] | text}}
//   picking  {on}                      a file chooser is up: step aside
//   queued {to}                 waits for the Wi-Fi card
//   waiting | progress | done | declined | failed | cancelled
//            {to, p, rate, why, secs, name, via, what, bytes, pin}
//   incoming {id, from, device, via, pin, items, bytes, urls, own, timeout}
//   withdrawn {id}
//   receiving {id, from, what, via, p}            p < 0: unknown
//   received  {id, from, what, folder, path, link}
//   receive_failed {id, from, why}
//   reset | offline {}                 (from ShareDaemon) (re)connected / lost
//
// AirDrop incoming is never auto-accepted: its sender is only a name anyone can
// copy. That rule is the backend's to keep.
Singleton {
  id: hub

  property var backend: null
  readonly property bool demo: !!backend && backend.demo
  Component { id: demoBackend; ShareDemo {} }
  Component { id: daemonBackend; ShareDaemon {} }

  // ---- modal ----
  property bool open: false
  property string tab: "send"

  // ---- state ----
  property var devices: []         // in the backend's order, so tiles never jump
  property var off: ({})
  property var visibility: ({ airdrop: "off", quickshare: "off", localsend: "off" })
  // net -> label of something the user can ask for that would get it working.
  property var fixes: ({})
  property bool looking: false
  property var payload: null
  property bool picking: false
  readonly property bool hasPayload: !!payload && (payload.kind !== "files" || payload.items.length > 0)
  property var sources: ({})
  property var status: ({})        // id -> {st, p, rate, why}
  property var incoming: ({})      // id -> request
  property var receiving: ({})     // id -> {from, what, via, p}
  property string sel: ""
  property var picked: []
  property var choice: ({})        // id -> network picked by hand

  readonly property var busyIds: Share.busy(status)
  readonly property bool sending: busyIds.length > 0
  // Visible tiles: your devices always, others only while they answer.
  readonly property var ownDevices: devices.filter(d => d.own)
  readonly property var nearDevices: devices.filter(d => !d.own && d.here)

  signal ended(var info)           // {id, st, name, via, what, size, why, secs}
  signal asked(var request)
  signal withdrawn(string id)
  signal received(var info)
  signal receiveFailed(var info)

  function device(id) { return devices.find(d => d.id === id) || null; }
  function via(dev) { return Share.viaOf(dev, choice, off); }

  function request(msg) { if (backend) backend.request(msg); }

  // from: "" keeps the current payload (or takes the clipboard); deviceId
  // preselects a tile.
  function openModal(from, deviceId) {
    if (!backend) return;
    const wasOpen = open;
    tab = "send";
    if (from || !payload) request({ op: "payload", from: from || "clipboard" });
    if (!wasOpen) {
      picked = [];
      open = true;
      request({ op: "discover", on: true });
    }
    if (deviceId) sel = deviceId;
    else if (!device(sel) && devices.length) sel = devices[0].id;
  }
  // Opens, and sends to one device as soon as the payload is known.
  property string sendWhenReady: ""
  function openAndSend(from, deviceId) {
    sendWhenReady = deviceId;
    payload = null;
    openModal(from, deviceId);
  }

  function close() {
    sendWhenReady = "";
    if (!open) return;
    open = false;
    picked = [];
    // Endings are only kept while the modal is up.
    const keep = ({});
    for (const id of busyIds) keep[id] = status[id];
    status = keep;
    request({ op: "discover", on: false });
  }

  function togglePick(id) {
    picked = picked.indexOf(id) >= 0 ? picked.filter(x => x !== id) : picked.concat([id]);
    sel = id;
  }
  function choose(id, net) {
    const next = Object.assign({}, choice);
    next[id] = net;
    choice = next;
  }
  function cycleVia(id) {
    const d = device(id);
    if (d) choose(id, Share.nextVia(d, choice, off));
  }

  // Where ⏎ would send: the picked tiles, else the selected one; never a tile
  // that is already busy or out of reach.
  readonly property var targets: (picked.length ? picked : [sel]).filter(id => {
    const d = device(id);
    return d && d.here && via(d) !== "" && busyIds.indexOf(id) < 0;
  })
  function send(ids) {
    const to = ids || targets;
    if (!to.length || !hasPayload) return;
    const nets = ({});
    for (const id of to) nets[id] = via(device(id));
    request({ op: "send", to: to, via: nets, payload: payload });
    picked = [];
  }
  function cancel() { request({ op: "cancel" }); }
  function accept(id, own) { request({ op: "accept", id: id, own: !!own }); forget(id); }
  function decline(id) { request({ op: "decline", id: id }); forget(id); }
  function setVisibility(net, value) { request({ op: "visibility", net: net, value: value }); }
  function fix(net) { request({ op: "fix", net: net }); }
  function unown(id) { request({ op: "unown", id: id }); }
  function own(id) { request({ op: "own", id: id, own: true }); }

  function put(map, id, value) {
    const next = Object.assign({}, map);
    if (value === null) delete next[id];
    else next[id] = value;
    return next;
  }
  function forget(id) {
    incoming = put(incoming, id, null);
    withdrawn(id);
  }

  function handle(m) {
    switch (m.ev) {
    case "sources": sources = m; break;
    case "networks":
      if (m.off) off = m.off;
      if (m.visibility) visibility = m.visibility;
      fixes = m.fixes || ({});
      break;
    case "looking": looking = m.on; break;
    case "payload": {
      payload = m.payload;
      const to = sendWhenReady, d = device(to);
      sendWhenReady = "";
      // Your own device: no need to wait for it to show up in discovery.
      if (d && hasPayload) {
        const nets = ({});
        nets[to] = via(d);
        request({ op: "send", to: [to], via: nets, payload: payload });
      }
      break;
    }
    case "device": {
      const i = devices.findIndex(d => d.id === m.id);
      const next = devices.slice();
      if (i >= 0) next[i] = m; else next.push(m);
      devices = next;
      if (!sel) sel = m.id;
      break;
    }
    case "gone": devices = devices.filter(d => d.id !== m.id); break;
    case "picking": picking = m.on; break;
    case "reset":
    case "offline": {
      devices = []; status = ({}); receiving = ({}); looking = false; picking = false;
      for (const id in incoming) withdrawn(id);
      incoming = ({});
      if (m.ev === "offline") {
        const why = "share service not running";
        off = { airdrop: why, quickshare: why, localsend: why };
        visibility = { airdrop: "off", quickshare: "off", localsend: "off" };
        fixes = ({});
      } else if (open) {
        // Reconnected under an open modal: ask again once hello has gone out.
        Qt.callLater(() => request({ op: "discover", on: true }));
      }
      break;
    }
    case "queued": status = put(status, m.to, { st: "queued", p: 0, rate: "", pin: "" }); break;
    case "waiting":
    case "progress":
      status = put(status, m.to, { st: m.ev === "waiting" ? "waiting" : "sending",
        // The ring never goes backwards.
        p: Math.max(m.p || 0, (status[m.to] && status[m.to].p) || 0), rate: m.rate || "",
        pin: m.pin || (status[m.to] && status[m.to].pin) || "" });
      break;
    case "done":
    case "declined":
    case "failed": {
      const d = device(m.to), net = d ? via(d) : "";
      status = put(status, m.to, { st: m.ev, p: 100, why: m.why || "" });
      ended({ id: m.to, st: m.ev, name: m.name || (d ? d.name : m.to), via: m.via || net, why: m.why || "",
              what: m.what || Share.what(payload),
              size: Share.size(m.bytes !== undefined ? m.bytes : Share.total(payload)), secs: m.secs || 0 });
      if (!open) status = put(status, m.to, null);
      break;
    }
    case "cancelled": status = put(status, m.to, null); break;
    case "incoming": incoming = put(incoming, m.id, m); asked(m); break;
    case "withdrawn": forget(m.id); receiving = put(receiving, m.id, null); break;
    case "receiving": receiving = put(receiving, m.id, m); break;
    case "received": receiving = put(receiving, m.id, null); received(m); break;
    case "receive_failed": receiving = put(receiving, m.id, null); receiveFailed(m); break;
    }
  }

  Connections {
    target: hub.backend
    function onEvent(msg) { hub.handle(msg); }
  }
  Component.onCompleted: {
    const demoWanted = Quickshell.env("COEL_SHARE_DEMO") === "1";
    if (!demoWanted && !HostConfig.share) return;   // no network enabled on this machine
    backend = (demoWanted ? demoBackend : daemonBackend).createObject(hub);
    request({ op: "hello" });
  }
}
