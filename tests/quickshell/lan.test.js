// Tests for home/quickshell/lan/Lan.js:  python3 tests/run.py lan-view
// (or directly: node tests/quickshell/lan.test.js). require()ing this file EXPORTS { passed, failed, results };
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "lan", "Lan.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const L = new Function(src + "\nreturn { vendorIcon, label, shown, icon, source, radius, place, found, matches, order, step, when, ago };")();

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

const dev = (o) => Object.assign({ mac: "m" + o.short, ip: "192.168.1." + o.short.slice(1), vendor: "", ping: 5, up: true, label: "", name: "" }, o);
const H = [
  dev({ short: ".1", vendor: "TP-Link", gw: true }),
  dev({ short: ".12", you: true, name: "coel", ping: 0 }),
  dev({ short: ".31", priv: true, ping: 48, label: "pixel-8" }),
  dev({ short: ".50", vendor: "Micro-Star", up: false, name: "gaming-pc", src: "dns" }),
  dev({ short: ".60", vendor: "ecobee" }),
  dev({ short: ".77", vendor: "Tuya Smart", new: true }),
];

test("what a device is called: your name, then the resolved one, then its vendor", () => {
  eq([L.shown(H[2]), L.shown(H[3]), L.shown(H[4]), L.shown(dev({ short: ".9" }))], ["pixel-8", "gaming-pc", "ecobee", "private device"]);
  eq([L.source(H[2]), L.source(H[3]), L.source(H[1]), L.source(H[4])], ["yours", "from dns", "", ""]);
});

test("icons come from the vendor, a hidden address is a phone", () => {
  eq([L.icon(H[0]), L.icon(H[1]), L.icon(H[2]), L.icon(H[5]), L.icon(dev({ short: ".8", vendor: "Nobody" }))],
    ["share-network", "laptop", "device-mobile", "lightbulb", "question"]);
  eq(L.vendorIcon("Sonos Inc."), "speaker-hifi");
});

test("slower answers sit further out, between the two radii", () => {
  eq([Math.round(L.radius(0, 150, 336)), Math.round(L.radius(60, 150, 336))], [150, 336]);
  if (!(L.radius(5, 150, 336) < L.radius(40, 150, 336))) throw new Error("not increasing");
});

test("everything but this computer is placed around it, in order, with a gap at the top", () => {
  const P = L.place(H, 470, 396, 150, 336);
  eq(P.map(p => p.h.short), [".1", ".31", ".50", ".60", ".77"]);
  eq([Math.round(P[0].a), Math.round(P[4].a)], [18, 342]);
  eq(L.place([H[1]], 0, 0, 1, 2), []);
  eq(Math.round(L.place([H[0]], 0, 0, 1, 2)[0].a), 180, "a lone device sits at the bottom");
});

test("the sweep reveals a node when the arm passes its angle", () => {
  const P = L.place(H, 470, 396, 150, 336);
  eq([L.found(P[4], false, 0), L.found(P[4], true, 100), L.found(P[0], true, 100)], [true, false, true]);
});

test("filter by name, address, vendor or mac; devices that are up come first", () => {
  eq(L.order(H, "").map(h => h.short), [".1", ".12", ".31", ".60", ".77", ".50"]);
  eq(L.order(H, "tuya").map(h => h.short), [".77"]);
  eq(L.order(H, ".5").map(h => h.short), [".50"]);
  eq(L.order(H, "gaming").map(h => h.short), [".50"]);
});

test("j and k stay inside the list", () => {
  eq([L.step(H, "", "m.1", 1), L.step(H, "", "m.1", -1), L.step(H, "", "m.50", 1), L.step(H, "", "nobody", 1)], ["m.12", "m.1", "m.50", "m.1"]);
});

test("when something was seen", () => {
  const now = Math.floor(new Date(2025, 11, 20, 15, 0).getTime() / 1000);
  const at = (y, mo, d, h, mi) => Math.floor(new Date(y, mo, d, h || 0, mi || 0).getTime() / 1000);
  eq([L.when(at(2025, 11, 20, 14, 2), now), L.when(at(2025, 11, 19, 9), now), L.when(at(2025, 11, 12), now), L.when(at(2025, 2, 3), now), L.when(0, now)],
    ["today 14:02", "yesterday", "dec 12", "mar 2025", "—"]);
  eq([L.ago(now - 5, now), L.ago(now - 120, now), L.ago(now - 7300, now), L.ago(0, now)], ["just now", "2 min ago", "2 hours ago", "never"]);
});

if (require.main === module) {
  console.log(passed + " passed, " + failed + " failed");
  if (failed) { console.log(failures.join("\n")); process.exit(1); }
}
module.exports = { passed, failed, results };
