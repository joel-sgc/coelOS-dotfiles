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
    stateFile.setText(F.writeState({ view: view, sidebar: sidebarWidth, preview: previewWidth }));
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
  signal said(string icon, string text)

  Process {
    id: helper
    command: [Quickshell.env("COEL_FILES_HELPER") || "coel-files-helper"]
    running: true
    stdinEnabled: true
    onStarted: {
      browser.send({ op: "places", paths: ["~", "~/.nixos", "~/Downloads", "~/Documents", "~/Pictures", "~/Projects"] });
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
    if (m.event === "preview") { if (m.req === previewRequest) preview = m; return; }
    if (m.event === "git") { if (m.req === gitRequest) repo = m.repo; return; }
    if (m.event === "thumb") { thumbs[m.uri] = m.thumb; Qt.callLater(thumbsMoved); return; }
    if (m.slot === "parent") { if (m.req === parentRequest) parentEntries = m.event === "listing" ? m.entries : []; return; }
    if (m.req !== request) { if (m.req === null) console.warn("files: " + m.message); return; }
    if (m.event === "error") {
      const parent = F.parent(uri);
      if (m.code === "not-folder" && fileAsked && parent) { fileAsked = false; go(parent, { history: false, select: uri }); }
      else fail(m.code, m.message);
      return;
    }
    loading = false;
    failure = null;
    free = m.free;
    entries = m.entries;
    fileAsked = false;
    refresh(m.refresh);
    askGit();
  }

  function refresh(keepScroll) {
    const list = F.view(entries, { hidden: hidden, filter: filter, sort: sortKey, dir: sortDir });
    const i = F.reselect(list, selected, current);
    shown = list;
    current = i;
    // While a listing is on its way, remember what should be selected in it.
    if (!loading) selected = i >= 0 ? list[i].uri : "";
    listed(keepScroll);
  }

  onHiddenChanged: refresh(true)
  onFilterChanged: refresh(false)
  onSortKeyChanged: refresh(false)
  onSortDirChanged: refresh(false)

  // ----- moving around -----

  function go(target, options) {
    const o = options || {};
    if (!target) return;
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
    filter = "";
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

  function select(index) {
    if (!shown.length) return;
    current = Math.max(0, Math.min(shown.length - 1, index));
    selected = shown[current].uri;
  }

  function sortBy(key) {
    if (sortKey === key) sortDir = -sortDir;
    else { sortDir = 1; sortKey = key; }
  }

  function cycleSort() {
    sortDir = 1;
    sortKey = F.SORTS[(F.SORTS.indexOf(sortKey) + 1) % F.SORTS.length];
  }

  // ----- opening -----

  function open(entry) {
    if (!entry) return;
    if (entry.dir) { go(entry.uri); return; }
    // Text goes to micro in Ghostty (xdg-open can't give a terminal program one);
    // everything else to its default app.
    if (["code", "nix", "md", "txt"].includes(F.kindName(entry)) && localPath(entry.uri)) { edit(entry); return; }
    Quickshell.execDetached(["xdg-open", entry.uri]);
    said("arrow-square-out", "opening " + entry.name);
  }

  // The folder's path, for programs that can't take a URI.
  function localPath(target) { return target.indexOf("file://") === 0 ? F.pathOf(target) : ""; }

  function terminal(folder) {
    const dir = localPath(folder ? folder.uri : uri);
    if (!dir) { said("warning", "no terminal here: not a folder on this computer"); return; }
    Quickshell.execDetached(["ghostty", "--working-directory=" + dir]);
  }

  function edit(entry) {
    if (!entry || entry.dir) return;
    const path = localPath(entry.uri), dir = localPath(uri);
    if (!path || !dir) { said("warning", "micro can only open files on this computer"); return; }
    Quickshell.execDetached(["ghostty", "--working-directory=" + dir, "-e", "micro", path]);
  }
}
