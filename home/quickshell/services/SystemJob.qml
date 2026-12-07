pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The shell's side of coel-job (modules/system-job): reads the state file the
// root job writes, runs the `coel-job` client for requests, and fetches what the
// card and the launcher show. The island draws it (SystemJobSource/-Card).
//
// The job lives in coel-job.service, so a shell restart mid-job just reads the
// file again. The first read only syncs (`primed`): restarts must not replay a
// finished job's glance or a failure.
Singleton {
  id: root

  // COEL_JOB_DIR matches coel_job.py's override (testing against a fake job).
  readonly property string dir: Quickshell.env("COEL_JOB_DIR") || "/var/lib/coel-job"
  readonly property string logPath: dir + "/log"

  property var state: null
  property bool primed: false
  property bool mock: false
  readonly property bool running: !!state && state.status === "running"
  readonly property bool authorizing: client.running
  signal ended(var state)
  signal denied()

  function ingest(s) {
    if (mock) return;
    if (s && s.status === "running" && s.id === interruptedId) return;
    const prev = state;
    state = s;
    if (primed && s && s.status !== "running" && (!prev || prev.id !== s.id || prev.status === "running")) {
      estimates = ({});
      diffs = ({});
      refreshGenerations();
      ended(s);
    }
    primed = true;
  }

  FileView {
    id: stateFile
    path: root.dir + "/state.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { try { root.ingest(JSON.parse(text())); } catch (e) {} }
    onLoadFailed: root.primed = true   // no job has ever run
  }
  // The watch misses replace-by-rename on some updates; poll as well.
  Timer {
    interval: root.running || root.authorizing ? 500 : 5000
    repeat: true
    running: !root.mock
    onTriggered: stateFile.reload()
  }

  // A state that says "running" with no unit behind it (power loss, kill -9).
  property real interruptedId: 0
  property int deadChecks: 0
  Timer {
    interval: 3000
    repeat: true
    running: root.running && !root.mock
    onRunningChanged: root.deadChecks = 0
    onTriggered: alive.running = true
  }
  Process {
    id: alive
    command: ["systemctl", "is-active", "--quiet", "coel-job.service"]
    onExited: (code) => {
      if (code === 0 || !root.running) { root.deadChecks = 0; return; }
      if (++root.deadChecks < 2) return;
      const s = Object.assign({}, root.state, { status: "failed", cancellable: false, building: [],
        error: { type: "other", title: "Job interrupted", message: "coel-job.service stopped without a result" } });
      root.interruptedId = s.id;
      root.ingest(s);
    }
  }

  // ---- requests ----
  property var pending: []   // argv being authorized
  Process {
    id: client
    stderr: SplitParser { onRead: data => console.log("coel-job: " + data) }
    onExited: (code) => {
      if (code === 127) root.denied();   // 126: dialog dismissed, nothing to say
      stateFile.reload();
    }
  }
  // ["rebuild"], ["update"], ["switch", n], ["boot", n], ["purge", keep, "--optimise"]
  function start(args) {
    if (client.running) return false;
    pending = args.map(String);
    client.command = ["coel-job"].concat(pending);
    client.running = true;
    return true;
  }
  function cancel() { Quickshell.execDetached(["coel-job", "cancel"]); }
  function drop() { Quickshell.execDetached(["coel-job", "drop"]); }

  // ---- what to do about a result ----
  function retry() {
    if (!state) return;
    const k = state.kind;
    if (k === "switch" || k === "boot") start([k, state.arg]);
    else if (k === "purge") showCard("purge");   // never without a fresh preview
    else start([k]);
  }
  function openError() {
    const e = state && state.error;
    if (!e || e.type !== "eval") return;
    // VS Code where the host has it, else micro in a terminal.
    Quickshell.execDetached(["sh", "-c",
      "command -v code >/dev/null && exec code -g \"$1:$2:$3\"; exec ghostty -e micro -parsecursor true \"$1:$2:$3\"",
      "open", state.flake + "/" + e.file, String(e.line), String(e.col)]);
  }
  // super+A with the card in view; the delay lets it finish opening first.
  function explain() { explainDelay.restart(); }
  Timer { id: explainDelay; interval: 600; onTriggered: Quickshell.execDetached(["coel-ask-screen"]) }
  // Ghostty swallows a bare "+..." argument even after -e, so no `-n +1`.
  function openLog() { Quickshell.execDetached(["ghostty", "--class=com.coelos.floating", "-e", "tail", "--lines=+1", "-F", logPath]); }

  // ---- generations ----
  property var generations: []
  Process {
    id: genProc
    command: ["coel-job", "generations"]
    stdout: StdioCollector { onStreamFinished: { try { root.generations = JSON.parse(text); } catch (e) {} } }
  }
  function refreshGenerations() { if (!mock) genProc.running = true; }
  readonly property var current: generations.find(g => g.current) || null

  // ---- purge preview ----
  property int keep: 5
  property bool optimise: false
  property var estimates: ({})   // keep -> `coel-job estimate`
  readonly property var estimate: estimates[keep] || null
  property bool wantEstimate: false
  onKeepChanged: if (wantEstimate) estimateDelay.restart()
  Timer { id: estimateDelay; interval: 250; onTriggered: root.refreshEstimate() }
  Process {
    id: estProc
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          const e = JSON.parse(text), all = Object.assign({}, root.estimates);
          all[e.keep] = e;
          root.estimates = all;
        } catch (err) {}
      }
    }
    onExited: if (root.wantEstimate && !root.estimate && estProc.forKeep !== root.keep) root.refreshEstimate()
    property int forKeep: 0
  }
  function refreshEstimate() {
    wantEstimate = true;
    if (mock || estimate || estProc.running) return;
    estProc.forKeep = keep;
    estProc.command = ["coel-job", "estimate", String(keep)];
    estProc.running = true;
  }

  // ---- diff against the running generation ----
  property var diffs: ({})   // generation -> `coel-job diff`
  property int wantDiff: 0
  Process {
    id: diffProc
    property int forGen: 0
    stdout: StdioCollector {
      onStreamFinished: {
        const all = Object.assign({}, root.diffs);
        try { all[diffProc.forGen] = JSON.parse(text); }
        catch (e) { all[diffProc.forGen] = { error: "diff failed" }; }
        root.diffs = all;
      }
    }
    onExited: Qt.callLater(root.nextDiff)
  }
  function loadDiff(n) { wantDiff = n; nextDiff(); }
  function nextDiff() {
    if (mock || !wantDiff || diffs[wantDiff] || diffProc.running) return;
    diffProc.forGen = wantDiff;
    diffProc.command = ["coel-job", "diff", String(wantDiff)];
    diffProc.running = true;
  }

  // ---- the card (SystemJobSource shows it) ----
  property string tab: "job"   // job | purge | log | diff
  signal cardRequested()
  signal generationsRequested()   // Launcher.qml opens that category
  function showCard(which) {
    tab = which;
    cardRequested();
  }

  // ---- mock (UI testing): quickshell ipc call island demo job-<what> ----
  function demo(what) {
    if (what === "live") { mock = false; state = null; primed = false; generations = []; estimates = ({}); diffs = ({}); stateFile.reload(); refreshGenerations(); return; }
    mock = true;
    primed = true;
    const phases = (list) => list.map(p => ({ name: p[0], state: p[1], meta: p[2] || "" }));
    const base = { id: Date.now(), kind: "rebuild", arg: null, status: "running", phase: "build", pct: 37,
      detail: "142/380", cancellable: true, started: Date.now() / 1000 - 161, ended: null, queue: [], flake: Quickshell.env("HOME") + "/.nixos",
      building: [{ name: "linux", version: "6.18.44", seconds: 192 }, { name: "quickshell", version: "0.2.1", seconds: 41 }],
      phases: phases([["authorize", "done", "14:02"], ["evaluate", "done", "14s"], ["build", "run", "142 / 380 derivations"],
                      ["download", "run", "37 / 96 paths · 312 MB / 840 MB"], ["switch", "wait"]]), result: null, error: null };
    const diff = { updated: [{ name: "linux", from: "6.18.40", to: "6.18.44" }, { name: "quickshell", from: "0.2.0", to: "0.2.1" }],
      added: [{ name: "gpu-screen-recorder-gtk", from: "", to: "5.3.2" }], removed: [{ name: "wayfreeze", from: "0-unstable", to: "" }], disk: "+210.0MiB" };
    generations = [413, 412, 411, 410, 409, 408, 407, 406, 405].map((n, i) => ({ generation: n, date: "2026-11-" + (28 - i) + " 14:07:00",
      kernel: i ? "6.18.40" : "6.18.44", current: i === 0, booted: i === 1, kind: ["rebuild", "update", "rebuild", "terminal"][i % 4], delta: [i + 1, 0, 0], disk: "+1.1MiB" }));
    estimates = { 5: { keep: 5, delete: [408, 407, 406, 405], bytes: 6.4e9, text: "6.4 GB", store: 41.2e9 } };
    keep = 5;
    if (what === "build") state = base;
    else if (what === "queued") state = Object.assign(base, { queue: ["purge · keep 5"] });
    else if (what === "purge") state = Object.assign(base, { kind: "purge", arg: 5, phase: "collect", pct: 33, detail: "2.1 GB", cancellable: false, building: [],
      phases: phases([["authorize", "done", "16:20"], ["generations", "done", "21 deleted"], ["collect", "run", "2.1 GB / ~6.4 GB freed"], ["boot menu", "wait"], ["optimise", "wait"]]) });
    else if (what === "done" || what === "fail" || what === "evalfail") {
      const s = what === "done"
        ? Object.assign(base, { status: "done", building: [], result: { generation: 413, duration: "4m 51s", diff: diff, units: ["pipewire.service", "xdg-desktop-portal-hyprland.service"], reboot: "6.18.44", inputs: null } })
        : Object.assign(base, { status: "failed", building: [], error: what === "fail"
          ? { type: "build", title: "Build failed", drv: "quickshell-0.2.1", exit: 2, message: "builder exited with code 2", built: "217 / 380 built", unchanged: true, generation: 412,
              logTail: ["[ 88%] Building CXX object src/wayland/…", "ipc.cpp:212:18: error: no member named 'workspacev2'", "make[2]: *** [ipc.cpp.o] Error 1"], highlight: 1 }
          : { type: "eval", title: "Evaluation failed", message: "undefined variable 'quickshel'", file: "home/quickshell.nix", line: 42, col: 7, frames: 14, unchanged: true, generation: 412,
              excerpt: [{ n: 41, text: "  home.packages = [", hit: false }, { n: 42, text: "    quickshel", hit: true }, { n: 43, text: "    pkgs.hyprpicker", hit: false }] } });
      state = s;
      ended(s);
    }
  }

  Component.onCompleted: refreshGenerations()
}
