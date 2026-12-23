import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import ".."
import "../widgets"
import "Files.js" as F

// The window: toolbar, sidebar, list and status bar, and every key. What
// collapses as it narrows is F.breakpoints (as drawn in the design).
FloatingWindow {
  id: win
  // An app asked for a file: the portal backend (coel_portal.py) starts this window with the
  // request as JSON in COEL_FILES_PICK and waits for the answer in the file it names.
  readonly property var request: { try { return JSON.parse(Quickshell.env("COEL_FILES_PICK") || "null"); } catch (e) { return null; } }
  readonly property string pickTitle: !request ? "" : request.title || ({ open: "Open a file", folder: "Choose a folder", save: "Save as", savefiles: "Save files in" })[request.mode] || "Choose"
  title: request ? "Choose ─ " + pickTitle : "Files ─ " + (browser.uri ? F.label(browser.uri, browser.home) : "")
  implicitWidth: 1200
  implicitHeight: 800
  color: Pal.base
  onVisibleChanged: if (!visible) Qt.quit()

  readonly property var bp: F.breakpoints(width)

  // ---- picking (see PickBar.qml) ----
  FileView {
    id: answerFile
    path: win.request ? win.request.result : ""
    onSaved: Qt.quit()
    onSaveFailed: Qt.quit()
  }
  function pickAnswer(uris) {
    answerFile.setText(JSON.stringify({ uris: uris, filter: browser.chooser ? browser.chooser.filter : -1 }));
    quitSoon.start();   // if saving never reports
  }
  Timer { id: quitSoon; interval: 2000; onTriggered: Qt.quit() }
  function pickAccept() {
    const c = browser.chooser;
    if (!c) return;
    const uris = F.pickResult(c, browser.targets(), browser.uri, pickBar.name);
    if (!uris) return;
    // Saving over something: ask first. (The names that are already in this folder.)
    const here = browser.entries.map(e => e.name);
    const taken = c.mode === "save" ? here.filter(n => n === pickBar.name)
      : c.mode === "savefiles" && uris.every(u => F.sameFolder(F.parent(u), browser.uri)) ? (c.names || []).filter(n => here.indexOf(n) >= 0) : [];
    if (taken.length) browser.ask("Replace " + (taken.length === 1 ? "“" + taken[0] + "”" : F.plural(taken.length, "file")) + "?",
      "That is already in this folder; saving replaces it.", "Replace", () => win.pickAnswer(uris));
    else pickAnswer(uris);
  }
  Connections { target: browser; function onChosen() { win.pickAccept(); } }
  Component.onCompleted: if (request) browser.chooser = request

  // ---- the right-click menu (its look is ContextMenu.qml; what is in it, Files.js) ----
  property var menu: null     // { kind, entry, items, sub, subItems, at, subAt, inSub, x, y }

  function menuState(entry) {
    return { entry: entry, count: browser.markedCount, size: browser.targetsSize,
      clip: browser.clip ? { n: browser.clip.uris.length } : null, hidden: browser.hidden, view: browser.view,
      sort: browser.sortKey, inTrash: browser.inTrash, trashCount: browser.trash.count,
      removable: !!entry && entry.removable === true, mounted: entry ? entry.mounted : undefined,
      driveKind: entry && entry.kind ? entry.kind : undefined, gvfs: !!entry && entry.gvfs === true, state: entry ? entry.state : undefined, connectable: !!entry && entry.connectable === true,
      runnable: F.runnable(entry) && browser.uri.indexOf("file://") === 0, appimage: !!entry && F.isAppImage(entry.name),
      isText: !!entry && typeof entry.name === "string" && ["code", "nix", "md", "txt"].includes(F.kindName(entry)),
      archive: entry && F.isArchive(entry) && browser.uri.indexOf("file://") === 0 ? F.archiveStem(entry.name) : "",
      local: browser.uri.indexOf("file://") === 0, noTrash: !F.hasTrash(browser.uri) };
  }

  function openMenu(kind, entry, sx, sy) {
    const at = keys.mapFromItem(null, sx, sy);
    menu = { kind: kind, entry: entry, items: F.menuItems(kind, menuState(entry)), sub: "", subItems: [], at: -1, subAt: -1, inSub: false, x: at.x, y: at.y };
  }

  // Properties of the selection, or of this folder when nothing is selected.
  function showProps(entries) {
    browser.openProps(entries.length ? entries : [{ uri: browser.uri, name: F.label(browser.uri, browser.home), dir: true }]);
  }

  // The disk usage modal lives in the main shell (du/DiskModal.qml).
  function analyze(uri) {
    const path = browser.localPath(uri);
    if (path) Quickshell.execDetached(["quickshell", "ipc", "-p", Quickshell.env("HOME") + "/.nixos/home/quickshell", "call", "diskusage", "scan", path]);
  }

  function closeMenu() {
    menu = null;
    keys.forceActiveFocus();
  }

  function showSub(name, focusFirst) {
    const items = F.menuSub(name, menuState(menu.entry));
    menu = Object.assign({}, menu, { sub: name, subItems: items, subAt: focusFirst ? F.menuStep(items, -1, 1) : -1, inSub: !!focusFirst });
  }

  function menuOver(index, inSub) {
    if (inSub) { menu = Object.assign({}, menu, { subAt: index, inSub: true }); return; }
    const item = menu.items[index];
    if (item.sub) { if (menu.sub !== item.sub) showSub(item.sub, false); menu = Object.assign({}, menu, { at: index, inSub: false }); }
    else menu = Object.assign({}, menu, { at: index, sub: "", subItems: [], subAt: -1, inSub: false });
  }

  function pick(item) {
    if (item.sub) { showSub(item.sub, true); return; }
    runAction(item.act);
  }

  function runAction(act) {
    const e = menu ? menu.entry : null;
    closeMenu();
    const paths = () => browser.targets().map(t => browser.localPath(t.uri)).filter(p => p !== "").join("\n");
    if (act === "open") browser.open(e);
    else if (act === "look") { if (browser.item) win.looking = true; }
    else if (act === "edit") browser.edit(e);
    else if (act === "terminal") browser.terminal(e && e.dir ? e : null);
    else if (act === "analyze") win.analyze(e && e.dir ? e.uri : browser.uri);
    else if (act === "cut") browser.copy("cut");
    else if (act === "copy") browser.copy("copy");
    else if (act === "copypath") { const p = paths(); if (p) { Quickshell.execDetached(["wl-copy", "--", p]); browser.say("link-simple", "path copied"); } }
    else if (act === "rename") browser.startRename();
    else if (act === "openwith") browser.openWithAsk(e);
    else if (act === "extracthere") browser.extract("here");
    else if (act === "extractto") browser.extract("folder");
    else if (act === "bulk") browser.bulkOpen();
    else if (act === "run") browser.run_(e, "direct");
    else if (act === "runterm") browser.run_(e, "terminal");
    else if (act === "runappimage") browser.run_(e, "appimage");
    else if (act === "mount") browser.mountDrive(e);
    else if (act === "connect") browser.connectNetwork(e);
    else if (act === "go") browser.go(e.uri, { enter: true });
    else if (act === "folderterminal") browser.terminal({ uri: e.uri });
    else if (act === "folderprops") win.showProps([{ uri: e.uri, name: e.name || e.label, dir: true }]);
    else if (act === "eject") browser.eject(e);
    else if (act === "restore") browser.restoreSelected();
    else if (act === "restoreall") browser.restoreAll();
    else if (act === "purge") browser.askPurge();
    else if (act === "emptytrash") browser.askEmptyTrash();
    else if (act === "props") win.showProps(e === null && browser.markedCount === 0 ? [] : browser.targets());
    else if (act === "trash") browser.trashTargets();
    else if (act === "paste") browser.paste();
    else if (act === "pasteinto") browser.paste(e.uri);
    else if (act === "newfolder") browser.create("folder");
    else if (act === "newfile") browser.create("file");
    else if (act === "selectall") browser.markAll();
    else if (act === "hidden") browser.hidden = !browser.hidden;
    else if (act.indexOf("sort:") === 0) browser.setSort(act.slice(5));
    else if (act.indexOf("view:") === 0) browser.view = act.slice(5);
  }

  readonly property bool columns: browser.view === "columns"
  // Columns view: the preview is its last column. Otherwise the pane is on by
  // default only when there is room for it, and p overrides. It always takes its
  // own width (the files reflow beside it) and never covers anything.
  property bool looking: false     // quick look is open
  readonly property bool propsOpen: browser.props !== null
  readonly property bool modal: looking || propsOpen || browser.openWith !== null || browser.confirm !== null || browser.bulk !== null || browser.connectDialog !== null || browser.asking !== null   // nothing under a modal takes input
  onLookingChanged: keys.forceActiveFocus()
  property var previewChoice: null
  readonly property bool previewOn: !bp.tiny && (columns || (previewChoice === null ? bp.wide : previewChoice))

  // for the Loader's components, where "browser" would mean their own property
  readonly property var files: browser

  Browser {
    id: browser
    previewing: win.previewOn || win.looking
    wantParent: win.columns && !win.bp.compact
    onSaid: (icon, text, ms) => toast.show(icon, text, ms)
    onRenamingChanged: if (renaming === "") keys.forceActiveFocus()
  }

  Item {
    id: keys
    anchors.fill: parent
    focus: true

    property bool filtering: false
    property bool going: false      // after ctrl G
    property string typed: ""       // letters typed to jump to a name; forgotten after a pause
    property int typeStart: -1
    Timer { id: typeReset; interval: 1000; onTriggered: keys.typed = "" }

    Connections {
      target: browser
      function onUriChanged() { keys.filtering = false; keys.going = false; keys.typed = ""; win.looking = false; }
      // The dialog took the keyboard with it; get it back when it is answered.
      function onConflictChanged() { keys.forceActiveFocus(); }
      function onSidebarMenuAsked(kind, data, x, y) { win.openMenu(kind, data, x, y); }
      function onMenuAsked(entry, index, x, y) {
        if (!entry) { win.openMenu("empty", null, x, y); return; }
        if (!browser.isMarked(entry.uri)) browser.moveTo(index);   // several marked: the menu is for all of them
        const kind = browser.markedCount > 1 ? "multi" : entry.dir ? "folder" : "file";
        win.openMenu(kind, kind === "multi" ? null : entry, x, y);
      }
    }

    readonly property bool grid: browser.view === "grid"
    // how far up / down moves
    readonly property int row: grid ? browser.perRow : 1
    function page() { return grid ? row * Math.max(1, Math.floor(body.height / 180)) : Math.max(1, Math.floor(body.height / 30) - 2); }

    // Typing a name selects the first item that starts with it, like a desktop file manager.
    function typeSelect(ch) {
      if (typed === "") typeStart = browser.current;
      typed += ch;
      typeReset.restart();
      const at = F.typeTarget(browser.shown.map(x => x.name), typed, browser.current, typeStart);
      if (at >= 0) browser.moveTo(at);
    }

    Keys.onPressed: (e) => {
      e.accepted = true;
      const ctrl = e.modifiers & Qt.ControlModifier, alt = e.modifiers & Qt.AltModifier;
      if (e.modifiers & Qt.MetaModifier) { e.accepted = false; return; }
      // Connecting to a server: the dialogs take their own keys; if focus is elsewhere, Escape still backs out.
      if (browser.asking || browser.connectDialog) {
        if (e.key === Qt.Key_Escape) { if (browser.asking) browser.stopConnect(); else browser.connectClose(); }
        else e.accepted = false;
        return;
      }

      // A question that can't be taken back: Escape or Enter says no, Delete says yes.
      if (browser.confirm) {
        if (e.key === Qt.Key_Escape || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) browser.answer(false);
        else if (e.key === Qt.Key_Delete) browser.answer(true);
        else e.accepted = false;
        return;
      }

      // Open with: type to narrow, arrows to move, Enter to open, Tab for "always".
      if (browser.openWith) {
        const ow = browser.openWith, apps = ow.apps ? F.appsFor(ow.apps, ow.filter) : [];
        const set = patch => browser.openWith = Object.assign({}, ow, patch);
        if (e.key === Qt.Key_Escape) browser.openWithClose();
        else if (e.key === Qt.Key_Down) set({ sel: Math.min(apps.length - 1, ow.sel + 1) });
        else if (e.key === Qt.Key_Up) set({ sel: Math.max(0, ow.sel - 1) });
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) browser.openWithLaunch(apps[Math.max(0, Math.min(ow.sel, apps.length - 1))]);
        else if (e.key === Qt.Key_Tab) set({ always: !ow.always });
        else if (e.key === Qt.Key_Backspace) set({ filter: ow.filter.slice(0, -1), sel: 0 });
        else if (!(e.modifiers & (Qt.ControlModifier | Qt.AltModifier)) && e.text >= " " && e.text !== "\u007f") set({ filter: ow.filter + e.text, sel: 0 });
        else e.accepted = false;
        return;
      }

      // Properties is modal: Escape or Enter closes it, nothing else does anything.
      if (propsOpen) {
        if (e.key === Qt.Key_Escape || e.key === Qt.Key_Return || e.key === Qt.Key_Enter) browser.closeProps();
        else if (e.key === Qt.Key_C && (e.modifiers & Qt.ControlModifier) && browser.selectionOwner && browser.selectionOwner.selectedText !== "") browser.selectionOwner.copy();
        else e.accepted = false;
        return;
      }

      // The right-click menu: arrows, right/left for the submenu, Enter, Escape.
      if (menu) {
        const list = menu.inSub ? menu.subItems : menu.items, at = menu.inSub ? menu.subAt : menu.at;
        const move = d => menu = Object.assign({}, menu, menu.inSub ? { subAt: F.menuStep(list, at, d) } : { at: F.menuStep(list, at, d) });
        if (e.key === Qt.Key_Down) move(1);
        else if (e.key === Qt.Key_Up) move(-1);
        else if (e.key === Qt.Key_Right) { if (!menu.inSub && at >= 0 && menu.items[at].sub) showSub(menu.items[at].sub, true); }
        else if (e.key === Qt.Key_Left) { if (menu.inSub) menu = Object.assign({}, menu, { inSub: false, subAt: -1 }); else closeMenu(); }
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { if (at >= 0) pick(list[at]); }
        else if (e.key === Qt.Key_Escape) { if (menu.inSub) menu = Object.assign({}, menu, { inSub: false, subAt: -1, sub: "", subItems: [] }); else closeMenu(); }
        else e.accepted = false;
        return;
      }
      if (!looking && (e.key === Qt.Key_Menu || (e.key === Qt.Key_F10 && (e.modifiers & Qt.ShiftModifier)))) {
        const here = body.mapToItem(null, 80, 50);
        const kind = !browser.item ? "empty" : browser.markedCount > 1 ? "multi" : browser.item.dir ? "folder" : "file";
        openMenu(kind, kind === "multi" || kind === "empty" ? null : browser.item, here.x, here.y);
        return;
      }

      // A name is taken: only the answer matters.
      if (browser.conflict) {
        if (e.text === "r") browser.resolveConflict("replace", dialog.everywhere);
        else if (e.text === "k") browser.resolveConflict("keep", dialog.everywhere);
        else if (e.text === "s") browser.resolveConflict("skip", dialog.everywhere);
        else if (e.text === "a") dialog.everywhere = !dialog.everywhere;
        else if (e.key === Qt.Key_Escape) browser.stopJob();
        else e.accepted = false;
        return;
      }
      // Arrow keys and friends move the selection; with shift they stretch it, with ctrl
      // (alone) they move the highlight and leave the marks, with both they add a range.
      const name = { [Qt.Key_Down]: "Down", [Qt.Key_Up]: "Up", [Qt.Key_PageDown]: "PageDown", [Qt.Key_PageUp]: "PageUp",
        [Qt.Key_Home]: "Home", [Qt.Key_End]: "End", [Qt.Key_Left]: "Left", [Qt.Key_Right]: "Right" }[e.key];
      const shift = e.modifiers & Qt.ShiftModifier;
      if (name && !looking && !alt && (ctrl || shift || name !== "Left" && name !== "Right" || grid)) {
        const everything = !ctrl && !shift && browser.markedCount > 1 && browser.markedCount === browser.shown.length;
        const edge = everything ? F.edgeTarget(name, browser.shown.length, grid) : -1;
        const to = edge >= 0 ? edge : F.navTarget(name, browser.current, browser.shown.length, row, page(), grid);
        if (to >= 0) {
          if (ctrl && shift) browser.addRange(to);
          else if (shift) browser.markRange(to);
          else if (ctrl) browser.focusOnly(to);
          else browser.moveTo(to);
        }
        return;   // (left and right with a modifier in the list do nothing, rather than go up a folder)
      }
      if (ctrl) {
        if (looking && ![Qt.Key_C, Qt.Key_W, Qt.Key_Q].includes(e.key)) return;   // quick look is modal
        if (e.key === Qt.Key_Space) { if (browser.item) browser.toggleMark(browser.item, browser.current); }
        else if (e.key === Qt.Key_C && browser.selectionOwner && browser.selectionOwner.selectedText !== "") browser.selectionOwner.copy();   // text selected in a preview
        else if (e.key === Qt.Key_C && !(e.modifiers & Qt.ShiftModifier)) { if (!looking) browser.copy("copy"); }
        else if (e.key === Qt.Key_X) browser.copy("cut");
        else if (e.key === Qt.Key_V) browser.paste();
        else if (e.key === Qt.Key_A) browser.markAll();
        else if (e.key === Qt.Key_F) { browser.filter = ""; filtering = true; }
        else if (e.key === Qt.Key_G) going = true;
        else if (e.key === Qt.Key_H) browser.hidden = !browser.hidden;
        else if (e.key === Qt.Key_S) browser.cycleSort();
        else if (e.key === Qt.Key_T) { if (!browser.chooser) browser.terminal(); }
        else if (e.key === Qt.Key_E) { if (!browser.chooser) browser.edit(browser.item); }
        else if (e.key === Qt.Key_P) { if (!win.columns) win.previewChoice = !win.previewOn; }
        else if (e.key === Qt.Key_1) browser.view = "columns";
        else if (e.key === Qt.Key_2) browser.view = "list";
        else if (e.key === Qt.Key_3) browser.view = "grid";
        else if (e.key === Qt.Key_Z) browser.undo();
        else if (e.key === Qt.Key_R) browser.reload();
        else if (e.key === Qt.Key_L) toolbar.editPath();
        else if (e.key === Qt.Key_W || e.key === Qt.Key_Q) Qt.quit();
        else e.accepted = false;
        return;
      }
      if (alt) {
        if (e.key === Qt.Key_Left) browser.goBack();
        else if (e.key === Qt.Key_Right) browser.goForward();
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) win.showProps(browser.targets());
        else if (e.key === Qt.Key_Up) browser.up();
        else e.accepted = false;
        return;
      }

      // Quick look: the same keys move through the folder, behind it.
      if (looking) {
        if (e.key === Qt.Key_Escape || e.text === " " || e.text === "q") looking = false;
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) { looking = false; browser.open(browser.item); }
        else if (e.key === Qt.Key_Right || e.key === Qt.Key_Down || e.text === "l" || e.text === "j") browser.select(browser.current + 1);
        else if (e.key === Qt.Key_Left || e.key === Qt.Key_Up || e.text === "h" || e.text === "k") browser.select(browser.current - 1);
        else e.accepted = false;
        return;
      }


      if (filtering) {
        if (e.key === Qt.Key_Escape) { filtering = false; browser.filter = ""; }
        else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) filtering = false;
        else if (e.key === Qt.Key_Backspace) browser.filter = browser.filter.slice(0, -1);
        else if (e.text >= " " && e.text !== "\u007f") browser.filter += e.text;
        else e.accepted = false;
        return;
      }

      if (going) {
        going = false;
        const to = { h: "~", d: "~/Downloads", n: "~/.nixos", p: "~/Pictures", D: "~/Documents" }[e.text];
        if (to) { browser.go(F.resolve(to, browser.uri, browser.home)); return; }
        if (e.key === Qt.Key_Shift) { going = true; return; }
      }

      if (e.key === Qt.Key_Escape) {
        typed = "";
        if (browser.markedCount) browser.clearMarks();
        else if (browser.filter) browser.filter = "";
        else if (browser.chooser) Qt.quit();   // asked for a file: Escape is "never mind"
        else if (browser.clip) browser.setClip(null);
      }
      else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter || e.key === Qt.Key_Right) browser.open(browser.item);
      else if (e.key === Qt.Key_Left || e.key === Qt.Key_Backspace) browser.up();
      else if (e.text === " " && typed === "") { if (browser.item) win.looking = true; }
      else if (e.text === "/") { browser.filter = ""; filtering = true; }
      else if (e.key === Qt.Key_Delete) { if (browser.inTrash) browser.askPurge(); else browser.trashTargets(); }
      else if (e.key === Qt.Key_F2) browser.startRename();
      else if (e.key === Qt.Key_F5) browser.reload();
      else if (e.text === "?") help.visible = !help.visible;
      else if (e.text.length === 1 && e.text >= " " && e.text !== "\u007f") typeSelect(e.text);
      else e.accepted = false;
    }

    Toolbar {
      id: toolbar
      enabled: !win.modal
      anchors { left: parent.left; right: parent.right; top: parent.top }
      browser: browser
      compact: win.bp.compact
      previewButton: !win.bp.tiny && !win.columns
      previewOn: win.previewOn
      onPreviewToggled: { win.previewChoice = !win.previewOn; keys.forceActiveFocus(); }
      onDone: keys.forceActiveFocus()
    }

    DragSource { browser: browser }

    Sidebar {
      id: sidebar
      enabled: !win.modal
      anchors { left: parent.left; top: toolbar.bottom; bottom: pickBar.top }
      width: rail ? 52 : F.width(browser.sidebarWidth, F.SIDEBAR, keys.width, 520)
      rail: win.bp.rail
      browser: browser
    }

    // ---- the files ----
    Item {
      id: body
      enabled: !win.modal
      anchors { left: sidebar.right; right: parent.right; top: toolbar.bottom; bottom: pickBar.top }
      anchors.rightMargin: win.previewOn ? preview.width : 0

      // columns view widths, of all that is right of the sidebar
      readonly property real room: keys.width - sidebar.width
      readonly property real parentWidth: win.columns && !win.bp.compact ? Math.round(room * 0.2) : 0
      readonly property real columnWidth: win.bp.tiny ? room : Math.round(room * (win.bp.compact ? 0.46 : win.bp.wide ? 0.28 : 0.33))

      // Columns view: going into a folder or up out of it slides the columns sideways by
      // one column, 180 ms (the design's curve). The selection itself moves instantly.
      // It starts when the new folder is listed, so the old rows don't flash first.
      clip: true
      property real slide: 0
      property real slideFrom: 0
      property string lastUri: ""
      Connections {
        target: browser
        function onUriChanged() {
          const was = body.lastUri;
          body.lastUri = browser.uri;
          if (!win.columns || was === "") { body.slideFrom = 0; return; }
          const step = Math.max(40, body.parentWidth > 0 ? body.parentWidth : body.columnWidth);
          body.slideFrom = F.sameFolder(F.parent(browser.uri), was) ? step : F.sameFolder(F.parent(was), browser.uri) ? -step : 0;
        }
        function onListed() {
          if (body.slideFrom === 0 || browser.loading) return;   // go() lists the old rows at once, then the new ones arrive
          slideAnimation.stop();
          body.slide = body.slideFrom;
          body.slideFrom = 0;
          slideAnimation.start();
        }
      }
      NumberAnimation {
        id: slideAnimation
        target: body
        property: "slide"
        to: 0
        duration: 180
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.2, 0, 0, 1, 1, 1]
      }

      FolderDrop {   // anywhere else in the folder: into the folder itself
        z: -1
        enabled: !browser.inTrash
        browser: browser
        dest: browser.uri
        spring: false
        inset: true
        radius: 8
      }
      TrashBar {
        id: trashBar
        anchors { left: parent.left; right: parent.right; top: parent.top }
        browser: browser
      }
      FlakeBar {
        id: flakeBar
        anchors { left: parent.left; right: parent.right; top: trashBar.bottom }
        browser: browser
        compact: win.bp.compact
      }
      ParentColumn {
        id: above
        visible: width > 0
        anchors { left: parent.left; top: flakeBar.bottom; bottom: parent.bottom }
        width: body.parentWidth
        transform: Translate { x: body.slide }
        browser: browser
        onTouched: keys.forceActiveFocus()
      }
      Loader {
        anchors { left: above.right; right: parent.right; top: flakeBar.bottom; bottom: parent.bottom }
        transform: Translate { x: body.slide }
        sourceComponent: keys.grid ? gridView : listView
      }
      Component {
        id: listView
        FileList { browser: win.files; bp: win.bp; bare: win.columns; onTouched: keys.forceActiveFocus() }
      }
      Component {
        id: gridView
        FileGrid { browser: win.files; bp: win.bp; onTouched: keys.forceActiveFocus() }
      }
    }

    PreviewPane {
      id: preview
      enabled: !win.modal
      keyTarget: keys
      visible: win.previewOn
      anchors { right: parent.right; top: toolbar.bottom; bottom: pickBar.top }
      width: win.columns ? body.room - body.parentWidth - body.columnWidth : F.width(browser.previewWidth, F.PREVIEW, body.room, 320)
      browser: browser
      onTouched: keys.forceActiveFocus()
    }

    // ---- dividers: drag to resize, double-click for the usual width ----
    DividerHandle {
      enabled: !win.modal
      visible: !win.bp.rail
      x: sidebar.width - width / 2
      anchors { top: toolbar.bottom; bottom: pickBar.top }
      value: browser.sidebarWidth
      range: F.SIDEBAR
      room: keys.width - 520
      onMoved: v => browser.sidebarWidth = v
      onFinished: browser.saveState()
      onReset: { browser.sidebarWidth = F.SIDEBAR.fallback; browser.saveState(); }
    }
    DividerHandle {
      enabled: !win.modal
      visible: win.previewOn && !win.columns
      x: preview.x - width / 2
      anchors { top: toolbar.bottom; bottom: pickBar.top }
      grows: -1
      value: browser.previewWidth
      range: F.PREVIEW
      room: body.room - 320
      onMoved: v => browser.previewWidth = v
      onFinished: browser.saveState()
      onReset: { browser.previewWidth = F.PREVIEW.fallback; browser.saveState(); }
    }

    // what letting go of a drag would do
    Rectangle {
      visible: browser.dropText !== ""
      z: 20
      anchors { horizontalCenter: parent.horizontalCenter; bottom: pickBar.top; bottomMargin: 12 }
      width: dropLabel.implicitWidth + 28
      height: 30
      radius: 8
      color: Pal.base
      border { width: 1; color: Pal.blue }
      Mono { id: dropLabel; anchors.centerIn: parent; text: browser.dropText; textFormat: Text.PlainText; color: Pal.subtext1 }
    }

    PickBar {
      id: pickBar
      anchors { left: parent.left; right: parent.right; bottom: status.top }
      browser: browser
      compact: win.bp.compact
      onAccepted: win.pickAccept()
      onCancelled: Qt.quit()
    }

    StatusBar {
      id: status
      enabled: !win.modal
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
      browser: browser
      compact: win.bp.compact
      going: keys.going
    }

    // ---- quick look ----
    Item {
      id: look
      anchors.fill: parent
      visible: opacity > 0
      opacity: win.looking ? 1 : 0
      z: 20
      Behavior on opacity { NumberAnimation { duration: win.looking ? 200 : 140 } }

      Rectangle { anchors.fill: parent; color: Qt.alpha(Pal.scrim, 0.62) }
      // The modal takes every kind of mouse input: clicks close it, nothing reaches the files.
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        hoverEnabled: true
        onClicked: win.looking = false
        onWheel: wheel => wheel.accepted = true
      }

      Rectangle {
        anchors.centerIn: parent
        width: Math.min(keys.width - 80, 980)
        height: Math.max(260, keys.height - 140)
        scale: win.looking ? 1 : 0.97
        Behavior on scale { NumberAnimation { duration: win.looking ? 200 : 140; easing.type: Easing.OutCubic } }
        radius: 16
        color: Pal.base
        border { width: 1; color: Pal.surface2 }
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; hoverEnabled: true; onWheel: wheel => wheel.accepted = true }   // clicks inside don't close it

        RowLayout {
          id: lookHead
          anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: 18; rightMargin: 18; topMargin: 14 }
          spacing: 8
          Mono { text: "←"; color: Pal.overlay1 }
          Mono { text: "quick look"; color: Pal.blue; font.weight: Font.Medium }
          Mono { text: "→"; color: Pal.overlay1 }
          Mono { text: browser.current + 1 + " / " + browser.shown.length; color: Pal.overlay1 }
          Item { Layout.fillWidth: true }
          Mono { text: "space or esc closes · ⏎ opens"; color: Pal.overlay1 }
        }
        PreviewPane {
          anchors { left: parent.left; right: parent.right; top: lookHead.bottom; bottom: parent.bottom; topMargin: 2; bottomMargin: 4 }
          browser: browser
          keyTarget: keys
          edge: false
        }
      }
    }

    ContextMenu {
      anchors.fill: parent
      z: 25
      menu: win.menu
      onPicked: item => win.pick(item)
      onOver: (index, inSub) => win.menuOver(index, inSub)
      onDismissed: win.closeMenu()
    }

    PropertiesDialog {
      id: properties
      anchors.fill: parent
      z: 28
      browser: browser
      keyTarget: keys
    }

    BulkRenameDialog {
      anchors.fill: parent
      z: 29
      browser: browser
      onClosed: keys.forceActiveFocus()
    }

    OpenWithDialog {
      anchors.fill: parent
      z: 27
      browser: browser
    }

    ConfirmDialog {
      anchors.fill: parent
      z: 31
      browser: browser
    }

    ConnectDialog {
      anchors.fill: parent
      z: 32
      browser: browser
      onClosed: keys.forceActiveFocus()
    }

    AskDialog {
      anchors.fill: parent
      z: 33
      browser: browser
      onClosed: keys.forceActiveFocus()
    }

    ConflictDialog {
      id: dialog
      anchors.fill: parent
      z: 30
      browser: browser
    }

    // ---- keys ----
    Rectangle {
      id: help
      visible: false
      anchors { right: parent.right; bottom: pickBar.top; margins: 12 }
      width: helpColumn.width + 32
      height: helpColumn.height + 24
      radius: 16
      color: Pal.base
      border { width: 1; color: Pal.surface2 }
      Column {
        id: helpColumn
        x: 16; y: 12
        spacing: 4
        Repeater {
          model: [["type a name", "jump to it"], ["↑ ↓ ← →", "move; after ctrl A, to first / last"], ["⏎ →", "open"], ["← ⌫", "out"], ["space", "quick look (arrows move on)"], ["ctrl click", "mark one"], ["shift click", "mark everything between"], ["ctrl shift click", "add that range"],
            ["shift ↑ ↓ ← →", "stretch the selection"], ["ctrl ↑ ↓ ← →", "move, keep the marks"], ["ctrl space", "mark or unmark"], ["ctrl A", "mark all"],
            ["click empty space", "select nothing"],
            ["ctrl C X V", "copy, cut, paste"], ["Delete", "to Trash"], ["ctrl Z", "undo"], ["F2", "rename"], ["right-click  menu key", "menu: new file, new folder…"], ["alt ⏎", "properties"], ["alt ← →", "back / forward"], ["ctrl 1 2 3", "columns, list, grid"], ["ctrl P", "preview pane"],
            ["ctrl G h d n p D", "home, Downloads, .nixos, Pictures, Documents"], ["ctrl L", "type a path"], ["/  ctrl F", "filter"],
            ["ctrl H", "hidden files"], ["ctrl S", "cycle sort"], ["ctrl T", "terminal here"], ["ctrl E", "edit in micro"],
            ["ctrl R  F5", "read again"], ["ctrl W", "close"], ["?", "this list"]]
          Row {
            required property var modelData
            spacing: 12
            Mono { width: 90; text: parent.modelData[0]; color: Pal.yellow }
            Mono { text: parent.modelData[1] }
          }
        }
      }
    }

    // ---- toast ----
    Rectangle {
      id: toast
      function show(icon, text, ms) {
        toastIcon.name = icon;
        toastText.text = text;
        toastTimer.interval = ms || 2600;
        up = true;
        toastTimer.restart();
      }
      property bool up: false
      visible: opacity > 0
      opacity: up ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: 140 } }
      anchors { horizontalCenter: parent.horizontalCenter; bottom: pickBar.top; bottomMargin: 18 }
      width: Math.min(toastRow.implicitWidth + 32, parent.width - 40)
      height: 38
      radius: 10
      color: Pal.base
      border { width: 1; color: Pal.surface2 }
      Row {
        id: toastRow
        x: 16
        anchors.verticalCenter: parent.verticalCenter
        spacing: 10
        PhIcon { id: toastIcon; name: "arrow-square-out"; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 14; color: Pal.blue }
        Mono {
          id: toastText
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, toast.parent.width - 96)
          elide: Text.ElideMiddle
          textFormat: Text.PlainText
        }
      }
      Timer { id: toastTimer; interval: 2600; onTriggered: toast.up = false }
    }
  }
}
