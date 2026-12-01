// Tests for home/quickshell/share/Share.js:  python3 tests/run.py share
// (or directly: node tests/quickshell/share.test.js). Share.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "share", "Share.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const S = new Function(src + "\nreturn { reachable, viaOf, nextVia, move, size, fileIcon, what, total, busy, percent, prompts, RECEIVING };")();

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

const ipad = { id: "ipad", via: ["airdrop", "localsend"], prefer: "" };
const phone = { id: "phone", via: ["airdrop", "localsend"], prefer: "airdrop" };

test("a stranger uses the preference order: same network first", () => {
  eq(S.viaOf(ipad, {}, {}), "localsend");
});

test("the last used network wins over the order, a pick wins over both", () => {
  eq(S.viaOf(phone, {}, {}), "airdrop");
  eq(S.viaOf(phone, { phone: "localsend" }, {}), "localsend");
});

test("a network that is off is never used", () => {
  eq(S.viaOf(phone, { phone: "airdrop" }, { airdrop: "off" }), "localsend");
  eq(S.viaOf({ id: "mac", via: ["airdrop"] }, {}, { airdrop: "off" }), "");
  eq(S.reachable(ipad, { localsend: "off" }), ["airdrop"]);
});

test("tab cycles the reachable networks", () => {
  eq(S.nextVia(ipad, {}, {}), "airdrop");
  eq(S.nextVia(ipad, { ipad: "airdrop" }, {}), "localsend");
  eq(S.nextVia({ id: "x", via: [] }, {}, {}), "");
});

const own = ["a", "b", "c"], near = ["d", "e", "f", "g", "h"];

test("left and right walk every tile and stop at the ends", () => {
  eq(S.move(own, near, "c", "right"), "d");
  eq(S.move(own, near, "d", "left"), "c");
  eq(S.move(own, near, "a", "left"), "a");
  eq(S.move(own, near, "h", "right"), "h");
});

test("up and down keep the column, clamped to a short row", () => {
  eq(S.move(own, near, "b", "down"), "e");
  eq(S.move(own, near, "g", "down"), "h");   // column 3, the last row has one tile
  eq(S.move(own, near, "h", "up"), "d");
  eq(S.move(own, near, "g", "up"), "c");     // only three of your devices
  eq(S.move(own, near, "a", "up"), "a");
  eq(S.move(own, near, "h", "down"), "h");
});

test("movement survives a missing selection or an empty row", () => {
  eq(S.move(own, near, "gone", "right"), "a");
  eq(S.move([], near, "d", "down"), "h");
  eq(S.move([], [], "", "right"), "");
});

test("sizes and file kinds", () => {
  eq([S.size(0), S.size(512), S.size(4000), S.size(24600000), S.size(2.5e9)], ["", "512 B", "4 KB", "24.6 MB", "2.5 GB"]);
  eq([S.fileIcon("a.HEIC")[0], S.fileIcon("a.tar.gz")[0], S.fileIcon("a.pdf")[0], S.fileIcon("README")[0]],
    ["image", "file-zip", "file-pdf", "file"]);
});

test("what is being sent, in words", () => {
  eq(S.what({ kind: "files", items: [{ name: "a.jpg" }, { name: "b.png" }] }), "2 photos");
  eq(S.what({ kind: "files", items: [{ name: "a.jpg" }, { name: "b.pdf" }] }), "2 files");
  eq(S.what({ kind: "files", items: [{ name: "b.pdf" }] }), "1 file");
  eq(S.what({ kind: "link", text: "https://example.org" }), "link");
  eq(S.what(null), "");
  eq(S.total({ items: [{ size: 1 }, { size: 2 }, {}] }), 3);
});

test("networks offering the same fix share one prompt", () => {
  const got = S.prompts({ airdrop: "turn on Wi-Fi", localsend: "turn on Wi-Fi", quickshare: "turn on Bluetooth" });
  eq(got.map(p => [p.label, p.nets, p.note]), [
    ["turn on Wi-Fi", ["localsend", "airdrop"], "for LocalSend, AirDrop"],
    ["turn on Bluetooth", ["quickshare"], "for Quick Share"],
  ]);
  eq(S.prompts({ airdrop: "switch to channel 149 for AirDrop" })[0].note, "");
  eq(S.prompts({}), []);
});

test("a queued send is still busy", () => {
  eq(S.busy({ a: { st: "queued" }, b: { st: "done" } }), ["a"]);
});

test("only unfinished sends count as busy; waiting is 0 percent", () => {
  const st = { a: { st: "sending", p: 60 }, b: { st: "waiting" }, c: { st: "done", p: 100 }, d: { st: "failed", p: 100 } };
  eq(S.busy(st), ["a", "b"]);
  eq(S.percent(st), 30);
  eq(S.percent({}), 0);
});

module.exports = { passed, failed, results };
if (require.main === module) {
  failures.forEach(f => console.log(f));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed === 0 ? 0 : 1);
}
