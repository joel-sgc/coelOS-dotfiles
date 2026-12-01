// Tests for home/quickshell/launcher/Actions.js:  python3 tests/run.py launcher-actions
// (or directly: node tests/quickshell/launcher-actions.test.js). Actions.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "launcher", "Actions.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const A = new Function(src + "\nreturn { verb, program, appProgram, aliases };")();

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

test("each kind of row says what Enter does", () => {
  const cases = [
    [{ share: "clipboard" }, "share"], [{ share: "", shareDevice: "x" }, "share"], [{ shareToggle: "airdrop" }, "toggle"], [{ shareToggle: "quickshare", shareFix: "turn on Bluetooth" }, "run"],
    [{ id: "dnd" }, "toggle"], [{ clipboardLine: "1\ta" }, "copy"], [{ emojiChar: "x" }, "copy"], [{ calc: {} }, "copy"],
    [{ sshHost: "h" }, "ssh"], [{ genNumber: 3 }, "switch"], [{ modeSet: "auto" }, "switch"], [{ cat: "applications" }, "open"],
    [{ shortcut: true, command: ["zen"] }, "open"], [{ id: "jobPurge" }, "open"], [{ cat: "search" }, "web"], [{ fill: true }, "try"],
    [{ id: "jobRebuild" }, "run"], [{ command: ["hyprpicker"] }, "run"], [null, "run"],
  ];
  for (const [it, want] of cases) eq(A.verb(it), want, JSON.stringify(it));
});

test("a command's program ignores its path and a wrapping terminal", () => {
  eq(A.program(["/nix/store/x/bin/ghostty", "--gtk-single-instance"]), "ghostty");
  eq(A.program(["ghostty", "-e", "micro"]), "micro");
  eq(A.program(["ghostty", "--class=info", "-e", "bash"]), "ghostty");
  eq(A.program(null), "");
  eq(A.appProgram({ argv: ["htop"], terminal: true }), "htop");
});

test("shortcuts an app covers become its aliases; others stay", () => {
  const shortcuts = [
    { label: "Terminal", command: ["ghostty"] }, { label: "Editor", command: ["ghostty", "-e", "micro"] },
    { label: "Browser", command: ["zen"] },
  ];
  const apps = [{ argv: ["/s/bin/ghostty"] }, { argv: ["ghostty", "-e", "micro"] }];
  eq(A.aliases(shortcuts, apps), { ghostty: ["Terminal"], micro: ["Editor"] });
});

if (require.main === module) {
  console.log(failures.join("\n"));
  console.log(`${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}
module.exports = { passed, failed, results };
