.pragma library

// Text and layout decisions for system jobs (coel-job's state.json), kept free
// of Quickshell objects so tests/quickshell/system-job.test.js can run them.
// Used by services/SystemJob.qml's consumers: the island source and card, and
// the launcher's generations category.

var DAYS = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
var MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

function pad(n) { return (n < 10 ? "0" : "") + n; }

function seconds(s) {
  s = Math.max(0, Math.floor(s));
  return s < 60 ? s + "s" : Math.floor(s / 60) + "m " + pad(s % 60) + "s";
}

// "2026-11-28 22:11:00" -> "today 22:11" / "tue 22:10" / "nov 19"
function when(date, now) {
  var m = /^(\d+)-(\d+)-(\d+)[ T](\d+):(\d+)/.exec(date || "");
  if (!m) return date || "";
  var d = new Date(+m[1], m[2] - 1, +m[3]);
  var today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  var ago = Math.round((today - d) / 86400000);
  var time = pad(+m[4]) + ":" + m[5];
  if (ago === 0) return "today " + time;
  if (ago === 1) return "yesterday " + time;
  if (ago > 1 && ago < 7) return DAYS[d.getDay()] + " " + time;
  return MONTHS[d.getMonth()] + " " + d.getDate();
}

// [4, 1, 1] -> "4↑ 1+ 1−"
function deltaShort(delta) {
  if (!delta) return "";
  var out = [];
  if (delta[0]) out.push(delta[0] + "↑");
  if (delta[1]) out.push(delta[1] + "+");
  if (delta[2]) out.push(delta[2] + "−");
  return out.join(" ") || "no changes";
}

function counts(diff) {
  if (!diff) return "";
  var out = [];
  if (diff.updated.length) out.push(diff.updated.length + " updated");
  if (diff.added.length) out.push(diff.added.length + " added");
  if (diff.removed.length) out.push(diff.removed.length + " removed");
  return out.join(" · ") || "no package changes";
}

// One flat list, updates first, for the card's "what changed".
function diffRows(diff) {
  if (!diff) return [];
  var row = function (sym) { return function (d) { return { sym: sym, name: d.name, from: d.from, to: d.to }; }; };
  return diff.updated.map(row("↑")).concat(diff.added.map(row("+")), diff.removed.map(row("−")));
}

// Long version lists ("2.4.19, 2.4.19-dev x2, ...") become their first entry.
function shortVersion(v) {
  var first = String(v || "").split(",")[0].replace(/ x\d+$/, "");
  return first.length > 18 ? first.slice(0, 17) + "…" : first;
}

function verb(kind) {
  return { rebuild: "Rebuild", update: "Update", purge: "Purge", "switch": "Switch", boot: "Boot change" }[kind] || "Job";
}

// What the docked chip says while a job runs: {glyph, tint, label, meta, valuePct}
// glyph: spin | ring | bolt. tint names a colour in Parts.C.
function chip(s) {
  var queued = s.queue && s.queue.length ? " · +" + s.queue.length : "";
  var out = { glyph: "spin", tint: "bl", label: s.kind, meta: "", pct: 0 };
  if (s.kind === "switch") { out.tint = "pu"; out.label = "switch → " + s.arg; }
  else if (s.kind === "boot") { out.tint = "pu"; out.label = "boot " + s.arg + " next"; }
  else if (s.kind === "purge") {
    out.tint = "or";
    out.meta = s.detail || "";
    if (s.pct !== null && s.pct !== undefined) { out.glyph = "ring"; out.pct = s.pct; }
  } else if (s.phase === "switch") { out.glyph = "bolt"; out.label = "switching"; }
  else if (s.phase === "inputs") out.meta = "inputs";
  else if (s.pct !== null && s.pct !== undefined) { out.glyph = "ring"; out.pct = s.pct; out.meta = s.detail; }
  else out.meta = "evaluating";
  out.meta += queued;
  return out;
}

// The line a finished job floats under the bar: {icon, tint, title, meta, reboot, ms}
function glance(s) {
  var r = s.result || {};
  if (s.status === "cancelled")
    return { icon: "x", tint: "mu", title: verb(s.kind) + " cancelled", meta: "", reboot: "", ms: 3000 };
  var out = { icon: "check-circle", tint: "gr", title: "", meta: "", reboot: "", ms: 4000 };
  if (s.kind === "purge") {
    out.icon = "broom"; out.title = "Freed " + r.freedText;
    out.meta = "· kept " + r.kept + " generations · " + r.duration;
  } else if (s.kind === "switch" || s.kind === "boot") {
    out.icon = "arrow-u-up-left"; out.tint = "pu";
    out.title = s.kind === "boot" ? "Generation " + r.generation + " boots next" : "On generation " + r.generation;
    out.meta = "· was " + r.previous;
  } else {
    var n = r.diff ? r.diff.updated.length : 0;
    out.title = s.kind === "update" ? "Updated" : "Rebuilt";
    out.meta = "· gen " + r.generation + " · " + n + " updated · " + r.duration;
  }
  if (r.reboot && s.kind !== "boot") {
    out.tint = "ye"; out.ms = 8000;
    out.reboot = r.reboot === "systemd" ? "reboot for the new systemd" : "reboot for kernel " + r.reboot;
  }
  return out;
}

// Where a failure happened, for the interrupt row.
function errorWhere(e) {
  if (!e) return "";
  if (e.type === "eval") return e.file + ":" + e.line;
  if (e.type === "build") return e.drv;
  var m = e.message || "";
  return m.length > 60 ? m.slice(0, 59) + "…" : m;
}

// Plain text of an error, for the clipboard.
function errorText(e) {
  if (!e) return "";
  if (e.type === "eval") return "error: " + e.message + "\nat " + e.file + ":" + e.line + ":" + e.col;
  if (e.type === "build") return e.drv + ": " + e.message + "\n" + e.logTail.join("\n");
  return e.message;
}

// Generations the purge preview shows: the newest `show`, each flagged `gone`
// when it is in the estimate's delete list.
function previewRows(gens, deleted, show) {
  var gone = {};
  (deleted || []).forEach(function (n) { gone[n] = true; });
  var rows = gens.slice(0, show).map(function (g) { return Object.assign({}, g, { gone: !!gone[g.generation] }); });
  var hidden = gens.slice(show);
  var hiddenGone = hidden.filter(function (g) { return gone[g.generation]; }).length;
  var more = "";
  if (hidden.length)
    more = "+ " + hidden.length + " older, " + (hiddenGone === hidden.length ? "all deleted" : hiddenGone + " deleted");
  return { rows: rows, more: more };
}

var KIND_TINT = { rebuild: "bl", update: "cy", "switch": "pu", boot: "pu", terminal: "mu" };

// A log line's colour, by Parts.C key. One classification, first match wins:
// problems first, then the command that's running, then what kind of work
// it's reporting, then everything else stays muted.
function logTint(line) {
  if (/error|failed/i.test(line)) return "err";
  if (/warning/i.test(line)) return "ye";
  if (/^\$ /.test(line)) return "pu";
  if (/^(copying|fetching|downloading|unpacking)/.test(line)) return "cy";
  if (/^(building|these)/.test(line)) return "fg";
  if (/freed|optimising store|deleting unused links|store paths deleted|hard.?linking/i.test(line)) return "gr";
  if (/activating the configuration|setting up \/etc|the following .*units/i.test(line)) return "bl";
  return "mu";
}
