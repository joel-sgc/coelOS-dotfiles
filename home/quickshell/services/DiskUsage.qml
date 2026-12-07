pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import "../du/Du.js" as D

// The disk usage modal's state (du/DiskModal.qml) and its side of coel-du
// (modules/disk-usage): one helper process, JSON lines both ways. A scan runs in
// the helper, so closing the modal leaves it going (the pill shows it:
// island/sources/DiskSource.qml). Nothing here touches files itself.
Singleton {
  id: root

  property bool open: false
  property bool picking: false        // the file chooser is up: get out of its way
  property bool missing: false        // coel-du isn't installed (needs a rebuild)
  property string phase: "pick"       // pick | scan | browse
  property string tab: "browse"       // browse | cleanup

  property var targets: []
  property var recent: []
  property var lastScan: null
  property string home: Quickshell.env("HOME")
  property int pick: 0

  property bool custom: false         // the folder field
  property string customText: ""
  property var completion: null
  property int completionIndex: 0

  property bool scanning: false
  property string scanPath: ""
  property bool rescanning: false
  property var progress: null
  property bool unseen: false         // finished while closed: open on the result

  property var summary: null          // { root, size, items, time, segments, disk }
  property string path: ""
  property var listing: null
  property string sel: ""
  property string sort: "size"
  property bool apparent: false
  property var marked: []
  property real freed: 0

  property string overlay: ""         // trash | delete | nix | info | clean
  property var acting: []             // the rows the overlay is about
  property string typed: ""
  property bool emptyAfter: true
  property bool removing: false
  property var info: null
  property var nix: null

  property var cleanRows: []
  property bool cleanLoading: false
  property var cleaned: ({})          // id -> bytes freed this session
  property int cleanSel: 0
  property var cleanAsk: null
  property string cleanBusy: ""
  property var pendingMarks: []       // names to mark once their folder is listed

  property var toast: null            // { icon, color, text }
  signal finished(var summary)        // a scan ended while the modal was closed

  readonly property var rows: listing ? listing.rows : []
  readonly property var current: rows.find(r => r.name === sel) || null
  readonly property var target: targets[pick] || null

  function say(icon, color, text, ms) {
    toast = { icon: icon, color: color, text: text };
    toastTimer.interval = ms || 2800;
    toastTimer.restart();
  }
  Timer { id: toastTimer; onTriggered: root.toast = null }

  // ---- the helper ----
  property var queued: []
  property bool up: false
  Process {
    id: helper
    command: ["sh", "-c", "command -v coel-du >/dev/null || exit 127; exec coel-du helper"]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: line => {
        let e;
        try { e = JSON.parse(line); } catch (err) { return; }
        root.handle(e);
      }
    }
    stderr: SplitParser { onRead: line => console.log("coel-du: " + line) }
    onStarted: {
      root.up = true;
      for (const q of root.queued) helper.write(q);
      root.queued = [];
    }
    onExited: (code) => {
      root.up = false;
      root.queued = [];
      root.missing = code === 127;
      if (root.scanning) { root.scanning = false; root.phase = "pick"; root.say("warning", "orange", "the scan stopped"); }
      root.removing = false;
      root.cleanBusy = "";
      root.cleanLoading = false;
      root.summary = null;
      root.listing = null;
      if (root.phase === "browse") root.phase = "pick";
    }
  }
  function send(req) {
    const line = JSON.stringify(req) + "\n";
    if (up) helper.write(line);
    else {
      queued = queued.concat([line]);
      missing = false;
      helper.running = true;
    }
  }

  function handle(e) {
    if (e.ev === "targets") {
      targets = e.targets;
      recent = e.recent;
      lastScan = e.last;
      home = e.home;
      if (pick > targets.length) pick = 0;
    } else if (e.ev === "complete") {
      if (e.typed !== customText) return;
      completion = e;
      completionIndex = 0;
    } else if (e.ev === "scanning") {
      scanning = true;
      scanPath = e.path;
      rescanning = e.rescan;
      progress = { size: 0, files: 0, current: "", total: e.total, seconds: 0 };
    } else if (e.ev === "progress") {
      if (scanning && e.path === scanPath) progress = e;
    } else if (e.ev === "scanfail") {
      const was = rescanning;
      scanning = false;
      rescanning = false;
      if (!was) phase = "pick";
      if (e.why === "denied") say("lock-key", "red", "not authorized");
      else if (e.why !== "cancelled") say("warning", "orange", D.tilde(e.path, home) + ": " + e.why, 4000);
    } else if (e.ev === "opened") {
      const was = e.rescan;
      summary = e;
      if (e.scanned) { scanning = false; rescanning = false; }
      if (was) { say("check-circle", "green", "rescanned " + D.tilde(e.scanned, home)); refresh(); }
      else {
        phase = "browse";
        tab = "browse";
        marked = [];
        listing = null;
        sel = "";
        go(e.root);
        if (e.scanned && !open) { unseen = true; finished(e); }
      }
    } else if (e.ev === "list") {
      if (e.path !== path) return;
      listing = e;
      if (pendingMarks.length) {
        marked = e.rows.filter(r => pendingMarks.indexOf(r.name) >= 0).map(r => r.name);
        if (marked.length) sel = marked[0];
        pendingMarks = [];
      }
      marked = marked.filter(n => e.rows.some(r => r.name === n));
      if (!e.rows.some(r => r.name === sel)) sel = e.rows.length ? e.rows[0].name : "";
    } else if (e.ev === "nolist") {
      if (e.path === path && summary && path !== summary.root) go(D.parentOf(path));
    } else if (e.ev === "info") {
      info = e;
    } else if (e.ev === "nix") {
      nix = e;
    } else if (e.ev === "removed") {
      removing = false;
      if (e.summary) summary = e.summary;
      marked = [];
      freed += e.freed;
      const what = e.paths.length === 1 ? D.baseName(e.paths[0]) : e.paths.length + " items";
      if (e.errors.length) say("warning", "orange", e.errors[0], 5000);
      else if (e.mode === "trash") say("trash", "orange", what + " → Trash · empty it to get " + D.fmt(e.moved) + " back", 3600);
      else say("check-circle", "green", "Deleted " + what + " · " + D.fmt(e.freed) + " freed", 3600);
      refresh();
    } else if (e.ev === "cleanup-start") {
      cleanRows = [];
      cleanLoading = true;
    } else if (e.ev === "cleanup-row") {
      cleanRows = cleanRows.concat([e.row]);
    } else if (e.ev === "cleanup-done") {
      cleanLoading = false;
      cleanSel = Math.min(cleanSel, Math.max(0, cleanRows.length - 1));
    } else if (e.ev === "cleaned") {
      cleanBusy = "";
      if (e.freed > 0) {
        const c = Object.assign({}, cleaned);
        c[e.id] = e.freed;
        cleaned = c;
        freed += e.freed;
      }
      if (e.error === "denied") say("lock-key", "red", "not authorized");
      else if (e.error) say("warning", "orange", e.error, 5000);
      else say("check-circle", "green", D.fmt(e.freed) + " back · r rescans the list");
    } else if (e.ev === "disk") {
      if (summary) summary = Object.assign({}, summary, { disk: e.disk });
    } else if (e.ev === "error") {
      removing = false;
      say("warning", "orange", e.message, 5000);
    }
  }

  // ---- opening and closing ----
  function openModal() {
    overlay = "";
    custom = false;
    send({ op: "targets" });
    if (scanning && !rescanning) phase = "scan";
    else if (unseen && summary) phase = "browse";
    else if (!scanning) phase = "pick";
    unseen = false;
    open = true;
  }
  function close() {
    overlay = "";
    picking = false;
    open = false;
  }
  function toggle() { if (open) close(); else openModal(); }
  // Straight to a folder (Files > Analyze, the disk-full alert).
  function analyze(folder) {
    openModal();
    scan(folder);
  }
  function showPicker() {
    send({ op: "targets" });
    custom = false;
    overlay = "";
    phase = "pick";
  }

  // ---- scanning ----
  function scan(folder) {
    if (!folder) return;
    custom = false;
    overlay = "";
    unseen = false;
    scanPath = folder;
    progress = null;
    scanning = true;
    rescanning = false;
    phase = "scan";
    send({ op: "scan", path: folder });
  }
  function cancelScan() {
    send({ op: "cancel" });
    scanning = false;
    phase = "pick";
  }
  function pickTarget(index) {
    pick = index;
    if (index >= targets.length) {   // the "a folder..." card
      custom = true;
      setText(home + "/");
    } else scan(targets[index].path);
  }
  function openLast(folder) {
    const p = folder || (lastScan && lastScan.path);
    if (!p) { say("info", "muted", "nothing scanned yet"); return; }
    send({ op: "open", path: p });
  }
  function setText(text) {
    customText = text.indexOf("~") === 0 ? home + text.slice(1) : text;
    completion = null;
    send({ op: "complete", text: customText });
  }
  function completionPath(i) {
    if (!completion || !completion.options[i]) return "";
    return D.join(completion.dir, completion.options[i]);
  }
  function completeText() {
    const p = completionPath(completionIndex);
    if (p) setText(p + "/");
  }
  function scanTyped() {
    const typed = customText.replace(/(.)\/+$/, "$1");
    if (completion && !completion.exists && completionPath(completionIndex)) scan(completionPath(completionIndex));
    else scan(typed);
  }
  function chooseFolder() {
    picking = true;
    chooser.running = true;
  }
  Process {
    id: chooser
    command: ["coel-pick-file", "--folder", "Choose a folder to measure"]
    stdout: StdioCollector {
      onStreamFinished: {
        const p = text.split("\n")[0];
        if (p) root.setText(p + "/");
      }
    }
    onExited: root.picking = false
  }

  // ---- browsing ----
  function request() { if (path) send({ op: "list", path: path, sort: sort, apparent: apparent }); }
  function refresh() { if (phase === "browse" || summary) request(); }
  function go(to, select) {
    if (!summary) return;
    const top = summary.root;
    if (to !== top && top !== "/" && to.indexOf(top + "/") !== 0) return;
    path = to;
    marked = [];
    overlay = "";
    sel = select || "";
    request();
  }
  function enter(name) {
    const r = rows.find(x => x.name === (name || sel));
    if (r && r.dir && r.flag !== "skipped") go(r.path);
  }
  function goUp() {
    if (summary && path !== summary.root) go(D.parentOf(path), D.baseName(path));
  }
  function step(by) {
    if (!rows.length) return;
    const i = Math.max(0, rows.findIndex(r => r.name === sel));
    sel = rows[Math.max(0, Math.min(rows.length - 1, i + by))].name;
  }
  function toggleMark() {
    if (!sel) return;
    marked = marked.indexOf(sel) >= 0 ? marked.filter(n => n !== sel) : marked.concat([sel]);
    step(1);
  }
  function setSort(s) { sort = s; request(); }
  function toggleApparent() { apparent = !apparent; request(); }
  function rescan() {
    if (!summary || scanning) return;
    scanning = true;
    rescanning = true;
    scanPath = path;
    progress = null;
    say("arrow-clockwise", "blue", "rescanning " + D.tilde(path, home) + " only");
    send({ op: "rescan", path: path });
  }
  function showInfo() {
    if (!current) return;
    info = null;
    overlay = "info";
    send({ op: "info", path: current.path });
  }
  function openInFiles() {
    const p = current ? current.path : path;
    Quickshell.execDetached(["coel-files", p]);
    close();
  }
  function openShell() {
    const p = current && current.dir ? current.path : path;
    Quickshell.execDetached(["ghostty", "--working-directory=" + p]);
    close();
  }

  // ---- removing ----
  function askRemove(forGood) {
    if (removing) return;
    const t = D.targets(rows, marked, sel);
    const g = D.guard(t);
    if (!t.length) return;
    if (g === "nix") { askNix(); return; }
    if (g === "blocked") { say("lock-simple", "muted", "that wasn’t scanned: nothing to remove"); return; }
    acting = t;
    typed = "";
    emptyAfter = true;
    overlay = forGood || g === "root" ? "delete" : "trash";
  }
  function askNix() {
    nix = null;
    overlay = "nix";
    send({ op: "nix" });
  }
  function purge() {
    close();
    SystemJob.showCard("purge");
  }
  readonly property bool confirmed: acting.length > 0 && typed === acting[0].name
  function remove() {
    let mode;
    if (overlay === "delete") {
      if (!confirmed) return;
      mode = "delete";
    } else if (overlay === "trash") mode = emptyAfter ? "delete" : "trash";
    else return;
    removing = true;
    overlay = "";
    say("circle-notch", "blue", "removing…", 60000);
    send({ op: "remove", mode: mode, paths: acting.map(r => r.path) });
  }

  // ---- cleanup ----
  function setTab(t) {
    tab = t;
    overlay = "";
    if (t === "cleanup" && !cleanLoading) {
      cleaned = ({});
      send({ op: "cleanup" });
    }
  }
  function runClean(row) {
    if (!row || cleanBusy || cleaned[row.id] !== undefined) return;
    if (row.id === "nix") { purge(); return; }
    if (row.id === "downloads") {   // yours: show them, marked, and let you choose
      const names = row.files.map(D.baseName);
      tab = "browse";
      pendingMarks = names;
      if (summary && (row.path === summary.root || summary.root === "/" || row.path.indexOf(summary.root + "/") === 0)) {
        go(row.path);
        pendingMarks = names;
      } else scan(row.path);
      return;
    }
    cleanAsk = row;
    overlay = "clean";
  }
  function confirmClean() {
    if (overlay !== "clean" || !cleanAsk) return;
    cleanBusy = cleanAsk.id;
    overlay = "";
    send({ op: "clean", id: cleanAsk.id });
  }
}
