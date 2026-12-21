pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Bluetooth

// ===== BLUETOOTH BACKEND =====
// State + actions for sysPanel/dropdowns/BluetoothDropdown.qml (the UI --
// everything behind it lives here instead), split out so the dropdown
// itself can be lazy-loaded (Panel.qml) without losing the one thing that
// can't be: the pairing-agent link. home/bluetooth-agent/coel_bt_agent.py
// (systemd user service bluetooth-agent) registers as BlueZ's default
// KeyboardDisplay agent and forwards every question -- compare a passkey,
// type a PIN/passkey, allow a connection -- over
// $XDG_RUNTIME_DIR/coel-bt-agent.sock as JSON lines (the protocol is
// documented at the top of that script). A device can ask one of these at
// any time, including while nobody has the dropdown open, so the socket +
// `pair` state it drives have to survive the dropdown not existing --
// attentionRequested below is what tells Panel.qml to open it.
//
// Pure UI/display state (which row is highlighted, the spinner's current
// frame, a11y colors) stays in BluetoothDropdown.qml itself -- none of
// that needs to survive the dropdown closing, same as every other lazy
// dropdown this session landing back on its default view.
Singleton {
  id: root

  // ----- real adapter state -----
  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool powered: adapter !== null && adapter.enabled
  readonly property bool discoverable: adapter !== null && adapter.discoverable
  readonly property bool scanning: adapter !== null && adapter.discovering
  readonly property string adapterId: adapter !== null ? adapter.adapterId : "—"

  function togglePower() {
    if (!adapter) return;
    const on = !adapter.enabled;
    adapter.enabled = on;
    Sounds.toggle(on);
  }
  function toggleDiscoverable() { if (adapter) adapter.discoverable = !adapter.discoverable; }
  function toggleScanning() { if (adapter) adapter.discovering = !adapter.discovering; }

  // BlueZ's Icon property follows the freedesktop icon-naming spec --
  // maps the handful of values real peripherals actually report to a
  // Phosphor glyph and a plain-word "kind" for the nearby list.
  function iconFor(blueIcon) {
    const map = {
      "audio-headphones": "headphones", "audio-headset": "headphones",
      "audio-card": "speaker-high", "multimedia-player": "speaker-high",
      "input-mouse": "mouse", "input-keyboard": "keyboard",
      "input-tablet": "device-mobile", "phone": "device-mobile", "computer": "device-mobile",
    };
    return map[blueIcon] || "question";
  }
  function kindFor(blueIcon) {
    const map = {
      "audio-headphones": "headphones", "audio-headset": "headset",
      "audio-card": "speaker", "multimedia-player": "speaker",
      "input-mouse": "mouse", "input-keyboard": "keyboard",
      "input-tablet": "tablet", "phone": "phone", "computer": "computer",
    };
    return map[blueIcon] || "unknown";
  }

  // Devices on the default adapter only -- Bluetooth.devices is every
  // device across every adapter Quickshell knows about.
  readonly property var adapterDevices: {
    const out = [];
    if (!adapter) return out;
    for (const d of Bluetooth.devices.values) {
      if (d.adapter === adapter) out.push(d);
    }
    return out;
  }
  readonly property var pairedDevices: adapterDevices.filter(d => d.paired).map(d => ({
    device: d,
    name: d.name || d.deviceName || d.address,
    icon: iconFor(d.icon),
    kind: kindFor(d.icon),
    connected: d.connected,
    trusted: d.trusted,
    battery: d.batteryAvailable ? Math.round(d.battery * 100) : -1,
    address: d.address,
  }))
  // deviceName is BlueZ's own Name property -- what the device actually
  // broadcasts -- as opposed to `name`/Alias, which silently falls back
  // to the bare address when nothing real was ever broadcast. A live BLE
  // scan turns up a *lot* of that: other people's phones, earbuds cases,
  // fitness trackers, IoT junk, all advertising with no name at all.
  // Requiring a real deviceName is what actually separates "a peripheral
  // worth pairing with" from that noise, not just a cosmetic filter.
  readonly property var nearbyDevices: adapterDevices.filter(d => !d.paired && d.deviceName && d.deviceName.length > 0).map(d => ({
    device: d,
    name: d.name || d.deviceName,
    icon: iconFor(d.icon),
    kind: kindFor(d.icon),
  }))

  function toggleConnect(entry) {
    if (!entry) return;
    if (entry.connected) entry.device.disconnect();
    else startConnect(entry);
  }
  function toggleTrust(entry) {
    if (!entry) return;
    entry.device.trusted = !entry.device.trusted;
  }
  function forget(entry) {
    if (!entry) return;
    entry.device.forget();
  }

  // ----- pairing flow -----
  // `pair` is the modal's state, or null when it's closed:
  //   { stage, dev:{name,address,icon}, code, entered, reqId, left, deadline, reason, ours }
  // stage: request (waiting) | confirm | type | passkey | pin | authorize | done | failed
  property var pairingDevice: null          // Quickshell Device we called pair() on, if any
  property var pair: null
  property bool userCancelled: false
  readonly property bool pairingOpen: pair !== null
  signal attentionRequested()               // an agent question arrived: Panel opens this dropdown

  function setPair(patch) { pair = Object.assign({}, pair || {}, patch); }
  function devInfo(d) { return { name: d.name || d.deviceName || d.address, address: d.address, icon: d.icon || "" }; }
  function pad6(n) { return String(n).padStart(6, "0"); }

  // Pair/connect go through the agent when it is reachable (real step events and BlueZ's own error
  // text); otherwise straight through Quickshell, which only reports pairing/paired/connected.
  readonly property var pairSteps: ["reaching the device", "authenticating", "paired"]
  readonly property var connectSteps: ["reaching the device", "connecting services", "connected"]
  function sendAgent(obj) { agentSock.write(JSON.stringify(obj) + "\n"); agentSock.flush(); }
  function beginOp(mode, dev, quickshellDevice) {
    userCancelled = false;
    pairingDevice = quickshellDevice;
    const viaAgent = agentOnline && agentVersion >= 2;       // an older agent (not rebuilt yet) lacks the commands
    pair = { stage: "request", mode: mode, dev: dev, reqId: -1, left: -1, ours: true, step: 0, viaAgent: viaAgent, kind: dev.icon };
    if (viaAgent) {
      requestGuard.stop();
      sendAgent({ cmd: mode, address: dev.address });
    } else {
      requestGuard.restart();
      if (mode === "pair") quickshellDevice.pair(); else quickshellDevice.connect();
    }
  }
  function startPairing(entry) { if (entry) beginOp("pair", devInfo(entry.device), entry.device); }
  function startConnect(entry) { if (entry) beginOp("connect", devInfo(entry.device), entry.device); }
  function retryPairing() {
    if (!pair || !pairingDevice) { closePair(); return; }
    beginOp(pair.mode || "pair", pair.dev, pairingDevice);
  }
  function closePair() {
    requestGuard.stop(); doneTimer.stop();
    pair = null;
    pairingDevice = null;
    userCancelled = false;
  }
  function cancelPairing() {
    if (!pair) return;
    if (pair.stage === "failed" || pair.stage === "done") { closePair(); return; }
    userCancelled = true;
    if (pair.reqId >= 0) sendReply(false, null);
    if (pair.viaAgent) sendAgent({ cmd: "cancel", address: pair.dev.address });
    else if (pairingDevice && pair.mode !== "connect") pairingDevice.cancelPair();
    closePair();
  }
  function failPair(reason) {
    if (!pair || pair.stage === "done") return;
    requestGuard.stop();
    setPair({ stage: "failed", reason: reason, reqId: -1, left: -1 });
  }
  function donePair() {
    if (!pair || pair.stage === "done") return;
    requestGuard.stop();
    setPair({ stage: "done", reqId: -1, left: -1 });
    doneTimer.restart();
  }
  Timer { id: doneTimer; interval: 1100; onTriggered: root.closePair() }
  // BlueZ can refuse a Pair() so fast that `pairing` never visibly flips, which would leave the
  // modal on "requesting" forever -- give up if nothing at all happened.
  Timer {
    id: requestGuard; interval: 20000
    onTriggered: if (root.pair && root.pair.stage === "request") root.failPair("no response from the device")
  }
  Connections {
    target: root.pairingDevice
    function onPairingChanged() {
      const d = root.pairingDevice;
      if (!d || d.pairing || !root.pair || root.pair.viaAgent) return;
      if (d.paired) root.donePair();
      else if (!root.userCancelled) root.failPair("pairing failed -- the device refused, timed out or went out of range");
    }
    function onPairedChanged() { if (root.pairingDevice && root.pairingDevice.paired && root.pair && !root.pair.viaAgent) root.donePair(); }
    function onConnectedChanged() { const p = root.pair; if (p && !p.viaAgent && p.mode === "connect" && root.pairingDevice.connected) root.donePair(); }
  }

  // ----- pairing agent link -----
  // Reconnects every 3s while the socket is down (agent restarting, not yet started).
  readonly property string agentSocketPath: Quickshell.env("COEL_BT_AGENT_SOCKET") || ((Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/coel-bt-agent.sock")
  readonly property bool agentOnline: agentSock.connected
  property int agentVersion: 0
  Socket {
    id: agentSock
    path: root.agentSocketPath
    connected: true
    parser: SplitParser { onRead: line => root.onAgentLine(line) }
  }
  Timer {
    interval: 3000; repeat: true; running: !agentSock.connected
    onTriggered: { agentSock.connected = false; agentSock.connected = true; }
  }
  function sendReply(accept, value) {
    if (!pair || pair.reqId < 0) return;
    agentSock.write(JSON.stringify({ cmd: "reply", id: pair.reqId, accept: accept, value: value }) + "\n");
    agentSock.flush();
    setPair({ stage: "request", reqId: -1, left: -1, deadline: 0 });
    requestGuard.restart();
  }
  readonly property var serviceNames: ({
    "0000110b": "audio output (A2DP)", "0000110a": "audio source", "0000111e": "hands-free calls",
    "00001108": "headset calls", "00001124": "keyboard / mouse (HID)", "00001812": "keyboard / mouse (HID)",
  })
  function onAgentLine(line) {
    let m;
    try { m = JSON.parse(line); } catch (e) { return; }
    if (m.event === "hello") { agentVersion = m.version || 1; return; }
    if (m.event === "request") {
      // A question about a device we didn't start pairing with (it started it): open a modal for it.
      if (!pair || pair.dev.address !== m.device.address) pair = { stage: "request", dev: m.device, reqId: -1, left: -1, ours: false };
      const base = { dev: m.device, reqId: m.id, left: m.timeout, deadline: Date.now() + m.timeout * 1000, entered: 0 };
      if (m.kind === "confirm") setPair(Object.assign(base, { stage: "confirm", code: pad6(m.passkey) }));
      else if (m.kind === "passkey" || m.kind === "pincode") setPair(Object.assign(base, { stage: m.kind === "passkey" ? "passkey" : "pin", input: "" }));
      else setPair(Object.assign(base, { stage: "authorize", service: m.kind === "service" ? (serviceNames[String(m.uuid).slice(0, 8)] || "a service") : "" }));
      requestGuard.stop();
      if (pair.step < 1) setPair({ step: 1 });
      attentionRequested();
    } else if (m.event === "display") {
      if (!pair || pair.dev.address !== m.device.address) pair = { stage: "request", dev: m.device, reqId: -1, left: -1, ours: false };
      setPair({ stage: "type", dev: m.device, code: m.kind === "passkey" ? pad6(m.passkey) : String(m.passkey), entered: m.entered, reqId: -1, left: -1 });
      requestGuard.stop();
      attentionRequested();
    } else if (m.event === "cancel") {
      if (pair && pair.reqId === m.id) failPair(m.reason === "timeout" ? "timed out waiting for an answer" : "cancelled by the device");
    } else if (m.event === "status") {
      if (!pair || !pair.viaAgent || pair.dev.address.toUpperCase() !== String(m.address).toUpperCase() || pair.stage === "done" || pair.stage === "failed") return;
      if (m.step === "linking") setPair({ step: Math.max(pair.step, 0) });
      else if (m.step === "linked") setPair({ step: Math.max(pair.step, 1) });
      else if (m.step === "resolved") setPair({ step: Math.max(pair.step, 2) });
      else if (m.step === "done") donePair();
      else if (m.step === "failed" && !userCancelled) failPair(m.reason || "failed");
    } else if (m.event === "paired") {
      if (pair && pair.dev.address === m.device.address && m.paired) donePair();
    }
  }
  // Seconds left on a request (drives the title-bar counter and the bar).
  Timer {
    interval: 500; repeat: true; running: root.pair !== null && root.pair.deadline > 0
    onTriggered: if (root.pair && root.pair.deadline > 0) root.setPair({ left: Math.max(0, Math.ceil((root.pair.deadline - Date.now()) / 1000)) })
  }
}
