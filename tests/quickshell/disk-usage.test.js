// Tests for home/quickshell/du/Du.js:  python3 tests/run.py disk-usage-view
// (or directly: node tests/quickshell/disk-usage.test.js). require()ing this file EXPORTS { passed, failed, results };
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "du", "Du.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const D = new Function(src + "\nreturn { fmt, count, percent, ago, tilde, join, parentOf, crumbs, squarify, tiles, targets, guard, rowTag };")();

let passed = 0, failed = 0;
const failures = [];
const results = [];
function test(name, fn) {
  try { fn(); passed++; results.push({ name, ok: true }); }
  catch (e) { failed++; failures.push("  FAIL  " + name + "\n        " + e.message); results.push({ name, ok: false, error: e.message }); }
}
function eq(a, b, msg) {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error((msg || "differs") + ": expected " + JSON.stringify(b) + ", got " + JSON.stringify(a));
}

test("sizes are 1024-based, like ncdu and df", () => {
  eq([D.fmt(0), D.fmt(900), D.fmt(2048), D.fmt(1572864), D.fmt(150 * 1073741824)], ["0 B", "900 B", "2 KB", "1.5 MB", "150 GB"]);
  eq([D.count(1214082), D.percent(1, 3), D.percent(1, 0)], ["1 214 082", "33%", "0.0%"]);
});

test("how old a scan is", () => {
  eq([D.ago(1000, 1010), D.ago(0, 600), D.ago(0, 3600), D.ago(0, 2 * 86400)], ["just now", "10 min ago", "1 hour ago", "2 days ago"]);
});

test("paths", () => {
  eq([D.tilde("/home/u", "/home/u"), D.tilde("/home/u/a", "/home/u"), D.tilde("/home/uu", "/home/u")], ["~", "~/a", "/home/uu"]);
  eq([D.join("/", "nix"), D.join("/a", "b"), D.parentOf("/a"), D.parentOf("/a/b")], ["/nix", "/a/b", "/", "/a"]);
});

test("crumbs above the scan's top are out of reach", () => {
  const c = D.crumbs("/home/u/p", "/home/u");
  eq(c.map(x => x.label), ["/", "home", "u", "p"]);
  eq(c.map(x => x.outside), [true, true, false, false]);
  eq(D.crumbs("/var", "/").map(x => x.outside), [false, false]);
});

test("the treemap fills its rectangle without overlap", () => {
  const r = D.squarify([6, 6, 4, 3, 2, 2, 1].map(v => ({ v })), 600, 400);
  eq(r.length, 7);
  eq(Math.round(r.reduce((a, t) => a + t.w * t.h, 0)), 240000);
  for (const t of r) if (t.x < -0.01 || t.y < -0.01 || t.x + t.w > 600.01 || t.y + t.h > 400.01) throw new Error("outside");
  for (let i = 0; i < r.length; i++) for (let j = i + 1; j < r.length; j++) {
    const a = r[i], b = r[j];
    if (a.x < b.x + b.w - 0.01 && b.x < a.x + a.w - 0.01 && a.y < b.y + b.h - 0.01 && b.y < a.y + a.h - 0.01) throw new Error("overlap");
  }
  eq(D.squarify([], 10, 10), []);
  eq(D.squarify([{ v: 1 }], 0, 10), []);
});

test("the small ones become one tile", () => {
  const t = D.tiles({ tiles: [{ name: "a", size: 10, asize: 5 }, { name: "z", size: 0, asize: 0 }], rest: { count: 3, size: 4, asize: 2 } }, false);
  eq(t.map(x => [x.name, x.v]), [["a", 10], ["3 more", 4]]);
  eq(D.tiles(null), []);
});

const rows = [
  { name: "store", path: "/nix/store", flag: "nix" },
  { name: "mine", path: "/home/u/mine", flag: "" },
  { name: "var", path: "/var/x", flag: "", root: true },
  { name: "usb", path: "/home/u/usb", flag: "skipped" },
];

test("d acts on the marked rows, else the selection", () => {
  eq(D.targets(rows, [], "mine").map(r => r.name), ["mine"]);
  eq(D.targets(rows, ["var", "mine"], "store").map(r => r.name), ["mine", "var"]);
  eq(D.targets(rows, [], "gone"), []);
});

test("nix is never offered for removal, root-owned only for delete", () => {
  eq(D.guard([rows[1]]), "");
  eq(D.guard([rows[1], rows[0]]), "nix");
  eq(D.guard([{ path: "/nix", flag: "nix" }]), "nix");
  eq(D.guard([rows[2]]), "root");
  eq(D.guard([rows[3]]), "blocked");
  eq(D.guard([]), "blocked");
});

module.exports = { passed, failed, results };
if (require.main === module) {
  if (failures.length) console.log(failures.join("\n"));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed ? 1 : 0);
}
