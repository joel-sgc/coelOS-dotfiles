.pragma library

// Pure logic of the share UI (design: example/Share.dc.html, the `SH` kit):
// the networks, which one a device uses, and keyboard movement over the grid.
// Tests: tests/share/.

// One Dark defaults -- LauncherPanel.qml overwrites these with the active
// palette via setPalette(), the same pattern island/Parts.js uses, since a
// pragma library script can't import the Pal singleton itself. TRANSPORTS'
// own .color fields are captured once at module load (not re-read on every
// access like fileIcon()'s C.* below), so setPalette mutates them directly.
const C = {
  localsend: "#2bbac5", quickshare: "#89ca78", airdrop: "#61afef",
  image: "#d55fde", pdf: "#ef596f", archive: "#d19a66", file: "#abb2bf",
};

// Listed in default preference order: same network first, then Wi-Fi Direct,
// then AWDL.
const ORDER = ["localsend", "quickshare", "airdrop"];
const TRANSPORTS = {
  localsend: { label: "LocalSend", icon: "paper-plane-tilt", color: C.localsend, how: "same network · fastest" },
  quickshare: { label: "Quick Share", icon: "share-network", color: C.quickshare, how: "Wi-Fi Direct / hotspot" },
  airdrop: { label: "AirDrop", icon: "broadcast", color: C.airdrop, how: "AWDL · Apple only" },
};
function setPalette(p) {
  Object.assign(C, p);
  TRANSPORTS.localsend.color = C.localsend;
  TRANSPORTS.quickshare.color = C.quickshare;
  TRANSPORTS.airdrop.color = C.airdrop;
}
const KIND_ICONS = {
  phone: "device-mobile", android: "device-mobile-camera", tablet: "device-tablet",
  laptop: "laptop", desktop: "desktop-tower",
};
const COLUMNS = 4;

// The device's networks that are on, in preference order.
function reachable(dev, off) {
  return ORDER.filter(t => dev.via.indexOf(t) >= 0 && !(off && off[t]));
}

// The network a send would use: what was picked, else what this device used
// last, else the preference order. "" when none of them is on.
function viaOf(dev, choice, off) {
  const on = reachable(dev, off);
  for (const want of [choice && choice[dev.id], dev.prefer])
    if (want && on.indexOf(want) >= 0) return want;
  return on.length ? on[0] : "";
}

function nextVia(dev, choice, off) {
  const on = reachable(dev, off);
  if (!on.length) return "";
  return on[(on.indexOf(viaOf(dev, choice, off)) + 1) % on.length];
}

// Grid movement. `own` is one row; `near` wraps every COLUMNS tiles below it.
function move(own, near, sel, key) {
  const ids = own.concat(near);
  if (!ids.length) return "";
  let i = ids.indexOf(sel);
  if (i < 0) return ids[0];
  const n = own.length;
  const rows = [];
  if (n) rows.push([0, n]);
  for (let s = n; s < ids.length; s += COLUMNS) rows.push([s, Math.min(COLUMNS, ids.length - s)]);
  const row = rows.findIndex(r => i >= r[0] && i < r[0] + r[1]);
  const col = i - rows[row][0];
  const at = r => rows[r][0] + Math.min(col, rows[r][1] - 1);
  if (key === "right") i = Math.min(ids.length - 1, i + 1);
  else if (key === "left") i = Math.max(0, i - 1);
  else if (key === "down" && row + 1 < rows.length) i = at(row + 1);
  else if (key === "up" && row > 0) i = at(row - 1);
  return ids[i];
}

// The prompts to switch on what networks lack: one per label, however many
// networks offer it. `note` names them unless the label already does.
function prompts(fixes) {
  const out = [];
  for (const net of ORDER) {
    const label = fixes && fixes[net];
    if (!label) continue;
    const same = out.find(p => p.label === label);
    if (same) same.nets.push(net);
    else out.push({ label, nets: [net] });
  }
  for (const p of out) {
    const names = p.nets.map(n => TRANSPORTS[n].label);
    p.note = names.every(n => p.label.indexOf(n) >= 0) ? "" : "for " + names.join(", ");
  }
  return out;
}

// What "receiving on" is called by each network.
const RECEIVING = { airdrop: "everyone", quickshare: "everyone", localsend: "on" };

function size(bytes) {
  if (!bytes) return "";
  if (bytes >= 1e9) return (bytes / 1e9).toFixed(1) + " GB";
  if (bytes >= 1e6) return (bytes / 1e6).toFixed(1) + " MB";
  if (bytes >= 1e3) return Math.round(bytes / 1e3) + " KB";
  return bytes + " B";
}

// [icon, colour] for a file chip.
function fileIcon(name) {
  const ext = String(name).split(".").pop().toLowerCase();
  if (["png", "jpg", "jpeg", "gif", "webp", "heic"].indexOf(ext) >= 0) return ["image", C.image];
  if (ext === "pdf") return ["file-pdf", C.pdf];
  if (["zip", "gz", "xz", "zst", "tar", "7z"].indexOf(ext) >= 0) return ["file-zip", C.archive];
  return ["file", C.file];
}

// What is being sent, in a few words: "3 files", "link", "2 photos".
function what(payload) {
  if (!payload) return "";
  if (payload.kind !== "files") return payload.kind;
  const items = payload.items || [];
  const photos = items.every(f => fileIcon(f.name)[0] === "image");
  const noun = photos ? "photo" : "file";
  return items.length + " " + noun + (items.length === 1 ? "" : "s");
}

function total(payload) {
  return ((payload && payload.items) || []).reduce((n, f) => n + (f.size || 0), 0);
}

const BUSY = ["queued", "waiting", "sending"];
function busy(status) {
  return Object.keys(status).filter(id => BUSY.indexOf(status[id].st) >= 0);
}

// Overall percent of the sends not yet over (queued and waiting count as 0).
function percent(status) {
  const ids = busy(status);
  if (!ids.length) return 0;
  return Math.round(ids.reduce((n, id) => n + (status[id].p || 0), 0) / ids.length);
}
