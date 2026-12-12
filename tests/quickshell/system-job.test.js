// Tests for home/quickshell/island/Job.js:  python3 tests/run.py system-job-view
// (or directly: node tests/quickshell/system-job.test.js). Job.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "island", "Job.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const J = new Function(src + "\nreturn { seconds, when, deltaShort, counts, diffRows, shortVersion, chip, glance, errorWhere, errorText, previewRows, logTint };")();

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
const diff = { updated: [{ name: "linux", from: "1", to: "2" }], added: [{ name: "nvd", from: "", to: "0.2" }], removed: [] };

test("durations, dates and deltas", () => {
  eq([J.seconds(9), J.seconds(291)], ["9s", "4m 51s"]);
  const now = new Date(2026, 10, 28, 23, 0);
  eq(["2026-11-28 22:11:00", "2026-11-27 09:00:00", "2026-11-24 22:10:00", "2026-11-19 10:00:00"].map(d => J.when(d, now)),
    ["today 22:11", "yesterday 09:00", "tue 22:10", "nov 19"]);
  eq([J.deltaShort([4, 1, 1]), J.deltaShort([0, 0, 0]), J.deltaShort(null)], ["4↑ 1+ 1−", "no changes", ""]);
  eq(J.counts(diff), "1 updated · 1 added");
  eq(J.diffRows(diff).map(r => r.sym + r.name), ["↑linux", "+nvd"]);
  eq(J.shortVersion("2.4.19 x2, 2.4.19-dev"), "2.4.19");
});

test("the chip follows the phase", () => {
  const base = { kind: "rebuild", phase: "evaluate", pct: null, detail: "", queue: [] };
  eq([J.chip(base).glyph, J.chip(base).meta], ["spin", "evaluating"]);
  const building = J.chip(Object.assign({}, base, { phase: "build", pct: 37, detail: "142/380", queue: ["purge"] }));
  eq([building.glyph, building.pct, building.meta], ["ring", 37, "142/380 · +1"]);
  eq(J.chip(Object.assign({}, base, { phase: "switch" })).label, "switching");
  eq(J.chip(Object.assign({}, base, { kind: "switch", arg: 411 })).label, "switch → 411");
  eq(J.chip(Object.assign({}, base, { kind: "purge", pct: 33, detail: "2.1 GB" })).tint, "or");
});

test("the finishing glance; a reboot line holds it longer", () => {
  const s = { kind: "rebuild", status: "done", result: { generation: 413, duration: "4m 51s", diff: diff, reboot: "" } };
  eq([J.glance(s).title, J.glance(s).meta, J.glance(s).ms], ["Rebuilt", "· gen 413 · 1 updated · 4m 51s", 4000]);
  s.result.reboot = "6.18.44";
  eq([J.glance(s).reboot, J.glance(s).ms, J.glance(s).tint], ["reboot for kernel 6.18.44", 8000, "ye"]);
  eq(J.glance({ kind: "purge", status: "done", result: { freedText: "6.4 GB", kept: 5, duration: "1m" } }).title, "Freed 6.4 GB");
  eq(J.glance({ kind: "switch", status: "done", result: { generation: 411, previous: 413 } }).title, "On generation 411");
  eq(J.glance({ kind: "update", status: "cancelled" }).title, "Update cancelled");
});

test("errors name where they happened", () => {
  const e = { type: "eval", file: "home/q.nix", line: 42, col: 7, message: "undefined" };
  eq(J.errorWhere(e), "home/q.nix:42");
  eq(J.errorText(e), "error: undefined\nat home/q.nix:42:7");
  eq(J.errorWhere({ type: "build", drv: "qs-1", message: "m", logTail: [] }), "qs-1");
});

test("the purge preview strikes what the estimate deletes", () => {
  const gens = [9, 8, 7, 6, 5].map(n => ({ generation: n }));
  const p = J.previewRows(gens, [6, 5], 3);
  eq(p.rows.map(r => r.gone), [false, false, false]);
  eq(p.more, "+ 2 older, all deleted");
  eq(J.previewRows(gens, [5], 3).more, "+ 2 older, 1 deleted");
});

test("log lines tint by what they report", () => {
  eq([
    J.logTint("error: attribute 'foo' missing"),
    J.logTint("linux-6.18.65> make[2]: *** FAILED"),
    J.logTint("warning: unknown setting"),
    J.logTint("$ nixos-rebuild switch --store-path /nix/store/x"),
    J.logTint("copying path '/nix/store/x' from 'https://cache.nixos.org'"),
    J.logTint("building '/nix/store/x.drv'"),
    J.logTint("these 2 derivations will be built:"),
    J.logTint("1234 store paths deleted, freeing 2.1 GiB"),
    J.logTint("freed 512 MB by hard-linking 40 files"),
    J.logTint("restarting the following units: polkit.service"),
    J.logTint("activating the configuration..."),
    J.logTint("linux-6.18.65> checking for module symbol versions... done"),
  ], ["err", "err", "ye", "pu", "cy", "fg", "fg", "gr", "gr", "bl", "bl", "mu"]);
});

module.exports = { passed, failed, results };
if (require.main === module) {
  failures.forEach(f => console.log(f));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed === 0 ? 0 : 1);
}
