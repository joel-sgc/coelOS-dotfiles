// Tests for home/quickshell/launcher/Fingerprint.js:  python3 tests/run.py fingerprint
// (or directly: node tests/quickshell/fingerprint.test.js). Fingerprint.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "launcher", "Fingerprint.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const F = new Function(src + "\nreturn { FINGERS, nameOf, parseList, parseStages, parseResult, describe, errorText };")();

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

test("ten fingers with fprintd's names, left hand first", () => {
  eq(F.FINGERS.map(f => f.id), [
    "left-thumb", "left-index-finger", "left-middle-finger", "left-ring-finger", "left-little-finger",
    "right-thumb", "right-index-finger", "right-middle-finger", "right-ring-finger", "right-little-finger",
  ]);
  eq(F.nameOf("right-index-finger"), "right index");
  eq(F.nameOf("something-else"), "something-else");
});

test("parseList reads enrolled fingers and the sensor name", () => {
  const out = "found 1 devices\nDevice at /net/reactivated/Fprint/Device/0\n" +
    "Using device /net/reactivated/Fprint/Device/0\n" +
    "Fingerprints for user someone on Goodix MOC Fingerprint Sensor (press):\n - #0: right-index-finger\n - #1: left-thumb\n";
  eq(F.parseList(out), { ok: true, enrolled: ["right-index-finger", "left-thumb"], device: "Goodix MOC Fingerprint Sensor" });
});

test("parseList accepts a user with nothing enrolled", () => {
  eq(F.parseList("found 1 devices\nUser someone has no fingers enrolled for Goodix MOC Fingerprint Sensor.\n"),
    { ok: true, enrolled: [], device: "Goodix MOC Fingerprint Sensor" });
});

test("parseList rejects output without a list", () => {
  eq(F.parseList("No devices available\n").ok, false);
  eq(F.parseList("").ok, false);
});

test("parseStages", () => {
  eq([F.parseStages("i 13\n"), F.parseStages("i -1"), F.parseStages("")], [13, 0, 0]);
});

test("parseResult picks out result lines only", () => {
  eq(F.parseResult("Enroll result: enroll-stage-passed"), "enroll-stage-passed");
  eq(F.parseResult("Enrolling right-index-finger finger."), "");
});

test("describe sorts results into stage, retry, done and fail", () => {
  eq(["enroll-stage-passed", "enroll-retry-scan", "enroll-completed", "enroll-duplicate", "enroll-new-thing"]
    .map(r => F.describe(r).kind), ["stage", "retry", "done", "fail", "fail"]);
});

test("errorText names the common failures", () => {
  eq(F.errorText("failed to claim device: GDBus.Error:net.reactivated.Fprint.Error.AlreadyInUse: Device was already claimed"),
    "the sensor is in use by another prompt");
  eq(F.errorText("EnrollStart failed: GDBus.Error:net.reactivated.Fprint.Error.PermissionDenied: Not Authorized"), "not authorized");
  eq(F.errorText("failed to delete fingerprints: GDBus.Error:net.reactivated.Fprint.Error.PermissionDenied: Not Authorized: net.reactivated.fprint.device.enroll"), "not authorized");
  eq(F.errorText("EnrollStart failed: Timeout was reached"), "timed out waiting for the password");
  eq(F.errorText("No devices available"), "no fingerprint sensor found");
  eq(F.errorText("Using device x\nEnrollStop failed: boom\n"), "EnrollStop failed: boom");
  eq(F.errorText(""), "fprintd stopped unexpectedly");
});

module.exports = { passed, failed, results };
if (require.main === module) {
  failures.forEach(f => console.log(f));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed === 0 ? 0 : 1);
}
