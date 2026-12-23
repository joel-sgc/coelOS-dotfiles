import Quickshell
import Quickshell.Io
import QtQuick
import "Files.js" as F

// One window's state: where it is, what is listed and selected, history. Reading
// the disk is coel-files-helper's job (modules/files/coel_files.py, which
// documents the protocol); this never blocks on it. Locations are URIs.
Item {
  id: browser

  readonly property string home: Quickshell.env("HOME")
  readonly property string homeUri: F.uriOf(home)

  property string uri: ""
  property var entries: []          // as listed, hidden ones included
  property var shown: []            // after hidden / filter / sort
  property int current: -1
  property string selected: ""      // uri; survives re-sorting and re-reading
  readonly property var item: current >= 0 && current < shown.length ? shown[current] : null

  property bool loading: false
  property var failure: null        // { code, message }
  property var free: null
  property var places: []
  property var back: []
  property var forward: []

  // "columns" | "list" | "grid"; the last one chosen in any window is the next one's
  property string view: "list"
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/coel-files"
  property bool stateRead: false
  // widths of the sidebar and of the preview pane, set by dragging their dividers
  property int sidebarWidth: F.SIDEBAR.fallback
  property int previewWidth: F.PREVIEW.fallback
  onViewChanged: saveState()
  function saveState() {
    if (!stateRead) return;   // not while restoring
    Quickshell.execDetached(["mkdir", "-p", stateDir]);
    stateFile.setText(F.writeState({ view: view, sidebar: sidebarWidth, preview: previewWidth, servers: servers }));
  }
  FileView {
    id: stateFile
    path: browser.stateDir + "/state.json"
    blockLoading: true        // the window should open in the right view
    printErrors: false
    onLoaded: {
      const s = F.readState(text());
      browser.view = s.view;
      browser.sidebarWidth = s.sidebar;
      browser.previewWidth = s.preview;
      browser.servers = s.servers;
      browser.stateRead = true;
    }
    onLoadFailed: browser.stateRead = true      // nothing remembered yet
  }
  property int perRow: 1            // grid: items in a row, set by the grid
  property bool hidden: false
  property string filter: ""
  property string sortKey: "name"
  property int sortDir: 1

  property int request: 0
  property bool fileAsked: false    // started on a file: show it in its folder

  // The text last selected with the mouse in a preview (a TextEdit), so ctrl C can copy it.
  property var selectionOwner: null

  // The preview pane: what it shows is asked for only while it is up.
  property bool previewing: false
  property var preview: null        // the helper's answer about `item`
  property int previewRequest: 0
  readonly property string previewKey: previewing && item ? item.uri + " " + item.mtime + " " + item.size : ""
  onPreviewKeyChanged: {
    if (!preview || !item || preview.uri !== item.uri) preview = null;
    previewRequest += 1;
    if (!previewKey) send({ op: "preview", req: previewRequest, uri: "" });
    else previewDelay.restart();
  }
  // Holding j shouldn't start a tool for every file passed over.
  Timer {
    id: previewDelay
    interval: 90
    onTriggered: if (browser.previewKey) browser.send({ op: "preview", req: browser.previewRequest, uri: browser.item.uri })
  }

  // Columns view: the folder above, read and watched in its own slot.
  property bool wantParent: false
  readonly property string parentUri: wantParent ? F.parent(uri) : ""
  property var parentEntries: []
  property int parentRequest: 0
  // the current folder stays listed even when it is a hidden one
  readonly property var parentShown: parentEntries.filter(e => hidden || !e.hidden || F.sameFolder(e.uri, uri))
  onParentUriChanged: {
    parentEntries = [];
    parentRequest += 1;
    if (parentUri) send({ op: "list", slot: "parent", req: parentRequest, path: parentUri, hidden: true });
  }

  // Grid thumbnails, asked for as tiles appear. `thumbs` is changed in place;
  // read it together with thumbRevision.
  property var thumbs: ({})
  property int thumbRevision: 0
  property var thumbAsked: ({})
  property var thumbQueue: []
  function wantThumb(entry) {
    if (!["img", "vid", "pdf"].includes(F.kindName(entry))) return;
    const stamp = entry.mtime + " " + entry.size;
    if (thumbAsked[entry.uri] === stamp) return;
    thumbAsked[entry.uri] = stamp;
    if (thumbs[entry.uri] !== undefined) { delete thumbs[entry.uri]; Qt.callLater(thumbsMoved); }
    thumbQueue.push(entry.uri);
    thumbDelay.start();
  }
  function thumbsMoved() { thumbRevision += 1; }
  Timer {
    id: thumbDelay
    interval: 30
    onTriggered: {
      browser.send({ op: "thumbs", uris: browser.thumbQueue });
      browser.thumbQueue = [];
    }
  }
  function forgetThumbs() {
    thumbs = ({});
    thumbAsked = ({});
    thumbQueue = [];
    send({ op: "thumbs", uris: [], reset: true });
  }

  // Git: the repository this folder is in (branch and marks), asked for after each listing.
  property var repo: null
  property int gitRequest: 0
  function mark(entry) { return F.markOf(repo, entry.name); }
  function askGit() {
    gitRequest += 1;
    if (uri.indexOf("file://") === 0) send({ op: "git", req: gitRequest, uri: uri });
  }

  // The list was rebuilt; keepScroll when it is the same folder as before.
  signal listed(bool keepScroll)
  signal reveal()   // scroll to the current item, even when it did not change
  // A right-click: on an item (entry, its index) or on empty space (null); x, y in the window's scene.
  signal menuAsked(var entry, int index, real x, real y)
  // A right-click on the sidebar: "place" | "drive" | "trash", what it is, x, y.
  signal sidebarMenuAsked(string kind, var data, real x, real y)
  signal said(string icon, string text, int ms)
  function say(icon, text, ms) { said(icon, text, ms || 2600); }

  Process {
    id: helper
    command: [Quickshell.env("COEL_FILES_HELPER") || "coel-files-helper"]
    running: true
    stdinEnabled: true
    onStarted: {
      browser.send({ op: "places", paths: ["~", "~/.nixos", "~/Downloads", "~/Documents", "~/Pictures", "~/Projects"] });
      browser.send({ op: "sidebar" });
      const start = F.resolve(Quickshell.env("COEL_FILES_DIR") || "~", browser.homeUri, browser.home);
      browser.fileAsked = true;
      browser.go(start, { history: false });
    }
    stdout: SplitParser { onRead: line => browser.receive(line) }
    stderr: SplitParser { onRead: line => console.warn("files helper: " + line) }
    onExited: browser.fail("helper", "the helper that reads folders stopped")
  }

  function send(message) { helper.write(JSON.stringify(message) + "\n"); }

  function fail(code, message) {
    loading = false;
    failure = { code: code, message: message };
    entries = [];
    refresh(false);
  }

  function receive(line) {
    let m;
    try { m = JSON.parse(line); } catch (e) { console.warn("files: bad reply: " + e); return; }
    if (m.event === "places") { places = m.places; return; }
    if (m.event === "props" || m.event === "props-size") { propsAnswer(m); return; }
    if (m.event === "sidebar") { devices = m.devices; trash = m.trash; return; }
    if (m.event === "eject") { ejected(m); return; }
    if (m.event === "ask") { askedFor(m); return; }
    if (m.event === "mounted") { mountedAnswer(m); return; }
    if (m.event === "connect") {
      if (!m.ok) say("warning", "can’t connect to " + m.label + (m.message ? " — " + m.message : ""), 6000);
      return;
    }
    if (m.event === "mount") {
      if (m.ok) go(m.uri);
      else say("warning", "can’t mount " + m.device + (m.message ? " — " + m.message : ""), 6000);
      return;
    }
    if ((m.event === "apps" || m.event === "launch" || m.event === "error") && m.req >= owBase) { owAnswer(m); return; }
    if (m.event === "job") { jobProgress(m); return; }
    if (m.event === "conflict") { jobConflict(m); return; }
    if (m.event === "job-done") { jobDone(m); return; }
    if (m.event === "preview") { if (m.req === previewRequest) preview = m; return; }
    if (m.event === "git") { if (m.req === gitRequest) repo = m.repo; return; }
    if (m.event === "thumb") { thumbs[m.uri] = m.thumb; Qt.callLater(thumbsMoved); return; }
    if (m.slot === "parent") { if (m.req === parentRequest) parentEntries = m.event === "listing" ? m.entries : []; return; }
    if (m.req !== request) { if (m.req === null) console.warn("files: " + m.message); return; }
    if (m.event === "error") {
      const parent = F.parent(uri);
      if (m.code === "not-folder" && fileAsked && parent) { fileAsked = false; go(parent, { history: false, select: uri }); }
      else if (m.code === "not-mounted" && !connecting && (F.isPhone(uri) || F.serverUri(uri).uri === uri)) { loading = false; connectUri(uri, { quiet: true }); }   // a server address that isn't connected yet
      else fail(m.code, m.message);
      return;
    }
    if (enterStorage) {
      enterStorage = false;
      const storage = F.onlyStorage(uri, m.entries);
      if (storage) { go(storage, { history: false }); return; }   // back still leaves the phone
    }
    loading = false;
    failure = null;
    free = m.free;
    entries = m.entries;
    fileAsked = false;
    refresh(m.refresh);
    askGit();
  }

  function pruneMarks() {
    if (markedCount === 0) return;
    const present = {};
    for (const e of entries) present[e.uri] = true;
    const kept = {};
    let n = 0;
    for (const u in marked) if (present[u]) { kept[u] = true; n += 1; }
    if (n !== markedCount) { marked = kept; markedCount = n; }
  }

  function refresh(keepScroll) {
    const sorted = F.view(entries, { hidden: hidden, filter: filter, sort: sortKey, dir: sortDir });
    const list = chooser ? sorted.filter(e => F.pickShows(chooser, e)) : sorted;
    const i = nothing ? -1 : F.reselect(list, selected, current);
    shown = list;
    current = i;
    // While a listing is on its way, remember what should be selected in it.
    if (!loading) selected = i >= 0 ? list[i].uri : "";
    pruneMarks();
    if (pendingRename && !loading) {   // something just made: select it and let it be named
      const made = list.findIndex(e => F.sameFolder(e.uri, pendingRename));
      if (made >= 0) { select(made); renaming = list[made].uri; pendingRename = ""; }
    }
    listed(keepScroll);
  }

  onHiddenChanged: refresh(true)
  onChooserChanged: refresh(true)
  onFilterChanged: refresh(false)
  onSortKeyChanged: refresh(false)
  onSortDirChanged: refresh(false)

  // ----- moving around -----

  // Set when someone opens a phone (not when going up or back to its top, which would bounce in again).
  property bool enterStorage: false

  function go(target, options) {
    const o = options || {};
    if (!target) return;
    enterStorage = o.enter === true;
    if (o.history !== false && uri && !F.sameFolder(uri, target)) {
      back = back.concat([uri]);
      forward = [];
    }
    forgetThumbs();
    repo = null;
    gitRequest += 1;
    uri = target;
    loading = true;
    failure = null;
    free = null;
    entries = [];
    shown = [];
    current = -1;
    selected = o.select || "";
    nothing = false;
    filter = "";
    clearMarks();
    renaming = "";
    pendingRename = "";
    refresh(false);
    request += 1;
    send({ op: "list", req: request, path: target, hidden: true });
  }

  function goBack() {
    if (!back.length) return;
    const to = back[back.length - 1], from = uri;
    back = back.slice(0, -1);
    forward = [from].concat(forward);
    go(to, { history: false, select: from });
  }

  function goForward() {
    if (!forward.length) return;
    const to = forward[0];
    back = back.concat([uri]);
    forward = forward.slice(1);
    go(to, { history: false });
  }

  function up() {
    const to = F.parent(uri);
    if (to) go(to, { select: uri });
  }

  function reload() { go(uri, { history: false, select: selected }); }

  // ----- the selection -----

  // Nothing is highlighted after a click on empty space; the first key brings it back.
  property bool nothing: false

  function select(index) {
    if (!shown.length) return;
    nothing = false;
    current = Math.max(0, Math.min(shown.length - 1, index));
    reveal();
    selected = shown[current].uri;
    markAnchor = current;     // where a shift-click or shift-arrow range starts
  }

  // Plain movement: one item is selected, whatever was marked before.
  function moveTo(index) {
    clearMarks();
    select(index);
  }

  // Ctrl-arrows: the highlight moves, the marks stay.
  function focusOnly(index) {
    const next = F.keepSelected(marked, selected);
    marked = next;
    markedCount = Object.keys(next).length;
    select(index);
  }

  // Click on empty space: nothing is selected or marked.
  function deselect() {
    clearMarks();
    renaming = "";
    nothing = true;
    current = -1;
    selected = "";
    markAnchor = -1;
  }

  function setSort(key) {
    if (sortKey !== key) { sortDir = 1; sortKey = key; }
  }

  function sortBy(key) {
    if (sortKey === key) sortDir = -sortDir;
    else { sortDir = 1; sortKey = key; }
  }

  function cycleSort() {
    sortDir = 1;
    sortKey = F.SORTS[(F.SORTS.indexOf(sortKey) + 1) % F.SORTS.length];
  }

  // ----- marks: several items at once -----

  property var marked: ({})         // uri -> true; replaced, never changed in place
  property int markedCount: 0
  property int markAnchor: -1

  function isMarked(target) { return marked.hasOwnProperty(target); }

  // ----- the file picker: an app asked for a file (the spec: Files.js pickResult, contract coel_portal.py) -----

  property var chooser: null        // null in a normal window
  readonly property bool multi: !chooser || chooser.multiple === true
  signal chosen(var entry)          // a file was opened (double-click, Enter) in a picker: that is the answer

  // Ctrl-click: this item is marked or unmarked, and the one selected until now stays selected too.
  function toggleMark(entry, index) {
    if (!multi) { select(index); return; }
    const next = F.ctrlClickMarks(marked, selected, entry.uri);
    marked = next;
    markedCount = Object.keys(next).length;
    markAnchor = index;
  }

  // Shift-click and shift-arrow: exactly the items between the anchor and `index`
  // (the anchor stays, so the range can be stretched or shrunk again).
  function markRange(index) {
    if (!shown.length) return;
    if (!multi) { select(index); return; }
    const to = Math.max(0, Math.min(shown.length - 1, index));
    const from = markAnchor >= 0 && markAnchor < shown.length ? markAnchor : Math.max(0, current);
    const next = {};
    for (const u of F.between(shown, from, to)) next[u] = true;
    marked = next;
    markedCount = Object.keys(next).length;
    nothing = false;
    current = to;
    reveal();
    selected = shown[to].uri;
    markAnchor = from;
  }

  // Ctrl-shift: the range joins what is already marked.
  function addRange(index) {
    if (!shown.length) return;
    if (!multi) { select(index); return; }
    const to = Math.max(0, Math.min(shown.length - 1, index));
    const from = markAnchor >= 0 && markAnchor < shown.length ? markAnchor : Math.max(0, current);
    const next = Object.assign({}, marked);
    for (const u of F.between(shown, from, to)) next[u] = true;
    marked = next;
    markedCount = Object.keys(next).length;
    nothing = false;
    current = to;
    reveal();
    selected = shown[to].uri;
    markAnchor = from;
  }

  function markAll() {
    if (!multi) return;
    const next = {};
    for (const e of shown) next[e.uri] = true;
    marked = next;
    markedCount = shown.length;
  }

  // ----- the dragged box (RubberBand.qml) -----

  function bandBase() {
    const out = {};
    for (const e of targets()) out[e.uri] = true;
    return out;
  }

  function bandSelect(indices, base) {
    const next = Object.assign({}, base);
    for (const i of indices) if (shown[i]) next[shown[i].uri] = true;
    renaming = "";
    nothing = true;       // no single selected item while the box is drawn
    current = -1;
    selected = "";
    marked = next;
    markedCount = Object.keys(next).length;
  }

  // Let go: a box around one thing is that thing selected, as a click would.
  function bandDone() {
    if (markedCount !== 1) return;
    const i = shown.findIndex(e => marked.hasOwnProperty(e.uri));
    if (i >= 0) moveTo(i);
  }

  function clearMarks() {
    if (markedCount === 0) return;
    marked = ({});
    markedCount = 0;
    markAnchor = -1;
  }

  // What an action applies to: everything marked, else the selected item.
  function targets() {
    if (markedCount > 0) return shown.filter(e => marked.hasOwnProperty(e.uri));
    return item ? [item] : [];
  }

  // What is dragged out: the marked ones when you pick one of them up.
  function dragUris(entry) {
    return isMarked(entry.uri) ? targets().map(e => e.uri) : [entry.uri];
  }

  readonly property real targetsSize: targets().reduce((sum, e) => sum + (e.dir ? 0 : e.size), 0)

  // ----- the clipboard, shared by every window through a file -----

  property var clip: null           // { mode: "copy" | "cut", uris, from }
  property var clipSet: ({})        // the uris in it, for the rows that fade when cut
  onClipChanged: {
    const set = {};
    if (clip) for (const u of clip.uris) set[u] = true;
    clipSet = set;
  }
  FileView {
    id: clipFile
    path: browser.stateDir + "/clipboard.json"
    watchChanges: true
    printErrors: false
    onLoaded: browser.clip = F.readClip(text())
    onLoadFailed: browser.clip = null
    onFileChanged: reload()
  }
  function setClip(next) {
    clip = next;
    Quickshell.execDetached(["mkdir", "-p", stateDir]);
    clipFile.setText(F.writeClip(next));
  }

  function copy(mode) {
    const t = targets();
    if (!t.length) return;
    if (inTrash && mode === "cut") { say("warning", "things in the Trash are restored, not moved"); return; }
    setClip({ mode: mode, uris: t.map(e => e.uri), from: uri });
    clearMarks();
    say(mode === "cut" ? "scissors" : "copy", F.plural(t.length, "item") + (mode === "cut" ? " cut" : " copied") + " · go somewhere and press ctrl V", 2200);
  }

  // Paste into this folder, or into the one given (a right-click on a folder).
  function paste(into) {
    if (inTrash && !into) { say("warning", "nothing can be pasted into the Trash · Delete moves things there"); return; }
    if (!clip) { say("warning", "nothing copied yet · ctrl C copies, ctrl X cuts"); return; }
    const cut = clip.mode === "cut", n = clip.uris.length, dest = into || uri;
    run({ kind: cut ? "move" : "copy", items: clip.uris, dest: dest },
        (cut ? "moving " : "copying ") + F.plural(n, "item") + " → " + F.label(dest, home), { cut: cut, into: !!into });
  }

  // ----- jobs: one at a time, in order; the helper does the work -----

  property var active: null         // { id, kind, label, meta, done, total, count, of, name, conflict }
  property var queue: []
  property int jobSeq: 0
  readonly property var conflict: active ? active.conflict : null
  property var journal: []          // what ctrl Z undoes, newest last: { label, spec }

  function run(spec, label, meta) {
    queue = queue.concat([{ spec: spec, label: label, meta: meta || {} }]);
    pump();
  }

  function pump() {
    if (active || !queue.length) return;
    const next = queue[0];
    queue = queue.slice(1);
    jobSeq += 1;
    active = { id: jobSeq, kind: next.spec.kind, label: next.label, meta: next.meta, done: 0, total: 0, count: 0, of: 1, name: "", conflict: null };
    send(Object.assign({ op: "job", id: jobSeq }, next.spec));
  }

  function jobProgress(m) {
    if (!active || m.id !== active.id) return;
    active = Object.assign({}, active, { done: m.done, total: m.total, count: m.count, of: m.of, name: m.name });
  }

  function jobConflict(m) {
    if (!active || m.id !== active.id) return;
    active = Object.assign({}, active, { conflict: m });
  }

  function resolveConflict(how, everywhere) {
    if (!conflict) return;
    send({ op: "resolve", id: active.id, how: how, all: everywhere });
    active = Object.assign({}, active, { conflict: null });
  }

  function stopJob() {
    if (!active) return;
    send({ op: "stop-job", id: active.id });
    if (conflict) active = Object.assign({}, active, { conflict: null });
  }

  function remember(label, spec) {
    journal = journal.concat([{ label: label, spec: spec }]).slice(-30);
  }

  function jobDone(m) {
    if (!active || m.id !== active.id) return;
    const job = active, results = m.results, here = F.label(uri, home);
    // What undoing does is not itself something to undo: ctrl Z twice goes two steps back.
    // Undoing a copy or a new item is trashing it, which a phone or server can't do: then there is no undo.
    let undoable = true;
    const note = (label, spec) => {
      if (spec.kind === "trash" && !spec.items.every(F.hasTrash)) { undoable = false; return; }
      if (!job.meta.undo) remember(label, spec);
    };
    active = null;
    const n = results.length;
    let said = "", icon = "check-circle", ms = 3000;
    if (m.kind === "copy" && n) {
      note("copy of " + F.plural(n, "item"), { kind: "trash", items: results.map(r => r.to) });
      said = "Copied " + F.plural(n, "item") + " to " + here + " · ctrl Z undoes";
    } else if (m.kind === "move" && n) {
      note("move of " + F.plural(n, "item"), { kind: "put", items: results.map(r => ({ from: r.to, to: r.from })) });
      said = "Moved " + F.plural(n, "item") + " to " + here + " · ctrl Z undoes";
      if (job.meta.cut) setClip(null);
    } else if (m.kind === "drop" && n) {
      const moved = results.filter(r => r.moved).length;
      if (moved === n) note("the drop", { kind: "put", items: results.map(r => ({ from: r.to, to: r.from })) });
      else if (moved === 0) note("the drop", { kind: "trash", items: results.map(r => r.to) });
      said = (moved === n ? "Moved " : moved === 0 ? "Copied " : "Moved " + moved + ", copied " + (n - moved) + " · ") + (moved === 0 || moved === n ? F.plural(n, "item") + " to " + here : "") + (moved === 0 || moved === n ? " · ctrl Z undoes" : "can’t be undone here");
    } else if (m.kind === "extract" && n) {
      note("the unpacking", { kind: "trash", items: results.map(r => r.to) });
      said = "Unpacked " + (n === 1 ? F.label(results[0].to, home) : F.plural(n, "item")) + " · ctrl Z undoes";
    } else if ((m.kind === "link" || m.kind === "write-text" || m.kind === "fetch") && n) {
      note("the " + (m.kind === "link" ? "link" : m.kind === "fetch" ? "download" : "dropped text"), { kind: "trash", items: results.map(r => r.to) });
      said = (m.kind === "link" ? "Linked " + F.plural(n, "item") : m.kind === "fetch" ? "Saved the download" : "Saved the text") + " · ctrl Z undoes";
    } else if (m.kind === "trash" && n) {
      const back = results.filter(r => r.trash);
      if (back.length) note("trashing " + F.plural(back.length, "item"), { kind: "restore", items: back.map(r => ({ trash: r.trash, to: r.from })) });
      icon = "trash";
      said = "Moved " + F.plural(n, "item") + " to Trash" + (back.length === n ? " · ctrl Z undoes" : back.length ? " · ctrl Z undoes " + back.length : " · can’t be undone here");
      ms = 5000;
    } else if (m.kind === "rename" && n) {
      note("the rename", { kind: "put", items: results.map(r => ({ from: r.to, to: r.from })) });
    } else if (m.kind === "untrash" && n) {
      said = "Restored " + F.plural(n, "item");
      icon = "arrow-counter-clockwise";
    } else if ((m.kind === "purge" || m.kind === "empty-trash" || m.kind === "delete") && n) {
      said = "Deleted " + F.plural(n, "item") + " for good";
      icon = "trash";
    } else if (m.kind === "chmod" && n) {
      if (!job.meta.recursive) note("the permission change", { kind: "chmod", items: results.map(r => ({ uri: r.uri, mode: r.before })) });
      said = "Permissions changed" + (job.meta.recursive ? "" : " · ctrl Z undoes");
      if (props) openProps(props.entries);   // read them again
    } else if (m.kind === "rename-many" && n) {
      note("the rename of " + F.plural(n, "item"), { kind: "rename-many", items: results.map(r => ({ uri: r.to, name: F.pathOf(r.from).split("/").pop() })) });
      said = "Renamed " + F.plural(n, "item") + " · ctrl Z undoes";
    } else if (m.kind === "create" && n) {
      note("the new item", { kind: "trash", items: results.map(r => r.to) });
    } else if ((m.kind === "restore" || m.kind === "put") && n) {
      icon = "arrow-counter-clockwise";
      said = "Undone: " + job.label;
    }
    if (!undoable) said = said.replace(" · ctrl Z undoes", "");
    if (m.cancelled) { said = ""; say("warning", "stopped"); }
    if (m.failed.length) {
      const f = m.failed[0];
      say("warning", F.plural(m.failed.length, "item") + " failed: " + (f.name ? f.name + " — " : "") + f.message, 6000);
    } else if (said) say(icon, said, ms);
    if (n && ["copy", "move", "drop", "link", "extract", "trash", "untrash", "purge", "delete", "rename-many"].includes(m.kind)) clearMarks();
    if (m.kind === "rename" && n) selected = results[0].to;
    if (m.kind === "create" && !n) pendingRename = "";
    send({ op: "refresh" });
    pump();
  }

  function undo() {
    if (active) { say("warning", "wait for the current job to finish"); return; }
    if (!journal.length) { say("warning", "nothing to undo"); return; }
    const last = journal[journal.length - 1];
    journal = journal.slice(0, -1);
    run(last.spec, "undoing " + last.label, { undo: true });
  }

  // ----- things dropped on this window from elsewhere (or from another Files window) -----

  property bool draggingOut: false  // a drag that started in this window (its list must not change under it)
  property var dragSource: null     // the window's DragSource.qml
  property bool gripPressed: false  // the button is down on an item's icon or name: that drags it, no selection box
  property string dropTarget: ""    // the folder being hovered by a drag, for its highlight
  property string dropText: ""      // what letting go would do

  function dropKind(urls, text) {
    if (urls.length && urls.every(u => /^https?:/i.test(u))) return "web";
    if (urls.length) return "files";
    return text ? "text" : "";
  }

  // `action` is what the other app proposes: "auto" (move on one drive, else copy), "copy" or "link".
  function dropSay(dest, urls, text, action, trash) {
    const kind = dropKind(urls, text), where = trash ? "the Trash" : F.label(dest, home);
    if (kind === "web") return "save " + F.plural(urls.length, "download") + " into " + where;
    if (kind === "text") return "save the text as a file in " + where;
    if (kind !== "files") return "";
    const n = F.plural(urls.length, "item");
    if (trash) return "move " + n + " to the Trash";
    return (action === "link" ? "link " : action === "copy" ? "copy " : "move or copy ") + n + " into " + where;
  }

  function dropOn(dest, urls, text, action, trash) {
    const kind = dropKind(urls, text);
    if (!kind || (inTrash && !trash)) return;
    const where = trash ? "the Trash" : F.label(dest, home);
    if (kind === "text") { run({ kind: "write-text", dest: dest, name: "dropped text.txt", text: text }, "saving text → " + where); return; }
    if (kind === "web") { for (const u of urls) run({ kind: "fetch", dest: dest, url: u }, "downloading → " + where); return; }
    // Dropped back where it already is: nothing to do (a click that wobbled into a drag).
    // (Whatever action the drag proposed: Wayland may call it a copy, which would make "a (2).txt".)
    if (!trash && action !== "link") { urls = urls.filter(u => !F.sameFolder(F.parent(u), dest)); if (!urls.length) return; }
    if (trash) { run({ kind: "trash", items: urls }, "moving " + F.plural(urls.length, "item") + " to Trash"); return; }
    if (action === "link") run({ kind: "link", items: urls, dest: dest }, "linking " + F.plural(urls.length, "item") + " → " + where);
    else run({ kind: "drop", items: urls, dest: dest, mode: action === "copy" ? "copy" : "auto" }, "dropping " + F.plural(urls.length, "item") + " → " + where);
  }

  // ----- changing things -----

  // Unpack the selected archives: into a folder of their name, or straight into this one.
  function extract(mode) {
    const t = targets().filter(e => F.isArchive(e));
    if (!t.length || uri.indexOf("file://") !== 0) return;
    run({ kind: "extract", items: t.map(e => e.uri), dest: uri, mode: mode },
        "unpacking " + (t.length === 1 ? t[0].name : F.plural(t.length, "archive")), { extract: true });
  }

  function trashTargets() {
    const t = targets();
    if (!t.length) return;
    if (!F.hasTrash(uri)) {   // a phone or server: gone for good, so ask
      const items = t.map(e => e.uri);
      ask("Delete " + (t.length === 1 ? "“" + t[0].name + "”" : F.plural(t.length, "item")) + " permanently?",
          "There is no Trash here: this can’t be undone.", "Delete",
          () => run({ kind: "delete", items: items }, "deleting " + F.plural(items.length, "item")));
      return;
    }
    run({ kind: "trash", items: t.map(e => e.uri) }, "moving " + F.plural(t.length, "item") + " to Trash");
  }

  property string renaming: ""      // the uri being renamed in place
  // What has been typed so far, so a refresh of the list (which rebuilds its rows) can't lose it.
  property string renameDraft: ""
  property int renameCursor: 0
  onRenamingChanged: renameDraft = ""
  property string pendingRename: "" // just made: rename it as soon as it is listed

  function sameAsRenaming(entry) { return renaming !== "" && F.sameFolder(entry.uri, renaming); }

  // ----- renaming several: find and replace, previewed -----

  property var bulk: null           // { entries, taken }

  function bulkOpen() {
    const t = targets();
    if (t.length < 2 || inTrash) return;
    bulk = { entries: t, taken: entries.map(e => e.name) };
  }

  function bulkClose() { bulk = null; }

  function bulkApply(rows) {
    if (!bulk) return;
    const items = [];
    bulk.entries.forEach((e, i) => { if (rows[i].state === "change") items.push({ uri: e.uri, name: rows[i].now }); });
    bulk = null;
    if (items.length) run({ kind: "rename-many", items: items }, "renaming " + F.plural(items.length, "item"));
  }

  function startRename() {
    if (inTrash) { say("warning", "things in the Trash can’t be renamed"); return; }
    if (markedCount > 1) { bulkOpen(); return; }
    const t = targets();
    if (t.length) renaming = t[0].uri;
  }

  function commitRename(name) {
    const t = shown.find(e => e.uri === renaming);
    if (!t) { renaming = ""; return; }
    const problem = F.nameProblem(name);
    if (problem) { say("warning", problem); return; }
    renaming = "";
    if (name === t.name) return;
    run({ kind: "rename", items: [t.uri], name: name }, "renaming " + t.name);
  }

  function create(what) {
    if (inTrash) return;
    filter = "";
    const name = F.freeName(entries.map(e => e.name), what === "folder" ? "untitled folder" : "untitled file");
    pendingRename = uri.replace(/\/+$/, "") + "/" + encodeURIComponent(name);
    run({ kind: "create", dest: uri, name: name, what: what }, "creating " + name);
  }

  // ----- the sidebar: drives and the Trash -----

  property var devices: []
  property var trash: ({ path: "", uri: "", count: 0 })
  // Looking at the Trash itself: things here are restored or deleted for good, not changed.
  readonly property bool inTrash: trash.path !== "" && uri.indexOf("file://") === 0 && F.pathOf(uri).replace(/\/+$/, "") === trash.path

  // ----- servers and phones through gvfs (coel_remote.py) -----

  property var servers: []          // the addresses connected to before, newest first (kept in state.json)
  property var connectDialog: null  // the "Connect to server" window: { text, problem }
  property var connecting: null     // a mount in progress: { id, uri, label, quiet }
  property var asking: null         // what the server wants to know: the helper's "ask" event
  property int connectSeq: 1000

  function connectOpen(text) { connectDialog = { text: text || "", problem: "" }; }
  function connectClose() { stopConnect(); connectDialog = null; }

  function connectUri(typed, options) {
    // a phone's address comes from the sidebar, not from typing: nothing to check
    const phone = F.isPhone(typed);
    const r = phone ? { uri: typed, problem: "" } : F.serverUri(typed);
    const opts = options || {};
    if (r.problem) {
      if (connectDialog) connectDialog = { text: typed, problem: r.problem }; else say("warning", r.problem, 4000);
      return;
    }
    if (connecting) { say("warning", "already connecting to " + connecting.label, 3000); return; }
    connectSeq += 1;
    connecting = { id: connectSeq, uri: r.uri, label: opts.label || F.serverLabel(r.uri), quiet: opts.quiet === true };
    if (connectDialog) connectDialog = { text: typed, problem: "" };
    send({ op: "connect-uri", id: connectSeq, uri: r.uri });
  }

  function stopConnect() {
    if (!connecting) return;
    send({ op: "stop-connect", id: connecting.id });
    if (asking) abortAsk();
  }

  function askedFor(m) {
    if (!connecting || m.id !== connecting.id) return;
    asking = m;
  }

  // The person's answer to a login or a question.
  function answerAsk(reply) {
    if (!connecting || !asking) return;
    send(Object.assign({ op: "answer", id: connecting.id }, reply));
    asking = null;
  }
  function abortAsk() {
    if (connecting && asking) send({ op: "answer", id: connecting.id, abort: true });
    asking = null;
  }

  function mountedAnswer(m) {
    if (!connecting || m.id !== connecting.id) return;
    const c = connecting;
    connecting = null;
    asking = null;
    if (m.ok) {
      connectDialog = null;
      if (!F.isPhone(c.uri)) {
        servers = [c.uri].concat(servers.filter(s => s !== c.uri)).slice(0, 8);
        saveState();
      }
      go(c.uri, { enter: true });
      say("plugs-connected", "connected to " + c.label, 3000);
    } else if (m.message === "cancelled") {
      if (c.quiet) fail("not-mounted", "not connected");
    } else {
      if (c.quiet) fail("failed", m.message);
      if (connectDialog) connectDialog = { text: connectDialog.text, problem: m.message || "couldn’t connect" };
      else say("warning", "couldn’t connect to " + c.label + (m.message ? " — " + m.message : ""), 7000);
    }
  }

  function networkOffline(device) {
    say("cloud-slash", device.label + " isn’t connected" + (device.connectable ? " · right-click it to connect now" : ""), 5000);
  }

  function connectNetwork(device) {
    send({ op: "connect", label: device.label });
    say("plugs-connected", "connecting to " + device.label + "… it appears here when it’s up", 5000);
  }

  function mountDrive(device) {
    if (device.gvfs) { connectUri(device.uri, { label: device.label }); return; }
    send({ op: "mount", device: device.device });
    say("hard-drive", "mounting " + device.label + "…", 4000);
  }

  property var ejecting: ({})       // uri -> label, of phones and servers being let go

  function eject(device) {
    if (device.gvfs) {
      if (active || queue.length) { say("warning", "wait for the " + (active ? "current job" : "jobs") + " to finish before ejecting", 4000); return; }
      // leave it first: this window's own watching and previewing would keep it in use
      const root = device.uri.replace(/\/+$/, "");
      if (uri.replace(/\/+$/, "") === root || uri.indexOf(root + "/") === 0) go(home);
      ejecting = Object.assign({}, ejecting, { [device.uri]: device.label });
      send({ op: "unmount", uri: device.uri });
    } else send({ op: "eject", path: device.path });
    say("eject", (device.removable ? "ejecting " : "unmounting ") + device.label + "…");
  }

  function ejected(m) {
    const name = (m.uri && ejecting[m.uri]) || F.phoneName(m.path) || F.serverLabel(m.path).split("/").pop() || m.path.replace(/\/+$/, "").split("/").pop();
    if (m.busy) {
      ask("Eject " + name + " anyway?",
          (m.apps.length ? "It is being used by " + m.apps.join(", ") + "." : "Something may still be reading from it.")
          + " Anything still being copied would be cut off.", "Eject anyway",
          () => send({ op: "unmount", uri: m.uri, force: true }));
      return;
    }
    if (m.ok && m.uri) { say("check-circle", name + " disconnected", 3000); if (F.sameFolder(uri, m.uri) || uri.indexOf(m.uri.replace(/\/+$/, "") + "/") === 0) go(home); }
    else if (m.ok) say("check-circle", name + " can be unplugged", 4000);
    else say("warning", "can’t eject " + name + (m.message ? " — " + m.message : ""), 6000);
  }

  // ----- asking before something that can't be undone -----

  property var confirm: null        // { title, message, label, action }

  function ask(title, message, label, action) { confirm = { title: title, message: message, label: label, action: action }; }

  function answer(yes) {
    const c = confirm;
    confirm = null;
    if (yes && c) c.action();
  }

  // ----- the Trash -----

  function restoreSelected() {
    const t = targets();
    if (t.length) run({ kind: "untrash", items: t.map(e => e.uri) }, "restoring " + F.plural(t.length, "item"));
  }

  function restoreAll() {
    if (trash.count) run({ kind: "untrash", all: true, items: [] }, "restoring everything");
  }

  function askPurge() {
    const t = targets();
    if (!t.length) return;
    ask("Delete for good?", F.plural(t.length, "item") + (t.length === 1 ? " (" + t[0].name + ")" : "") + " will be deleted for good. This can’t be undone.",
        "delete", () => run({ kind: "purge", items: t.map(e => e.uri) }, "deleting " + F.plural(t.length, "item")));
  }

  function askEmptyTrash() {
    if (!trash.count) return;
    ask("Empty the Trash?", F.plural(trash.count, "item") + " will be deleted for good. This can’t be undone.", "empty Trash",
        () => run({ kind: "empty-trash" }, "emptying the Trash"));
  }

  // ----- open with -----

  readonly property int owBase: 1000000   // these replies are numbered apart from folder listings
  property var openWith: null       // { entry, mime, apps, all, sel, filter, always, launching }
  property int owRequest: owBase

  function openWithAsk(entry) {
    if (!entry || entry.dir) return;
    owRequest += 1;
    const mime = entry.type || "application/octet-stream";
    openWith = { entry: entry, mime: mime, apps: null, all: false, sel: 0, filter: "", always: false, launching: null };
    send({ op: "apps", req: owRequest, mime: mime, all: false });
  }

  function openWithClose() { openWith = null; }

  function openWithAll() {
    if (!openWith) return;
    owRequest += 1;
    openWith = Object.assign({}, openWith, { all: true, apps: null, sel: 0, filter: "" });
    send({ op: "apps", req: owRequest, mime: openWith.mime, all: true });
  }

  function openWithLaunch(app) {
    if (!openWith || !app) return;
    owRequest += 1;
    openWith = Object.assign({}, openWith, { launching: app });
    send({ op: "launch", req: owRequest, id: app.id, uris: [openWith.entry.uri], terminal: ["ghostty", "-e"] });
  }

  function owAnswer(m) {
    if (!openWith || m.req !== owRequest) return;
    if (m.event === "apps") { openWith = Object.assign({}, openWith, { apps: m.apps, sel: 0 }); return; }
    if (m.event === "error") { say("warning", m.message); openWith = null; return; }
    const app = openWith.launching, mime = openWith.mime, always = openWith.always;
    Quickshell.execDetached(m.argv);
    if (always && app) {
      // The default is written to settings.toml; saving it also writes the file apps read
      // (coel-settings apply), so no rebuild is needed.
      Quickshell.execDetached(["coel-settings", "set", "mime.\"" + mime + "\"", app.id]);
      say("check-circle", F.alwaysLabel(app, mime).replace("always use", "now opens with"), 4000);
    } else say("arrow-square-out", "opening " + openWith.entry.name + " in " + (app ? app.name : "an app"));
    openWith = null;
  }

  // ----- properties -----

  // { entries, items (the helper's answer), sizes: { uri: {...} }, total, inside } while the dialog is open
  property var props: null
  property int propsRequest: 0

  function openProps(entries) {
    if (!entries.length) return;
    propsRequest += 1;
    props = { entries: entries, items: null, sizes: ({}), total: null, inside: props ? props.inside : false };
    send({ op: "props", req: propsRequest, uris: entries.map(e => e.uri) });
  }

  function closeProps() {
    if (!props) return;
    send({ op: "props-stop" });
    props = null;
  }

  function propsAnswer(m) {
    if (!props || m.req !== propsRequest) return;
    if (m.event === "props") { props = Object.assign({}, props, { items: m.items }); return; }
    if (m.uri === null) { props = Object.assign({}, props, { total: m }); return; }
    const sizes = Object.assign({}, props.sizes);
    sizes[m.uri] = m;
    props = Object.assign({}, props, { sizes: sizes });
  }

  function setInside(on) { if (props) props = Object.assign({}, props, { inside: on }); }

  // What a click on a permission box does to everything that can be changed.
  function changePermission(change) {
    if (!props || !props.items) return;
    const items = props.items.filter(i => i.local && i.mine && i.kind !== "link");
    if (!items.length) return;
    run({ kind: "chmod", items: items.map(i => Object.assign({ uri: i.uri }, change)), recursive: props.inside },
        "changing permissions", { recursive: props.inside });
  }

  // ----- opening -----

  function open(entry) {
    if (!entry) return;
    if (entry.dir) { go(entry.uri); return; }
    if (chooser) { chosen(entry); return; }
    // Text goes to micro in Ghostty (xdg-open can't give a terminal program one);
    // everything else to its default app.
    if (["code", "nix", "md", "txt"].includes(F.kindName(entry)) && localPath(entry.uri)) { edit(entry); return; }
    Quickshell.execDetached(["xdg-open", entry.uri]);
    say("arrow-square-out", "opening " + entry.name);
  }

  // The folder's path, for programs that can't take a URI.
  function localPath(target) { return target.indexOf("file://") === 0 ? F.pathOf(target) : ""; }

  // Run a program: straight away (a window of its own, for apps), in a terminal that waits
  // for you to read the output (scripts), or through appimage-run (AppImages on NixOS).
  function run_(entry, how) {
    const path = localPath(entry.uri), dir = localPath(uri);
    if (!path || !dir) { say("warning", "only programs on this computer can be run"); return; }
    if (how === "terminal") {
      Quickshell.execDetached({
        command: ["ghostty", "--working-directory=" + dir, "-e", "sh", "-c",
                  "\"$0\"; s=$?; echo; echo \"[exited with $s · press Enter to close]\"; read _", path],
        workingDirectory: dir });
    } else {
      Quickshell.execDetached({ command: how === "appimage" ? ["appimage-run", path] : [path], workingDirectory: dir });
    }
    say("play-circle", "running " + entry.name);
  }

  function terminal(folder) {
    const dir = localPath(folder ? folder.uri : uri);
    if (!dir) { say("warning", "no terminal here: not a folder on this computer"); return; }
    Quickshell.execDetached(["ghostty", "--working-directory=" + dir]);
  }

  function edit(entry) {
    if (!entry || entry.dir) return;
    const path = localPath(entry.uri), dir = localPath(uri);
    if (!path || !dir) { say("warning", "micro can only open files on this computer"); return; }
    Quickshell.execDetached(["ghostty", "--working-directory=" + dir, "-e", "micro", path]);
  }
}
