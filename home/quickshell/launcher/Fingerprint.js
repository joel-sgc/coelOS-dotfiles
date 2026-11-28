.pragma library

// Parsing for the fprintd command line tools, kept free of Quickshell objects so
// it can be tested: tests/quickshell/fingerprint.test.js. Used by
// FingerprintModal.qml.

// fprintd's own finger names, left hand first, thumb to little finger.
var FINGERS = ["left", "right"].reduce(function (all, hand) {
  return all.concat(["thumb", "index", "middle", "ring", "little"].map(function (digit) {
    var id = hand + "-" + (digit === "thumb" ? "thumb" : digit + "-finger");
    return { id: id, hand: hand, label: digit };
  }));
}, []);

function nameOf(id) {
  for (var i = 0; i < FINGERS.length; i++)
    if (FINGERS[i].id === id) return FINGERS[i].hand + " " + FINGERS[i].label;
  return id;
}

// `fprintd-list USER` (stdout and stderr together).
//   -> { ok, enrolled: [finger ids], device: sensor name or "" }
// ok is false when the output is neither a finger list nor "no fingers".
function parseList(text) {
  var enrolled = [], device = "", none = false;
  String(text || "").split("\n").forEach(function (line) {
    var f = /^\s*-\s*#\d+:\s*(\S+)/.exec(line);
    if (f) { enrolled.push(f[1]); return; }
    var d = /^Fingerprints for user \S+ on (.+?)(?: \((?:press|swipe)\))?:\s*$/.exec(line);
    if (d) { device = d[1]; return; }
    var n = /has no fingers enrolled for (.+?)\.?\s*$/.exec(line);
    if (n) { none = true; device = n[1]; }
  });
  return { ok: none || enrolled.length > 0, enrolled: enrolled, device: device };
}

// `busctl get-property ... num-enroll-stages` prints "i 13"; -1 or junk -> 0
// (unknown).
function parseStages(text) {
  var m = /^i\s+(\d+)\s*$/.exec(String(text || "").trim());
  return m ? parseInt(m[1], 10) : 0;
}

// One line of `fprintd-enroll` output -> the result name, or "" for other lines.
function parseResult(line) {
  var m = /Enroll result:\s*(enroll-[a-z-]+)/.exec(String(line || ""));
  return m ? m[1] : "";
}

// What a result means: kind is "stage" (a good scan), "retry" (scan again),
// "done" or "fail".
var RESULTS = {
  "enroll-stage-passed": { kind: "stage", text: "got it · lift and touch again" },
  "enroll-retry-scan": { kind: "retry", text: "not read · try again" },
  "enroll-swipe-too-short": { kind: "retry", text: "too short · try again" },
  "enroll-finger-not-centered": { kind: "retry", text: "center your finger and try again" },
  "enroll-remove-and-retry": { kind: "retry", text: "lift your finger and try again" },
  "enroll-completed": { kind: "done", text: "enrolled" },
  "enroll-duplicate": { kind: "fail", text: "this finger is already enrolled" },
  "enroll-data-full": { kind: "fail", text: "the sensor is full · remove a fingerprint first" },
  "enroll-disconnected": { kind: "fail", text: "the sensor disconnected" },
  "enroll-failed": { kind: "fail", text: "enrollment failed" },
  "enroll-unknown-error": { kind: "fail", text: "the sensor reported an error" }
};
function describe(result) {
  return RESULTS[result] || { kind: "fail", text: result || "enrollment failed" };
}

// A readable reason from the tools' error output.
function errorText(output) {
  var s = String(output || "");
  if (/AlreadyInUse|already claimed/i.test(s)) return "the sensor is in use by another prompt";
  if (/PermissionDenied|Not Authorized/i.test(s)) return "not authorized";
  if (/Timeout was reached|NoReply/i.test(s)) return "timed out waiting for the password";
  if (/NoSuchDevice|No devices available/i.test(s)) return "no fingerprint sensor found";
  var lines = s.split("\n").map(function (l) { return l.trim(); }).filter(function (l) { return /fail|error|impossible/i.test(l); });
  return lines.length ? lines[lines.length - 1] : "fprintd stopped unexpectedly";
}
