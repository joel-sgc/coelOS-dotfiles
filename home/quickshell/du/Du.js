.pragma library

// Pure logic of the disk usage modal (example/Disk Usage.dc.html), tested by
// tests/quickshell/disk-usage.test.js.

// Colour of each category coel_du.py reports (Pal colour names).
const COLORS = {
  games: "green", containers: "orange", apps: "blue", dev: "blue", media: "purple", cache: "yellow",
  build: "yellow", nix: "cyan", downloads: "dim", trash: "muted", other: "dim",
};
function colorName(cat) { return COLORS[cat] || "dim"; }

// 1024-based like ncdu and df -h.
function fmt(bytes) {
  const b = Math.max(0, bytes || 0);
  const units = [["TB", 1099511627776], ["GB", 1073741824], ["MB", 1048576], ["KB", 1024]];
  for (const [unit, size] of units) {
    if (b < size) continue;
    const v = b / size;
    return (v >= 100 || unit === "KB" ? v.toFixed(0) : v.toFixed(1)) + " " + unit;
  }
  return b + " B";
}

function count(n) { return String(Math.round(n || 0)).replace(/\B(?=(\d{3})+(?!\d))/g, " "); }
function shortCount(n) { return n > 999 ? (n / 1000).toFixed(n > 99999 ? 0 : 1) + "k" : String(n); }
function percent(part, whole) {
  const p = whole > 0 ? part / whole * 100 : 0;
  return (p >= 10 ? p.toFixed(0) : p.toFixed(1)) + "%";
}

// "just now", "3 hours ago", "nov 21"; `now` and `then` in seconds.
function ago(then, now) {
  const s = now - then;
  if (s < 90) return "just now";
  if (s < 3600) return Math.round(s / 60) + " min ago";
  if (s < 86400) { const h = Math.round(s / 3600); return h + (h === 1 ? " hour ago" : " hours ago"); }
  if (s < 7 * 86400) { const d = Math.round(s / 86400); return d + (d === 1 ? " day ago" : " days ago"); }
  const date = new Date(then * 1000);
  return ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"][date.getMonth()] + " " + date.getDate();
}

function tilde(path, home) {
  if (home && path === home) return "~";
  return home && path.indexOf(home + "/") === 0 ? "~" + path.slice(home.length) : path;
}

function join(dir, name) { return (dir === "/" ? "" : dir) + "/" + name; }
function parentOf(path) { return path.slice(0, path.lastIndexOf("/")) || "/"; }
function baseName(path) { return path === "/" ? "/" : path.slice(path.lastIndexOf("/") + 1); }

// [{ label, path, outside }] from "/" down; above the scan's top is out of reach.
function crumbs(path, root) {
  const parts = path.split("/").filter(p => p);
  const list = [{ label: "/", path: "/" }];
  parts.forEach((p, i) => list.push({ label: p, path: "/" + parts.slice(0, i + 1).join("/") }));
  return list.map(c => Object.assign(c, { outside: root !== "/" && c.path !== root && c.path.indexOf(root + "/") !== 0 }));
}

// Squarified treemap: [{ v, ... }] largest first into a w x h rectangle.
function squarify(items, w, h) {
  const out = [];
  const total = items.reduce((a, i) => a + i.v, 0);
  if (!total || w <= 0 || h <= 0) return out;
  let rest = items.map(i => Object.assign({}, i, { a: i.v / total * w * h }));
  let x = 0, y = 0, W = w, H = h;
  while (rest.length) {
    const side = Math.min(W, H);
    let row = [], best = Infinity;
    for (const it of rest) {
      const r = row.concat([it]);
      const s = r.reduce((a, i) => a + i.a, 0);
      const mx = Math.max.apply(null, r.map(i => i.a)), mn = Math.min.apply(null, r.map(i => i.a));
      const worst = Math.max(side * side * mx / (s * s), (s * s) / (side * side * mn));
      if (worst > best) break;
      row = r;
      best = worst;
    }
    if (!row.length) break;
    const s = row.reduce((a, i) => a + i.a, 0), thick = s / side;
    let off = 0;
    for (const i of row) {
      const len = i.a / thick;
      out.push(Object.assign({}, i, W >= H ? { x: x, y: y + off, w: thick, h: len } : { x: x + off, y: y, w: len, h: thick }));
      off += len;
    }
    if (W >= H) { x += thick; W -= thick; } else { y += thick; H -= thick; }
    rest = rest.slice(row.length);
  }
  return out;
}

// Treemap input from a listing: the big children, then one "N more" tile.
function tiles(listing, apparent) {
  if (!listing) return [];
  const key = apparent ? "asize" : "size";
  const out = listing.tiles.filter(t => t[key] > 0).map(t => Object.assign({}, t, { v: t[key] }));
  const rest = listing.rest;
  if (rest && rest[key] > 0) out.push({ name: rest.count + " more", v: rest[key], size: rest.size, asize: rest.asize, more: true, cat: "" });
  return out;
}

// The rows d / D act on: the marked ones, else the selected one.
function targets(rows, marked, sel) {
  const m = rows.filter(r => marked.indexOf(r.name) >= 0);
  if (m.length) return m;
  const one = rows.find(r => r.name === sel);
  return one ? [one] : [];
}

// What d / D should open: "nix" (the guard panel), "blocked", "root" (delete only), or "".
function guard(rows) {
  if (!rows.length) return "blocked";
  if (rows.some(r => r.path === "/nix" || r.path.indexOf("/nix/") === 0)) return "nix";
  if (rows.some(r => r.flag === "skipped")) return "blocked";
  return rows.some(r => r.root) ? "root" : "";
}

function note(row) {
  if (!row) return { text: "", color: "muted" };
  if (row.flag === "nix") return { text: "Managed by Nix. Deleting here breaks your system; purge removes what nothing uses.", color: "cyan" };
  if (row.flag === "regen") return { text: "Rebuilt automatically when needed: safe to clear.", color: "yellow" };
  if (row.flag === "skipped") return { text: "Another drive or mount: not scanned.", color: "muted" };
  if (row.flag === "unreadable") return { text: "Could not be read.", color: "muted" };
  if (row.root) return { text: "Not yours: deleting asks your polkit agent, and it can't go to the Trash.", color: "muted" };
  return { text: "", color: "muted" };
}

function rowTag(row) {
  if (row.flag === "nix") return { text: "nix", color: "cyan" };
  if (row.flag === "regen") return { text: "regenerates", color: "yellow" };
  if (row.flag === "skipped") return { text: "skipped", color: "muted" };
  if (row.flag === "unreadable") return { text: "unreadable", color: "muted" };
  return row.root ? { text: "root", color: "muted" } : { text: "", color: "muted" };
}
