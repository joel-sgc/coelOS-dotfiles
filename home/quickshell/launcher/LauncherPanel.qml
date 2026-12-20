import QtQuick
import ".."
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

import "../sysPanel/Phosphor.js" as Phosphor
import "../sysPanel/Calc.js" as Calc
import "../sysPanel/Convert.js" as Convert
import "Match.js" as Match
import "Actions.js" as Actions
import "../share/Share.js" as Share
import "backends"
import "../modes"
import "../services"
import "../island/Job.js" as Job
import "../widgets"

// ===== LAUNCHER PANEL =====
// Content for Launcher.qml's Spotlight overlay -- ported from the "Spotlight"
// block in "Quickshell Example/Quickshell Bar.dc.html" (search row, category
// chips, list+preview, footer), with real content in place of that mock's
// generic Arch placeholders (the real rofi-based menu system this replaced
// is gone; see home/quickshell/STATUS.md's "Launcher" section instead).
//
// Moved out of sysPanel/dropdowns/ into its own top-level launcher/ folder
// (2026-09-27, at the user's request) -- this was never a dropdown (those
// anchor under a bar button; this is a full-screen modal owned by
// Launcher.qml), and by the time it grew clipboard/emoji/ssh/calculator/
// toggle support it had become a single ~1500-line file mixing six
// largely-independent backends with the actual search/selection/UI logic.
// Non-visual backends (apps/ssh/clipboard-list/emoji/toggles/currency) now
// live in launcher/backends/ as their own small Item-based components,
// instantiated below by id (apps/ssh/clipboard/emoji/toggles/currency) --
// this file keeps only the state and logic that's genuinely about being
// *the launcher screen*: category/search construction, fuzzy matching,
// selection, keyboard handling, and the visual tree itself. The one
// exception is the clipboard *live preview* mechanism (real decoded
// content shown as you move selection) -- it stays here rather than in
// ClipboardBackend.qml because it's tightly coupled to this file's own
// `list`/`selIndex` state and drives preview-panel UI directly; splitting
// it out would trade a small win for a lot of forwarding-property
// indirection with nothing real to show for it.
//
// The preview panel takes either an icon glyph or an image (`previewImage`
// on each row) -- app search results are the first real use of that (via
// Quickshell.iconPath resolving each entry's real Icon= value).
Item {
  id: panelRoot

  // Convert.js/Share.js can't import the Pal singleton themselves (pragma
  // library scripts can't `import` at all -- confirmed live on
  // island/Parts.js), so the active palette comes in through these two
  // setters instead, same pattern as island/IslandEngine.qml.
  Component.onCompleted: {
    Convert.setPalette({ from: Pal.subtext1, to: Pal.yellow, note: Pal.overlay2, source: Pal.overlay1 });
    Share.setPalette({
      localsend: Pal.teal, quickshare: Pal.green, airdrop: Pal.blue,
      image: Pal.mauve, pdf: Pal.red, archive: Pal.peach, file: Pal.subtext1,
    });
  }

  property color fgColor: Pal.subtext1
  property color mutedColor: Pal.overlay1
  property color hoverColor: Pal.surface2
  property color bgColor: Pal.base
  property var colors: [Pal.blue, Pal.red, Pal.yellow, Pal.green, Pal.mauve]
  // Threaded down to TogglesBackend only -- repoints its "Do not disturb"
  // toggle at the real NotificationsBackend instead of `makoctl`.
  property var notifications: null
  property bool panelOpen: false
  // Set (via Launcher.qml/shell.qml) right before panelOpen flips true when
  // opened through openCategoryRequested (super+V) -- jumps straight to
  // that category instead of leaving catIndex wherever it last was. Empty
  // string (the plain-toggle case) leaves catIndex untouched.
  property string requestedCategory: ""
  // A live-bound restriction on what fuzzyList() searches at all (not a
  // one-time jump like requestedCategory above -- stays in effect for as
  // long as the launcher's open this way). "" = normal search across
  // everything; "emoji" (super+., openEmoji) = emoji results only, no
  // categories/apps/clipboard/calculator. General mechanism, one concrete
  // value wired up so far -- see fuzzyList()'s early-return branch.
  property string searchScope: ""

  signal closeRequested()
  signal openPanelRequested(string name)

  // ----- backends -----
  AppsBackend { id: apps }
  SshBackend { id: ssh }
  ClipboardBackend { id: clipboard }
  EmojiBackend { id: emoji }
  TogglesBackend { id: toggles; notifications: panelRoot.notifications }
  CurrencyBackend { id: currency }

  // Hoisted to Launcher.qml's Scope (one shared instance, not one per
  // screen) rather than owned here directly: the launcher categories below
  // that open these (sshKeygen/themes/fpEnroll/fpRemove) immediately call
  // closeRequested() right after, in the same action -- with these as
  // direct children of this per-screen LauncherPanel, closing the launcher
  // used to destroy whatever was just told to open, before it ever showed.
  // Threaded in as plain properties; every unqualified reference below
  // (sshKeygenModal.openNew(), fingerprintModal.refresh(), etc.) still
  // resolves the same way it did as a local id.
  property var sshKeygenModal: null
  property var fingerprintModal: null
  property var themesModal: null
  // SshBackend (ssh, below) stays per-screen, so this pushes its data up
  // to the shared modal instead of the other way around -- both screens'
  // ssh.hosts always agree (same ~/.ssh/config), so it doesn't matter
  // which one's LauncherPanel last wrote it.
  Binding {
    target: panelRoot.sshKeygenModal
    property: "existingAliases"
    value: ssh.hosts.map(h => h.name)
    when: panelRoot.sshKeygenModal !== null
  }

  onPanelOpenChanged: if (panelOpen) {
    query = "";
    selIndex = 0;
    catIndex = 0;
    msg = "";
    armedId = "";
    if (requestedCategory !== "") {
      const idx = categories.findIndex(c => c.id === requestedCategory);
      if (idx >= 0) catIndex = idx;
    }
    searchInput.forceActiveFocus();
    // No toggles.refreshDnd() anymore -- dndOn is a plain reactive binding
    // straight off NotificationsBackend now, nothing to manually re-read.
    toggles.refreshMonochrome();
    apps.refresh();
    ssh.refresh();
    clipboard.refresh();
    if (emoji.entries.length === 0) emoji.refresh();
    fingerprintModal.refresh();
    SystemJob.refreshGenerations();
    ShareHub.request({ op: "sources" });
  }

  // ----- system jobs (services/SystemJob, System Jobs board) -----
  function generationItems() {
    const now = new Date();
    return SystemJob.generations.map(g => ({
      id: "gen" + g.generation, genNumber: g.generation, gen: g, label: "gen " + g.generation,
      sub: Job.when(g.date, now) + " · " + g.kind, icon: "clock-counter-clockwise",
      right: g.current ? "● current" : g.booted ? "◆ booted" : g.kernel,
      rightColor: g.current ? colors[3] : g.booted ? colors[2] : mutedColor,
    }));
  }
  function runGeneration(it, shiftHeld, ctrlHeld) {
    const n = it.genNumber;
    if (it.gen.current) { armedId = ""; msg = "generation " + n + " is already running"; return; }
    if (ctrlHeld) {
      SystemJob.loadDiff(n);
      SystemJob.showCard("diff");
      closeRequested();
      return;
    }
    if (!shiftHeld && armedId !== it.id) {
      armedId = it.id;
      const cur = SystemJob.current;
      msg = "press ⏎ again to switch to " + n + (cur && cur.kernel !== it.gen.kernel ? " · kernel differs, reboot to use it" : "");
      return;
    }
    armedId = "";
    SystemJob.start([shiftHeld ? "boot" : "switch", n]);
    closeRequested();
  }

  // ----- category/item data -----
  // Real commands/scripts (coel-* wrappers, home/os-commands.nix) and
  // PowerDropdown.qml's session actions, not the mock's Arch/fuzzel/kitty
  // placeholders.
  // A function, not a static literal -- the toggles category's "right"
  // badges reflect real state (toggles.dndOn etc.), so this has to re-run
  // whenever that changes. Calling it from a property binding (below)
  // still gives normal reactive tracking: QML follows property reads
  // that happen *inside* a called function just as it would inline.
  // Mode picker (modes/Modes.qml): automatic, or one mode by hand until the
  // inferred mode next changes.
  function modeItems() {
    const items = [{ modeSet: "auto", label: "Mode: automatic", icon: "sparkle", groupLabel: "mode",
                     sub: "now " + Modes.info[Modes.inferred].label + (Modes.why && !Modes.manual ? " · " + Modes.why : ""),
                     right: Modes.manual ? "" : "[on]", rightColor: colors[3] }];
    for (const m of Modes.order) {
      const cur = Modes.mode === m;
      items.push({ modeSet: m, label: "Mode: " + Modes.info[m].label, icon: Modes.info[m].icon, groupLabel: "mode",
                   sub: "until things change", right: cur ? (Modes.manual ? "[manual]" : "[auto]") : "",
                   rightColor: cur ? colors[3] : mutedColor });
    }
    return items;
  }

  // ----- share (services/ShareHub, share/ShareModal) -----
  // The device ctrl+⏎ sends to: your first one.
  readonly property var shareRecent: ShareHub.ownDevices.length ? ShareHub.ownDevices[0] : null
  function shareItems() {
    const src = ShareHub.sources, shot = src.shot, clip = src.clipboard;
    const note = ShareHub.demo ? [{ k: "note", v: "demo, nothing is sent", c: colors[2] }] : [];
    const items = [];
    const add = (it) => items.push(Object.assign({ groupLabel: "share", right: "", sendable: true }, it));
    if (shot) add({ id: "shareShot", share: "shot", label: "Share last screenshot", sub: shot.name, icon: "image", right: shot.ago || "",
                    rows: [{ k: "size", v: shot.size }, { k: "taken", v: shot.taken }, { k: "res", v: shot.res }].concat(note) });
    if (clip) add({ id: "shareClip", share: "clipboard", label: "Share clipboard", sub: clip.text, icon: "clipboard-text", right: clip.kind,
                    rows: [{ k: "kind", v: clip.kind }].concat(note) });
    add({ id: "shareFiles", share: "files", label: "Share files…", sub: "pick with the file chooser", icon: "folder-open", rows: note });
    for (const d of ShareHub.ownDevices) {
      const net = Share.TRANSPORTS[ShareHub.via(d)];
      add({ id: "shareTo-" + d.id, share: "", shareDevice: d.id, sendable: false, groupLabel: "recent", label: "Share to " + d.name,
            sub: (net ? net.label : "no network") + " · your device", icon: Share.KIND_ICONS[d.kind] || "device-mobile", right: "›",
            rows: [{ k: "via", v: net ? net.label : "none" }].concat(note) });
    }
    // One switch per network; where something is switched off, ⏎ offers to turn it on.
    for (const net of ["airdrop", "quickshare", "localsend"].filter(n => HostConfig.has(n))) {
      const on = ShareHub.visibility[net] === Share.RECEIVING[net];
      const off = ShareHub.off[net] || "", fix = ShareHub.fixes[net] || "";
      const label = Share.TRANSPORTS[net].label;
      items.push({ id: "shareVisible-" + net, shareToggle: net, shareFix: off && fix ? fix : "", sendable: false, groupLabel: "receiving",
                   label: label + (net === "localsend" ? ": receiving" : ": visible to everyone"),
                   sub: off ? off + (fix ? " · ⏎ " + fix : "") : net === "localsend" ? "receive until turned off" : "receive for 10 min",
                   icon: Share.TRANSPORTS[net].icon, right: off && fix ? "[fix]" : on ? "[on]" : "[ ]",
                   rightColor: off && fix ? colors[2] : on ? colors[3] : mutedColor, rows: note });
    }
    return items;
  }
  function runShare(it, ctrlHeld) {
    if (it.shareToggle) {
      const net = it.shareToggle;
      if (it.shareFix) { ShareHub.fix(net); msg = "→ " + it.shareFix; }
      else ShareHub.setVisibility(net, ShareHub.visibility[net] === Share.RECEIVING[net] ? "off" : Share.RECEIVING[net]);
      return;
    }
    // ctrl+⏎: straight to your first device; the modal shows how it goes.
    if (ctrlHeld && it.sendable && shareRecent) ShareHub.openAndSend(it.share, shareRecent.id);
    else ShareHub.openModal(it.share || "files", it.shareDevice || "");
    closeRequested();
  }

  // The launch tab's pinned rows. Where an installed app is the same program,
  // search shows only the app, which also answers to the shortcut's name.
  readonly property var shortcuts: [
    { label: "Terminal", sub: "ghostty", icon: "terminal-window", right: "", command: ["ghostty"], groupLabel: "shortcuts", shortcut: true },
    { label: "Browser", sub: "zen", icon: "globe", right: "", command: ["zen"], groupLabel: "shortcuts", shortcut: true },
    { label: "Editor", sub: "$EDITOR", icon: "code", right: "", command: ["ghostty", "-e", "micro"], groupLabel: "shortcuts", shortcut: true },
    { label: "Files", sub: "dolphin", icon: "folder", right: "", command: ["dolphin"], groupLabel: "shortcuts", shortcut: true },
  ]
  readonly property var shortcutAliases: Actions.aliases(shortcuts, apps.installed)

  function buildCategories() {
    return [
      { id: "launch", label: "launch", icon: "rocket-launch", items: shortcuts.concat(apps.installed
        .filter(app => !shortcutAliases[Actions.appProgram(app)])
        .slice().sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: "base" }))
        .map(app => ({
          label: app.name, sub: app.comment, icon: "squares-four", right: "",
          previewImage: app.icon ? Quickshell.iconPath(app.icon, "") : "",
          command: app.terminal ? ["ghostty", "-e"].concat(app.argv) : app.argv,
          groupLabel: "applications", browseOnly: true,
        }))) },
      { id: "ssh", label: "ssh", icon: "hard-drives", items: ssh.categoryItems().map(h => Object.assign({}, h, { groupLabel: "hosts" })).concat([
        { id: "sshKeygen", label: "New SSH key", sub: "generate · ssh-keygen", icon: "key", right: "", groupLabel: "tools" },
        { label: "Edit SSH config", sub: "~/.ssh/config", icon: "hard-drives", right: "", command: ["ghostty", "-e", "micro", Quickshell.env("HOME") + "/.ssh/config"], groupLabel: "tools" },
      ]) },
      { id: "actions", label: "actions", icon: "lightning", items: [
        { id: "dnd", label: "Do not disturb", sub: "silence notifications", icon: "bell-slash", right: toggles.dndOn ? "[on]" : "[off]", rightColor: toggles.dndOn ? colors[3] : mutedColor, groupLabel: "toggles" },
        { id: "awake", label: "Keep awake", sub: "inhibit idle & sleep", icon: "coffee", right: toggles.awakeOn ? "[on]" : "[off]", rightColor: toggles.awakeOn ? colors[3] : mutedColor, groupLabel: "toggles" },
        { id: "micmute", label: "Mute microphone", sub: "global input mute", icon: toggles.micMuted ? "microphone-slash" : "microphone", right: toggles.micMuted ? "[on]" : "[off]", rightColor: toggles.micMuted ? colors[3] : mutedColor, groupLabel: "toggles" },
        { id: "monochrome", label: "Monochrome", sub: "grayscale screen shader", icon: "circle-half", right: toggles.monochromeOn ? "[on]" : "[off]", rightColor: toggles.monochromeOn ? colors[3] : mutedColor, groupLabel: "toggles" },
        { id: "eyecandy", label: "Eye candy", sub: "animations, blur, rounding, fancy borders", icon: "sparkle", right: toggles.eyeCandyOff ? "[off]" : "[on]", rightColor: toggles.eyeCandyOff ? mutedColor : colors[3], groupLabel: "toggles" },
      ].concat(modeItems()).concat([
        { label: "Screenshot", sub: "region → clipboard", icon: "selection", right: "print", command: ["coel-screenshot"], groupLabel: "capture" },
        { label: "Screen record", sub: "region → file", icon: "record", right: "", command: ["coel-screenrecord"], groupLabel: "capture" },
        { label: "Color picker", sub: "hex → clipboard", icon: "eyedropper", right: "", command: ["hyprpicker", "-a"], groupLabel: "capture" },
      ]) },
      { id: "convert", label: "convert", icon: "arrows-left-right", items: [
        ["5 km to mi", "length"], ["72 f to c", "temperature"], ["$120 to eur", "currency"],
        ["2.5 gib in mb", "data"], ["90 min to h", "time"], ["100 kmh to mph", "speed"],
        ["3 cups to ml", "volume"], ["180 lb", "bare unit → default"],
        ["255 to hex", "decimal → base"], ["0xFF to bin", "hex → base"], ["0b1010 to dec", "binary → base"],
        ["hello to hex", "text → hex bytes"], ["68656c6c6f to text", "hex bytes → text"],
      ].map(([ex, d]) => ({ label: ex, sub: d, icon: "arrows-left-right", right: "", fill: true })) },
      { id: "math", label: "math", icon: "function", items: [
        ["sqrt16", "square root"], ["root(3)(27)", "nth root"], ["log(2)(1024)", "log base 2"],
        ["5!", "factorial"], ["ncr(10, 3)", "combinations"], ["120 + 15%", "percent of"],
      ].map(([ex, d]) => ({ label: ex, sub: d, icon: "function", right: "", fill: true })) },
      { id: "share", label: "share", icon: "share-fat", items: shareItems(), hidden: !HostConfig.share && !ShareHub.demo },
      { id: "generations", label: "generations", icon: "clock-counter-clockwise", items: generationItems() },
      { id: "system", label: "system", icon: "gear-six", items: [
        { label: "About this system", sub: "fastfetch", icon: "info", right: "", command: ["ghostty", "--class=com.coelos.info", "-e", "bash", "-c", "fastfetch; read -n1 -r"], groupLabel: "about" },
        { id: "themes", label: "Themes", sub: "switch the color palette", icon: "palette", right: "", groupLabel: "about" },
        { id: "diskUsage", label: "Disk usage", sub: "what is using the space", icon: "chart-pie-slice", right: "super+d", groupLabel: "maintenance" },
        { id: "jobRebuild", label: "Rebuild", sub: "nixos-rebuild switch", icon: "arrow-counter-clockwise", right: "", groupLabel: "maintenance" },
        { id: "jobUpdate", label: "Update", sub: "+ upgrade flake inputs", icon: "arrows-clockwise", right: "", groupLabel: "maintenance" },
        { id: "jobPurge", label: "Purge", sub: "preview first", icon: "broom",
          right: SystemJob.estimate ? "~" + SystemJob.estimate.text : "", rightColor: Pal.peach, groupLabel: "maintenance" },
        { id: "jobGenerations", label: "Generations", sub: "switch back", icon: "clock-counter-clockwise",
          right: (SystemJob.generations.length || "") + " ›", groupLabel: "maintenance" },
        { id: "netMap", label: "Network map", sub: "devices on this network", icon: "graph", right: "super+shift+n", groupLabel: "network" },
        { id: "fpEnroll", label: "Enroll fingerprint", sub: "add a finger · fprintd", icon: "fingerprint", right: "", groupLabel: "fingerprints" },
        { id: "fpRemove", label: "Remove fingerprint", sub: "delete enrolled fingers", icon: "trash",
          right: fingerprintModal.listed ? fingerprintModal.enrolled.length + " enrolled" : "", rightColor: mutedColor, groupLabel: "fingerprints" },
      ] },
      { id: "power", label: "power", icon: "power", items: [
        { label: "Lock", sub: "lock the screen", icon: "lock", right: "super+l", command: ["coel-hub", "lock"], groupLabel: "session" },
        { id: "logout", label: "Log out", sub: "end this session", icon: "sign-out", right: "super+m", danger: true, command: ["coel-logout"], groupLabel: "session" },
        { id: "suspend", label: "Suspend", sub: "sleep to RAM", icon: "moon", right: "", danger: true, command: ["systemctl", "suspend"], groupLabel: "power" },
        { id: "reboot", label: "Reboot", sub: "restart the machine", icon: "arrow-clockwise", right: "", danger: true, command: ["systemctl", "reboot"], groupLabel: "power" },
        { id: "poweroff", label: "Shut down", sub: "power off", icon: "power", right: "", danger: true, command: ["systemctl", "poweroff"], groupLabel: "power" },
      ] },
      // Deliberately last: fuzzyList() builds search results by walking
      // `categories` in array order with no score-based sort across
      // categories (only the single best-scoring hit gets pulled to the
      // top as `top: true`), so a category's position here is also its
      // priority in mixed search results. Clipboard history is often long
      // and full of incidental substring hits (a copied line containing
      // "rebuild" was outranking the actual "Rebuild" system command) --
      // last among real categories means every other category's matches
      // sort ahead of it, while still landing before the emoji matches
      // fuzzyList() appends after this loop (so the overall order is:
      // other categories, then clipboard, then emoji).
      //
      // Real browsable category (not search-only like emoji/apps) --
      // clipboard.categoryItems() maps every real cliphist entry, capped
      // only by cliphist's own history size, not by us. The list below
      // is a virtualized ListView specifically so this doesn't mean
      // instantiating hundreds of QML rows at once when this chip is
      // selected with no search query.
      { id: "clipboard", label: "clipboard", icon: "clipboard-text", items: clipboard.categoryItems() },
    ];
  }
  readonly property var categories: buildCategories().filter(c => !c.hidden)

  property string query: ""
  property int catIndex: 0
  property int selIndex: 0
  property string msg: ""
  property bool msgIsArmed: false
  property string armedId: ""
  // Last *global* (screen) cursor position seen by a row's hover handler --
  // see the itemDelegate's onPositionChanged below. listFlick.moving alone
  // didn't fix the scroll-drags-selection bug: Qt Quick treats mouse-wheel
  // scrolling on a Flickable as a direct contentY change, not a drag/flick
  // gesture, so `moving` never actually goes true for it. Comparing global
  // cursor position instead catches the real cause directly -- a row
  // sliding under a *stationary* cursor during scroll still changes that
  // row's local mouse coordinates (since the row itself moved), firing
  // onPositionChanged, even though the cursor never actually moved on
  // screen. Global position is unaffected by the row moving underneath it.
  property point lastHoverGlobalPos: Qt.point(-100000, -100000)
  // Last real calculator result, fed back in as `ans` for the next
  // expression -- Calc.js takes it as a plain argument (no `this.state` to
  // close over the way the mock's calcEval() does it).
  property real ansValue: 0

  // ----- clipboard live preview (real decoded content, not the mangled/
  // truncated list preview -- respects the original text's whitespace and
  // renders real images) -----
  // The two decode Processes are deliberately serialized: never start a
  // new decode while one's still in flight for a previous selection.
  // Rapid arrow-key movement would otherwise mean two `cliphist decode`
  // calls racing to write the *same* temp image file, which could
  // interleave into a corrupted image. Instead, a process that finishes
  // and finds the selection has already moved on (`forLine` no longer
  // matches the live selection) just re-checks and kicks off a fresh
  // decode for wherever the selection actually is now.
  property string clipPreviewLine: ""
  property bool clipPreviewIsImage: false
  property bool clipPreviewLoading: false
  property string clipPreviewText: ""
  property string clipPreviewImagePath: ""
  readonly property string clipPreviewImageFile: "/tmp/quickshell-clip-preview.bin"
  readonly property var currentPreviewItem: list.length > 0 ? list[Math.min(selIndex, list.length - 1)] : null
  onCurrentPreviewItemChanged: {
    updateClipboardPreview(false);
    const cur = currentPreviewItem;
    if (panelOpen && cur && cur.genNumber !== undefined && !cur.gen.current) genDiffDelay.restart();
  }
  // `nvd diff` takes a moment: only for the generation the selection rests on.
  Timer {
    id: genDiffDelay
    interval: 300
    onTriggered: {
      const cur = panelRoot.currentPreviewItem;
      if (cur && cur.genNumber !== undefined) SystemJob.loadDiff(cur.genNumber);
    }
  }

  function updateClipboardPreview(force) {
    const cur = currentPreviewItem;
    if (!cur || cur.clipboardLine === undefined) {
      clipPreviewLine = "";
      clipPreviewText = "";
      clipPreviewImagePath = "";
      clipPreviewIsImage = false;
      clipPreviewLoading = false;
      return;
    }
    if (!force && cur.clipboardLine === clipPreviewLine) return;
    clipPreviewLine = cur.clipboardLine;
    clipPreviewIsImage = !!cur.isImage;
    clipPreviewLoading = true;
    if (cur.isImage) {
      if (clipImageDecodeProc.running) return;
      clipImageDecodeProc.forLine = cur.clipboardLine;
      // Same reset-before-run requirement as ClipboardBackend.copyEntry() --
      // this is exactly the bug that made the preview only ever work for
      // the *first* selection: stdinEnabled was left false from the
      // previous run's onStarted, so every run after the first wrote to a
      // closed stdin and cliphist decode never saw its input.
      clipImageDecodeProc.stdinEnabled = true;
      clipImageDecodeProc.running = true;
    } else {
      if (clipTextDecodeProc.running) return;
      clipTextDecodeProc.forLine = cur.clipboardLine;
      clipTextDecodeProc.stdinEnabled = true;
      clipTextDecodeProc.running = true;
    }
  }
  Process {
    id: clipTextDecodeProc
    property string forLine: ""
    command: ["sh", "-c", "cliphist decode"]
    stdinEnabled: true
    onStarted: { write(forLine + "\n"); stdinEnabled = false; }
    stdout: StdioCollector {
      onStreamFinished: {
        if (clipTextDecodeProc.forLine === panelRoot.clipPreviewLine) {
          panelRoot.clipPreviewText = text;
          panelRoot.clipPreviewLoading = false;
        } else {
          panelRoot.updateClipboardPreview(true);
        }
      }
    }
  }
  Process {
    id: clipImageDecodeProc
    property string forLine: ""
    command: ["sh", "-c", "cliphist decode > " + panelRoot.clipPreviewImageFile]
    stdinEnabled: true
    onStarted: { write(forLine + "\n"); stdinEnabled = false; }
    onExited: {
      if (clipImageDecodeProc.forLine === panelRoot.clipPreviewLine) {
        panelRoot.clipPreviewImagePath = "file://" + panelRoot.clipPreviewImageFile + "?t=" + Date.now();
        panelRoot.clipPreviewLoading = false;
      } else {
        panelRoot.updateClipboardPreview(true);
      }
    }
  }

  // A plain regex heuristic, not the WHATWG URL class -- Qt's JS engine
  // doesn't reliably ship that global, so this stays portable. Rejects
  // anything with whitespace outright (a real URL never has any), then
  // accepts: an explicit scheme (http://, ftp://, ...), a bare IPv4
  // (loose -- doesn't range-check octets, a bogus one just fails to load
  // in zen rather than mis-detecting), "localhost", a dotted hostname
  // with a plausible (2+ letter) TLD, or a single-label LAN-style
  // hostname like "my-server:3000" -- each optionally followed by
  // :port and/or a /path. That last case only counts with an explicit
  // :port attached: that's the one unambiguous signal that distinguishes
  // a deliberate host:port address from a plain one-word search term
  // (and a lookahead requires at least one letter in the label, so a
  // bare numeric pair like "10:30" -- which reads more like a time --
  // doesn't misfire).
  function looksLikeUrl(s) {
    if (!s || /\s/.test(s)) return false;
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(s)) return true;
    if (/^(\d{1,3}\.){3}\d{1,3}(:\d+)?(\/\S*)?$/.test(s)) return true;
    if (/^localhost(:\d+)?(\/\S*)?$/i.test(s)) return true;
    if (/^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}(:\d+)?(\/\S*)?$/i.test(s)) return true;
    return /^(?=[a-z0-9-]*[a-z])[a-z0-9]([a-z0-9-]*[a-z0-9])?:\d+(\/\S*)?$/i.test(s);
  }
  // Local/private hosts default to http:// (dev servers rarely have real
  // TLS); everything else defaults to https://. A URL that already has a
  // scheme is left untouched either way. Checked against just the host
  // portion (before any :port or /path), not the whole string, so e.g.
  // a public "example.com/10.5" path segment can't accidentally match
  // the private-IP prefixes below.
  function normalizeUrl(s) {
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(s)) return s;
    const hostPart = s.split(/[:\/]/)[0];
    const isLocal = /^(localhost|127\.0\.0\.1|0\.0\.0\.0)$/i.test(hostPart)
      || /^10\./.test(hostPart) || /^172\.(1[6-9]|2\d|3[01])\./.test(hostPart) || /^192\.168\./.test(hostPart)
      // No dot at all -- a single-label host like "my-server" is never
      // a real public TLD, so it's almost certainly LAN/local.
      || !hostPart.includes(".");
    return (isLocal ? "http://" : "https://") + s;
  }

  function fuzzyList() {
    const raw = query.trim(), q = raw.toLowerCase();
    const cq = Match.compile(raw);
    // super+. (openEmoji) restricts the whole launcher to emoji-only
    // search -- excludes categories, apps, clipboard, calculator; just
    // emoji, per the user's own "exclude categories on command" request.
    if (searchScope === "emoji") {
      if (!q) {
        // Browsable by default here (unlike emoji reached from the main
        // launcher, which stays search-only) -- safe now that the list is
        // a real virtualized ListView, same as the clipboard tab. Recently
        // *used* (copied, not just scrolled past -- see emoji.recordUsed())
        // emoji are pulled to their own group up top and not duplicated
        // further down; everything else keeps Unicode's own curated
        // group/subgroup order from emoji-test.txt.
        if (emoji.entries.length === 0) return [];
        const recentSet = new Set(emoji.recentChars);
        const recentItems = emoji.recentChars
          .map(ch => emoji.entries.find(e => e.char === ch))
          .filter(e => !!e)
          .map(e => emoji.browseItem(e, "recently used"));
        const restItems = emoji.entries
          .filter(e => !recentSet.has(e.char))
          .map(e => emoji.browseItem(e, e.category));
        return recentItems.concat(restItems);
      }
      let matches = emoji.matches(q).slice(0, 50);
      if (matches.length > 0 && matches[0]) {
        let bi = 0;
        matches.forEach((x, i) => { if (x && matches[bi] && x.score > matches[bi].score) bi = i; });
        if (matches[bi]) {
          matches = [Object.assign({}, matches[bi], { top: true })].concat(matches.filter((_, i) => i !== bi));
        }
      }
      return matches;
    }
    if (!q) {
      const c = categories[Math.min(catIndex, categories.length - 1)];
      return c.items.map(it => Object.assign({}, it, { cat: c.label }));
    }
    // Search bangs -- "@g"/"@ddg"/"@yt" + a query jump straight to a web
    // search in Zen, same "clearly one thing, not a fuzzy match" early
    // return as the emoji-scope/no-query branches above, and deliberately
    // not a real category (buildCategories()/categories): there's nothing
    // to browse without a query, so a chip for it would only ever be empty.
    // The query half is optional in the regex on purpose -- recognize the
    // bang (and show it as the top hit) the moment it's typed, not only
    // once a complete "<bang> <term>" is present, so there's instant
    // feedback that the bang was understood rather than it looking dead
    // until you've also typed a search term.
    const bangMatch = raw.match(/^(@g|@ddg|@yt|@amzn)(?:\s+(.*))?$/i);
    if (bangMatch) {
      const engines = {
        "@g": { label: "Google", url: "https://www.google.com/search?q=" },
        "@ddg": { label: "DuckDuckGo", url: "https://duckduckgo.com/?q=" },
        "@yt": { label: "YouTube", url: "https://www.youtube.com/results?search_query=" },
        "@amzn": { label: "Amazon", url: "https://www.amazon.com/s?k=" },
      };
      const bang = bangMatch[1].toLowerCase();
      const term = (bangMatch[2] || "").trim();
      const engine = engines[bang];
      const hasTerm = term.length > 0;
      // A URL typed after the bang opens directly instead of being
      // searched for -- "@g example.com" should go to example.com, not
      // search Google for the literal text "example.com".
      const termIsUrl = hasTerm && looksLikeUrl(term);
      const openUrl = termIsUrl ? normalizeUrl(term) : "";
      return [{
        label: termIsUrl ? "Open " + term : hasTerm ? "Search " + engine.label + " for “" + term + "”" : "Search " + engine.label + "…",
        sub: termIsUrl ? (openUrl + " → zen") : hasTerm ? (bang + " → zen") : "type a search term, then ⏎",
        icon: termIsUrl ? "globe" : "magnifying-glass", cat: "search", top: true,
        bangPending: !hasTerm,
        command: termIsUrl ? ["zen", openUrl] : hasTerm ? ["zen", engine.url + encodeURIComponent(term)] : null,
      }];
    }
    // A bare URL with no bang at all -- same idea, just not behind @g/
    // @ddg/@yt: typing a plain address opens it directly rather than
    // falling through to the fuzzy app/category search, which would
    // mostly just find nothing for something like "example.com/path".
    if (looksLikeUrl(raw)) {
      const openUrl = normalizeUrl(raw);
      return [{
        label: "Open " + raw,
        sub: openUrl + " → zen", icon: "globe", cat: "search", top: true,
        command: ["zen", openUrl],
      }];
    }
    // "ssh" alone or "ssh <name>" -- the generic per-category matching
    // below already surfaces every host for a bare "ssh" (each item's hay
    // includes its category label), but a combined query like "ssh
    // homelab" doesn't substring-match "homelab coel@... ssh" in that
    // order, so a real host search needs its own branch here, same
    // "recognize the bang immediately, term is optional" shape as the
    // @g/@ddg/@yt bangs above.
    const sshMatch = raw.match(/^ssh(?:\s+(.*))?$/i);
    if (sshMatch) {
      const term = (sshMatch[1] || "").trim();
      // Hosts and the ssh tools (keygen, edit config) both live in the ssh
      // category, so search all of it, not just the hosts.
      const sshItems = categories.find(c => c.id === "ssh").items;
      const tq = Match.compile(term);
      const filtered = term
        ? sshItems.filter(h => Match.score(tq, h.label, h.sub) >= 0)
        : sshItems;
      return filtered.map(h => Object.assign({}, h, { cat: "ssh" }));
    }
    let list = [];
    // Spotlight-style, not rofi-style: installed apps only ever show up
    // here, inside a real search -- there's no "applications" chip to
    // browse, matching "no results until typed" rather than dumping every
    // installed app by default. Matched before categories/clipboard below
    // (insertion order is priority order here -- see the note above the
    // `rows` property) so an app match like "OrcaSlicer" outranks clipboard
    // history containing the same substring, e.g. searching "orca".
    apps.installed.forEach(app => {
      // The best of its own name and any shortcut name it stands for.
      const also = shortcutAliases[Actions.appProgram(app)] || [];
      const score = Math.max(Match.score(cq, app.name, app.comment + " " + also.join(" ")),
                             ...also.map(name => Match.score(cq, name, app.name)));
      if (score < 0) return;
      list.push({
        label: app.name, sub: app.comment, icon: "squares-four",
        previewImage: app.icon ? Quickshell.iconPath(app.icon, "") : "",
        cat: "applications", score,
        command: app.terminal ? ["ghostty", "-e"].concat(app.argv) : app.argv,
      });
    });
    // Every other category, clipboard included -- clipboard search is
    // handled here for free, it's a real category now (see buildCategories()
    // -- deliberately last among categories there, so it sorts after every
    // other category's own matches too), unlike emoji below, which stays a
    // separate, capped, search-only source (thousands of entries is too many
    // to ever browse as a static category list; clipboard's own
    // up-to-hundreds is fine now that the list rendering is virtualized).
    categories.forEach(c => c.items.forEach(it => {
      if (it.browseOnly) return;  // the launch tab's app list; apps are searched above
      if (it.shortcut && shortcutAliases[Actions.program(it.command)]) return;
      const score = Match.score(cq, it.label, it.sub, c.label);
      if (score < 0) return;
      list.push(Object.assign({}, it, { cat: c.label, score }));
    }));
    const emojiMatchList = emoji.matches(q);
    list = list.concat(emojiMatchList.slice(0, 20));
    if (list.length > 0) {
      let bi = 0;
      list.forEach((x, i) => { if (x.score > list[bi].score) bi = i; });
      list = [Object.assign({}, list[bi], { top: true })].concat(list.filter((_, i) => i !== bi));
    }
    // A valid unit/currency conversion or calculator expression always wins
    // the top slot, same as the mock's menuList() -- e.g. typing "5!" or
    // "5 km to mi" shouldn't have to compete with a fuzzy-matched "System"
    // entry for the top-hit spot. Convert wins over calc when both would
    // somehow match (mirrors the mock: `const c = cv ? null : calcEval()`).
    const cv = Convert.evaluate(raw, currency.rates, currency.lastUpdated);
    const c = cv ? null : Calc.evaluate(raw, ansValue);
    if (cv) {
      list = [{
        label: cv.label, sub: cv.sub, icon: "arrows-left-right", cat: "convert · " + cv.domain, conv: cv, top: true,
      }].concat(list.map(x => Object.assign({}, x, { top: false })));
    }
    if (c) {
      list = [{
        label: "= " + c.display, sub: c.pretty, icon: "calculator", cat: "calculator", calc: c, top: true,
      }].concat(list.map(x => Object.assign({}, x, { top: false })));
    }
    return list;
  }
  readonly property var list: fuzzyList()
  readonly property bool hasQuery: query.trim().length > 0

  // Deliberately does NOT embed isSel per-row (used to: `isSel: i ===
  // selIndex`) -- that made this whole array, and therefore the ListView's
  // model, get rebuilt into a brand-new array reference on every selIndex
  // change (e.g. plain mouse hover). Reassigning a ListView's model to a
  // new array identity resets its scroll position, which made the
  // clipboard tab (the first real ListView-backed browsable list) appear
  // to refuse to scroll -- any hover during a scroll gesture snapped it
  // back. Each delegate now reads panelRoot.selIndex directly instead
  // (see itemDelegate's own `isSel` below), so rows only changes when
  // `list` itself does (new search, category switch, refreshed data).
  // Grouped/headered whenever there's a query, OR a scope restriction is
  // active (e.g. emoji-only's browse-all-by-default view, which has no
  // query but still wants "recently used" / per-category headers), OR the
  // browsed category's own items opted into it by setting `groupLabel`
  // (e.g. actions' toggles/capture split) -- same "topper" mechanism as
  // emoji, just triggered by the category's items instead of searchScope.
  // groupLabel lets a caller override the header text away from the
  // plain `cat` field (used for "recently used" vs. real category names)
  // without disturbing the "top hit" convention search results still use.
  readonly property var rows: {
    const out = [];
    let prevGroup = null;
    const grouped = hasQuery || panelRoot.searchScope !== "" || list.some(it => it.groupLabel);
    list.forEach((it, i) => {
      if (grouped) {
        if (it.top) { out.push({ isHeader: true, header: "top hit" }); }
        else {
          const g = it.groupLabel || it.cat;
          if (g !== prevGroup) { out.push({ isHeader: true, header: g }); prevGroup = g; }
        }
      }
      out.push({ isItem: true, idx: i, item: it });
    });
    return out;
  }

  function currentItem() {
    if (list.length === 0) return null;
    return list[Math.min(selIndex, list.length - 1)];
  }
  // ListView has no idea a plain `selIndex` integer even exists -- there's
  // no ListView.currentIndex binding anywhere here, selection is tracked
  // entirely by hand (see the `rows`/isSel comments above for why). That
  // means it never auto-scrolls to follow keyboard navigation on its own;
  // this has to be done explicitly. `rows` interleaves header rows when
  // searching, so selIndex (an index into `list`) isn't always the same
  // as the row index in `rows`/the ListView -- found by matching `idx`.
  // positionViewAtIndex jumps the view instantly, unlike a gradual wheel
  // scroll -- with reuseItems:true that can mean a recycled delegate gets
  // rebound to a completely different row right under a mouse that never
  // moved, and (apparently, empirically -- the mapToGlobal check in the
  // delegate's onPositionChanged doesn't catch every case here the way it
  // does for wheel-scrolling) that can still hijack keyboard-driven
  // selection. Rather than chase the exact internal Qt Quick event path
  // for this one, hover is just flatly suppressed for a short window
  // around any programmatic scroll -- see hoverSuppressTimer/
  // suppressHoverSelect below and in the delegate.
  property bool suppressHoverSelect: false
  Timer {
    id: hoverSuppressTimer
    interval: 250
    onTriggered: panelRoot.suppressHoverSelect = false
  }
  function scrollSelectedIntoView() {
    for (let i = 0; i < rows.length; i++) {
      if (rows[i].isItem && rows[i].idx === selIndex) {
        suppressHoverSelect = true;
        hoverSuppressTimer.restart();
        listFlick.positionViewAtIndex(i, ListView.Contain);
        return;
      }
    }
  }
  function moveSel(delta) {
    if (list.length === 0) return;
    selIndex = Math.max(0, Math.min(list.length - 1, selIndex + delta));
    msg = "";
    scrollSelectedIntoView();
  }
  function moveCat(delta) {
    catIndex = (catIndex + delta + categories.length) % categories.length;
    selIndex = 0;
    msg = "";
    scrollSelectedIntoView();
  }
  function pickCat(i) {
    catIndex = i;
    selIndex = 0;
    msg = "";
    searchInput.forceActiveFocus();
    scrollSelectedIntoView();
  }
  function runItem(it, shiftHeld, ctrlHeld) {
    if (!it) return;
    if (it.genNumber !== undefined) { runGeneration(it, shiftHeld, ctrlHeld); return; }
    if (it.share !== undefined || it.shareToggle) { runShare(it, ctrlHeld); return; }
    if (it.id === "jobRebuild" || it.id === "jobUpdate") {
      SystemJob.start([it.id === "jobRebuild" ? "rebuild" : "update"]);
      closeRequested();
      return;
    }
    if (it.id === "jobPurge") { SystemJob.showCard("purge"); closeRequested(); return; }
    if (it.id === "diskUsage") { closeRequested(); DiskUsage.openModal(); return; }
    if (it.id === "netMap") { closeRequested(); NetScan.openModal(); return; }
    if (it.id === "jobGenerations") {
      query = "";
      pickCat(categories.findIndex(c => c.id === "generations"));
      return;
    }
    if (it.sshHost !== undefined) {
      if (shiftHeld) {
        Quickshell.execDetached(["wl-copy", "ssh " + it.sshHost]);
        msg = "→ copied “ssh " + it.sshHost + "”";
      } else {
        Quickshell.execDetached(["ghostty", "-e", "ssh", it.sshHost]);
        msg = "→ ssh " + it.sshHost;
      }
      closeRequested();
      return;
    }
    if (it.clipboardLine !== undefined) {
      clipboard.copyEntry(it.clipboardLine);
      msg = "→ copied from clipboard history";
      closeRequested();
      return;
    }
    if (it.emojiChar) {
      Quickshell.execDetached(["wl-copy", it.emojiChar]);
      emoji.recordUsed(it.emojiChar);
      msg = "→ copied " + it.emojiChar;
      closeRequested();
      return;
    }
    if (it.calc) {
      const c = it.calc;
      if (c.ok) {
        Quickshell.execDetached(["wl-copy", c.raw]);
        ansValue = c.value;
        msg = "copied " + c.display;
      } else {
        msg = c.reason;
      }
      armedId = "";
      return;
    }
    if (it.conv) {
      Quickshell.execDetached(["wl-copy", it.conv.rawOut]);
      msg = "copied " + it.conv.label.replace(/^= /, "");
      return;
    }
    if (it.fill) {
      query = it.label;
      selIndex = 0;
      searchInput.forceActiveFocus();
      return;
    }
    if (it.bangPending) {
      msg = "type a search term, then press enter";
      searchInput.forceActiveFocus();
      return;
    }
    if (it.modeSet) {
      Modes.keep = "event";
      Modes.set(it.modeSet);
      msg = it.modeSet === "auto" ? "mode: automatic (" + Modes.label.toLowerCase() + ")" : "mode: " + Modes.label.toLowerCase() + " until things change";
      return;
    }
    if (it.id === "dnd") { toggles.toggleDnd(); msg = "toggling do not disturb…"; return; }
    if (it.id === "awake") { toggles.toggleAwake(); msg = "keep awake " + (toggles.awakeOn ? "on" : "off"); return; }
    if (it.id === "micmute") { toggles.toggleMicMute(); msg = "microphone " + (toggles.micMuted ? "muted" : "unmuted"); return; }
    if (it.id === "monochrome") { toggles.toggleMonochrome(); msg = "toggling monochrome…"; return; }
    if (it.id === "eyecandy") { toggles.toggleEyeCandy(); msg = "eye candy " + (toggles.eyeCandyOff ? "off" : "on"); return; }
    if (it.id === "sshKeygen") { sshKeygenModal.openNew(); closeRequested(); return; }
    if (it.id === "themes") { themesModal.open(); closeRequested(); return; }
    if (it.id === "fpEnroll" || it.id === "fpRemove") {
      fingerprintModal.openFor(it.id === "fpRemove" ? "remove" : "enroll");
      closeRequested();
      return;
    }
    if (it.danger) {
      const id = it.id || it.label;
      if (armedId !== id) {
        armedId = id;
        msg = "press ⏎ again to " + it.label.toLowerCase();
        return;
      }
      armedId = "";
    }
    if (it.panel) {
      openPanelRequested(it.panel);
      msg = "→ opens " + it.label.toLowerCase() + " panel";
      closeRequested();
      return;
    }
    if (it.command) {
      Quickshell.execDetached(it.command);
      msg = "→ " + it.command.join(" ");
      closeRequested();
      return;
    }
    msg = "→ " + it.label.toLowerCase();
  }

  focus: true
  Keys.onPressed: (event) => {
    if (event.key === Qt.Key_Escape) {
      event.accepted = true;
      if (armedId.startsWith("gen")) { armedId = ""; msg = ""; return; }
      if (hasQuery) { query = ""; selIndex = 0; return; }
      closeRequested();
      return;
    }
    switch (event.key) {
      case Qt.Key_Down:
        event.accepted = true; moveSel(1); break;
      case Qt.Key_Up:
        event.accepted = true; moveSel(-1); break;
      case Qt.Key_Tab:
        if (!hasQuery) { event.accepted = true; moveCat(1); }
        break;
      case Qt.Key_Backtab:
        if (!hasQuery) { event.accepted = true; moveCat(-1); }
        break;
      case Qt.Key_Right:
        if (!hasQuery) { event.accepted = true; moveCat(1); }
        break;
      case Qt.Key_Left:
        if (!hasQuery) { event.accepted = true; moveCat(-1); }
        break;
      case Qt.Key_Return:
      case Qt.Key_Enter:
        event.accepted = true;
        runItem(currentItem(), (event.modifiers & Qt.ShiftModifier) !== 0,
                (event.modifiers & Qt.ControlModifier) !== 0);
        break;
    }
  }

  implicitWidth: 720
  implicitHeight: card.implicitHeight

  Rectangle {
    id: card
    width: parent.width
    implicitHeight: column.implicitHeight
    color: panelRoot.bgColor
    radius: Globals.eyeCandyOff ? 0 : 14
    border.width: 1
    border.color: panelRoot.hoverColor
    clip: true

    // Eats clicks anywhere on the card so they don't fall through to
    // Launcher.qml's full-screen backdrop MouseArea underneath (which
    // would otherwise treat "click on blank card padding" the same as
    // "click outside the card" and close this).
    MouseArea { anchors.fill: parent }

    Column {
      id: column
      width: parent.width
      spacing: 0

      // ----- search row -----
      RowLayout {
        width: parent.width
        spacing: 12
        Layout.margins: 0
        anchors.margins: 0
        Text {
          Layout.leftMargin: 18
          text: Phosphor.icon("magnifying-glass")
          font.family: "Phosphor"
          font.pixelSize: 20
          color: panelRoot.colors[0]
        }
        TextInput {
          id: searchInput
          Layout.fillWidth: true
          Layout.topMargin: 14
          Layout.bottomMargin: 14
          text: panelRoot.query
          color: panelRoot.fgColor
          font.family: "JetBrains Mono"
          font.pixelSize: 18
          selectByMouse: true
          onTextEdited: { panelRoot.query = text; panelRoot.selIndex = 0; panelRoot.armedId = ""; }
          Keys.forwardTo: [panelRoot]

          Text {
            visible: searchInput.text.length === 0
            anchors.verticalCenter: parent.verticalCenter
            text: panelRoot.searchScope === "emoji" ? "search emoji — grinning, heart, fire…" : "search, or calculate — sqrt16, log(2)(8), 5!"
            color: panelRoot.mutedColor
            font.family: "JetBrains Mono"
            font.pixelSize: 18
          }
        }
        Text {
          Layout.rightMargin: 18
          text: panelRoot.hasQuery ? (panelRoot.list.length + " result" + (panelRoot.list.length === 1 ? "" : "s")) : "ctrl k"
          color: panelRoot.mutedColor
          font.family: "JetBrains Mono"
          font.pixelSize: 13
        }
      }

      // ----- category chips -----
      // Hidden entirely while a searchScope restriction is active (e.g.
      // emoji-only via super+.) -- there's nothing to browse by category
      // in that mode, categories aren't even consulted by fuzzyList().
      Flow {
        visible: !panelRoot.hasQuery && panelRoot.searchScope === ""
        x: 14
        width: parent.width - 28
        spacing: 4
        Repeater {
          model: panelRoot.categories
          delegate: Rectangle {
            id: chip
            required property var modelData
            required property int index
            readonly property bool active: index === panelRoot.catIndex
            implicitWidth: chipRow.implicitWidth + 12
            implicitHeight: 22
            radius: Globals.eyeCandyOff ? 0 : 6
            color: active ? Pal.surface1 : (chipMouse.containsMouse ? Pal.track : "transparent")
            Row {
              id: chipRow
              anchors.centerIn: parent
              spacing: 6
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Phosphor.icon(chip.modelData.icon)
                font.family: "Phosphor"
                font.pixelSize: 13
                color: chip.active ? panelRoot.colors[0] : panelRoot.mutedColor
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.modelData.label
                font.family: "JetBrains Mono"
                font.pixelSize: 13
                color: chip.active ? panelRoot.fgColor : Pal.overlay2
              }
            }
            MouseArea {
              id: chipMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: panelRoot.pickCat(chip.index)
            }
          }
        }
      }

      Item { visible: !panelRoot.hasQuery && panelRoot.searchScope === ""; width: 1; height: 10 }

      Rectangle { width: parent.width; height: 1; color: panelRoot.hoverColor }

      // ----- list + preview -----
      Item {
        width: parent.width
        height: visible ? 336 : 0

        // A real ListView, not a Flickable+Column+Repeater -- the clipboard
        // category can now hold hundreds of real entries with no cap, and
        // ListView only ever instantiates delegates near the visible
        // viewport (reuseItems recycles them further), unlike a plain
        // Repeater which would build every row up front regardless of
        // scroll position.
        ListView {
          id: listFlick
          anchors.left: parent.left
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          width: parent.width - 240
          leftMargin: 6
          rightMargin: 6
          topMargin: 6
          spacing: 1
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          reuseItems: true
          model: panelRoot.rows

          delegate: Loader {
            required property var modelData
            width: listFlick.width - 12
            sourceComponent: modelData.isHeader ? headerDelegate : itemDelegate

            Component {
              id: headerDelegate
              Text {
                text: modelData.header
                color: panelRoot.mutedColor
                font.family: "JetBrains Mono"
                font.pixelSize: 11
                topPadding: 8
                bottomPadding: 2
                leftPadding: 10
              }
            }
            Component {
              id: itemDelegate
              Rectangle {
                id: itemRow
                readonly property var it: modelData.item
                // Read directly from panelRoot.selIndex rather than a
                // baked-in modelData.isSel -- see the comment on `rows`
                // above for why (keeps the ListView's model stable across
                // selection changes).
                readonly property bool isSel: panelRoot.selIndex === modelData.idx
                // !!it.top, not just `it.top`: JS && returns its second
                // operand as-is when the first is truthy, and most rows
                // (every one that isn't the top hit) simply never set
                // `top` at all rather than setting it false -- so this was
                // evaluating to literal `undefined` for them, not `false`,
                // which QML can't assign to a `property bool` ("Unable to
                // assign [undefined] to bool", once per such row rendered).
                readonly property bool big: panelRoot.hasQuery && !!it.top
                width: listFlick.width - 12
                height: big ? 40 : 26
                radius: Globals.eyeCandyOff ? 0 : 8
                color: itemRow.isSel ? Pal.track : (rowMouse.containsMouse ? Pal.surface1 : "transparent")

                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  // See panelRoot.lastHoverGlobalPos above for why this
                  // checks *global* cursor position rather than reacting to
                  // every position-changed event directly.
                  onPositionChanged: (mouse) => {
                    if (panelRoot.suppressHoverSelect) return;
                    const g = rowMouse.mapToGlobal(mouse.x, mouse.y);
                    if (Math.abs(g.x - panelRoot.lastHoverGlobalPos.x) < 1 && Math.abs(g.y - panelRoot.lastHoverGlobalPos.y) < 1) return;
                    panelRoot.lastHoverGlobalPos = g;
                    if (panelRoot.selIndex !== modelData.idx) { panelRoot.selIndex = modelData.idx; panelRoot.msg = ""; panelRoot.armedId = ""; }
                  }
                  onClicked: { panelRoot.selIndex = modelData.idx; panelRoot.runItem(itemRow.it); }
                }

                Rectangle {
                  x: 10
                  anchors.verticalCenter: parent.verticalCenter
                  width: itemRow.big ? 36 : 24
                  height: itemRow.big ? 36 : 24
                  radius: Globals.eyeCandyOff ? 0 : 6
                  color: itemRow.isSel ? panelRoot.hoverColor : (itemRow.big ? Pal.surface1 : "transparent")
                  Text {
                    anchors.centerIn: parent
                    text: Phosphor.icon(itemRow.it.icon)
                    font.family: "Phosphor"
                    font.pixelSize: itemRow.big ? 19 : 14
                    color: itemRow.isSel ? (itemRow.it.danger ? panelRoot.colors[1] : panelRoot.colors[0]) : Pal.overlay2
                  }
                }
                Text {
                  id: labelText
                  anchors.left: parent.left
                  anchors.leftMargin: itemRow.big ? 56 : 44
                  anchors.verticalCenter: parent.verticalCenter
                  text: itemRow.it.label
                  // Long labels (clipboard entries) stop short of the right columns.
                  width: Math.min(implicitWidth, itemRow.width - anchors.leftMargin - rightLabel.width - verbLabel.width - 32)
                  elide: Text.ElideRight
                  font.family: "JetBrains Mono"
                  font.pixelSize: itemRow.big ? 14 : 12
                  color: itemRow.isSel ? panelRoot.fgColor : Pal.subtext0
                }
                Text {
                  // Faded the same as the keybind/state column on the
                  // right -- the label is what you're picking, this is
                  // just context for it, same visual weight as `right`.
                  anchors.left: labelText.right
                  anchors.leftMargin: 6
                  anchors.right: rightLabel.left
                  anchors.rightMargin: 8
                  anchors.verticalCenter: parent.verticalCenter
                  elide: Text.ElideRight
                  text: (panelRoot.hasQuery && !itemRow.big) ? "" : (itemRow.it.sub || "")
                  font.family: "JetBrains Mono"
                  font.pixelSize: itemRow.big ? 14 : 12
                  color: panelRoot.mutedColor
                }
                // What ⏎ does, while rows from every category are mixed.
                Text {
                  id: verbLabel
                  anchors.right: parent.right
                  anchors.rightMargin: 10
                  anchors.verticalCenter: parent.verticalCenter
                  width: visible ? 48 : 0
                  visible: panelRoot.hasQuery
                  horizontalAlignment: Text.AlignRight
                  text: visible ? Actions.verb(itemRow.it) : ""
                  font.family: "JetBrains Mono"
                  font.pixelSize: 11
                  color: itemRow.isSel ? panelRoot.colors[2] : panelRoot.mutedColor
                }
                Text {
                  id: rightLabel
                  anchors.right: verbLabel.left
                  anchors.rightMargin: verbLabel.visible ? 10 : 0
                  anchors.verticalCenter: parent.verticalCenter
                  text: itemRow.it.genNumber !== undefined && panelRoot.armedId === itemRow.it.id
                    ? "confirm?" : itemRow.it.right || ""
                  font.family: "JetBrains Mono"
                  font.pixelSize: 12
                  color: itemRow.it.genNumber !== undefined && panelRoot.armedId === itemRow.it.id
                    ? panelRoot.colors[1] : itemRow.it.rightColor || panelRoot.mutedColor
                }
              }
            }
          }
        }

        Text {
          visible: panelRoot.hasQuery && panelRoot.list.length === 0
          x: listFlick.x + 10
          y: listFlick.y + 6
          text: "no matches for “" + panelRoot.query + "”"
          color: panelRoot.mutedColor
          font.family: "JetBrains Mono"
          font.pixelSize: 13
        }

        // ----- preview panel -----
        // `previewImage` (unused today) is the hook a future clipboard/
        // emoji entry uses to show a real thumbnail here instead of an
        // icon glyph -- see the header comment.
        Rectangle {
          anchors.left: listFlick.right
          anchors.top: parent.top
          anchors.bottom: parent.bottom
          width: 240
          color: Pal.mantle
          border.width: 1
          border.color: panelRoot.hoverColor

          // ----- clipboard preview override -----
          // Clipboard entries replace the whole generic icon/label/rows
          // layout below with the real decoded content: literal text (own
          // whitespace/newlines preserved, not the mangled single-line
          // cliphist-list preview) or a real image render. Fed by
          // clipPreview*/updateClipboardPreview() above.
          ColumnLayout {
            visible: previewCol.cur !== null && previewCol.cur.clipboardLine !== undefined
            anchors.fill: parent
            anchors.margins: 14
            spacing: 8

            Text {
              Layout.fillWidth: true
              text: panelRoot.clipPreviewIsImage ? "image" : "text"
              color: panelRoot.mutedColor
              font.family: "JetBrains Mono"
              font.pixelSize: 11
            }

            Image {
              visible: panelRoot.clipPreviewIsImage
              Layout.fillWidth: true
              Layout.fillHeight: true
              fillMode: Image.PreserveAspectFit
              asynchronous: true
              source: panelRoot.clipPreviewImagePath
              cache: false
            }

            Flickable {
              visible: !panelRoot.clipPreviewIsImage
              Layout.fillWidth: true
              Layout.fillHeight: true
              clip: true
              contentWidth: width
              contentHeight: clipPreviewTextItem.implicitHeight
              boundsBehavior: Flickable.StopAtBounds

              Text {
                id: clipPreviewTextItem
                width: parent.width
                text: panelRoot.clipPreviewLoading && panelRoot.clipPreviewText.length === 0 ? "loading…" : panelRoot.clipPreviewText
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: panelRoot.fgColor
                font.family: "JetBrains Mono"
                font.pixelSize: 11
              }
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: 8
              Rectangle {
                implicitWidth: 20
                implicitHeight: 18
                radius: Globals.eyeCandyOff ? 0 : 4
                border.width: 1
                border.color: panelRoot.hoverColor
                Text { anchors.centerIn: parent; text: "⏎"; color: panelRoot.colors[2]; font.family: "JetBrains Mono"; font.pixelSize: 12 }
              }
              Text {
                text: "copy to clipboard"
                color: panelRoot.fgColor
                font.family: "JetBrains Mono"
                font.pixelSize: 12
              }
            }
          }

          Column {
            id: previewCol
            visible: panelRoot.currentItem() !== null && (previewCol.cur === null || previewCol.cur.clipboardLine === undefined)
            x: 16
            y: 18
            width: parent.width - 32
            spacing: 10

            readonly property var cur: panelRoot.currentItem()

            Rectangle {
              width: 52
              height: 52
              radius: Globals.eyeCandyOff ? 0 : 12
              color: Pal.surface1
              border.width: 1
              border.color: panelRoot.hoverColor
              Image {
                visible: previewCol.cur && !!previewCol.cur.previewImage
                anchors.fill: parent
                anchors.margins: 1
                fillMode: Image.PreserveAspectCrop
                source: previewCol.cur && previewCol.cur.previewImage ? previewCol.cur.previewImage : ""
              }
              Text {
                visible: !previewCol.cur || !previewCol.cur.previewImage
                anchors.centerIn: parent
                // Emoji results show the real glyph here instead of the
                // generic Phosphor icon every other row falls back to --
                // "Phosphor" is an icon font and has no emoji of its own.
                text: previewCol.cur ? (previewCol.cur.emojiChar || Phosphor.icon(previewCol.cur.icon)) : ""
                font.family: previewCol.cur && previewCol.cur.emojiChar ? "Noto Color Emoji" : "Phosphor"
                font.pixelSize: previewCol.cur && previewCol.cur.emojiChar ? 30 : 26
                color: previewCol.cur && previewCol.cur.danger ? panelRoot.colors[1] : panelRoot.colors[0]
              }
            }

            Text {
              width: parent.width
              wrapMode: Text.Wrap
              text: previewCol.cur ? previewCol.cur.label : ""
              color: panelRoot.fgColor
              font.family: "JetBrains Mono"
              font.weight: Font.DemiBold
              font.pixelSize: 15
            }
            Text {
              width: parent.width
              wrapMode: Text.Wrap
              visible: text.length > 0
              text: previewCol.cur ? (previewCol.cur.sub || "") : ""
              color: panelRoot.mutedColor
              font.family: "JetBrains Mono"
              font.pixelSize: 13
            }

            Rectangle { width: parent.width; height: 1; color: panelRoot.hoverColor }

            Column {
              width: parent.width
              spacing: 3
              Repeater {
                model: {
                  const cur = previewCol.cur;
                  if (!cur) return [];
                  if (cur.rows) {
                    if (cur.sendable && panelRoot.shareRecent)
                      return cur.rows.concat([{ k: "ctrl⏎", v: "send to " + panelRoot.shareRecent.name, c: Pal.overlay2 }]);
                    return cur.rows;
                  }
                  if (cur.conv) return cur.conv.rows;
                  if (cur.calc) {
                    const c = cur.calc, out = [{ k: "expr", v: c.pretty }];
                    if (c.frac) out.push({ k: "exact", v: c.frac, c: panelRoot.colors[2] });
                    if (c.piFrac) out.push({ k: "in π", v: c.piFrac, c: panelRoot.colors[2] });
                    if (c.sci) out.push({ k: "sci", v: c.sci });
                    if (c.hex) out.push({ k: "hex", v: c.hex, c: Pal.overlay2 });
                    if (c.bin) out.push({ k: "bin", v: c.bin, c: Pal.overlay2 });
                    if (c.autoClosed) out.push({ k: "note", v: "closed " + c.autoClosed + " paren" + (c.autoClosed > 1 ? "s" : ""), c: panelRoot.mutedColor });
                    if (!c.ok) out.push({ k: "error", v: c.reason, c: panelRoot.colors[1] });
                    if (c.ok) out.push({ k: "copies", v: c.raw, c: Pal.overlay2 });
                    return out;
                  }
                  if (cur.sshHost !== undefined) {
                    const out = [{ k: "host", v: cur.sshHostName }];
                    if (cur.sshUser) out.push({ k: "user", v: cur.sshUser });
                    out.push({ k: "port", v: String(cur.sshPort) });
                    if (cur.sshKey) out.push({ k: "key", v: cur.sshKey, c: Pal.overlay2 });
                    return out;
                  }
                  if (cur.genNumber !== undefined) {
                    const g = cur.gen, now = SystemJob.current, d = SystemJob.diffs[g.generation];
                    const other = !!now && now.kernel !== g.kernel;
                    const out = [{ k: "from", v: g.kind }, { k: "made", v: Job.when(g.date, new Date()) },
                                 { k: "kernel", v: g.kernel + (other ? "  (≠ now)" : ""), c: other ? panelRoot.colors[2] : "" }];
                    if (g.delta) out.push({ k: "delta", v: Job.deltaShort(g.delta) + (g.disk ? " · " + g.disk : "") });
                    if (!g.current) {
                      let v = "comparing…";
                      if (d) v = d.error || Job.diffRows(d).slice(0, 5).map(r => r.sym + " " + r.name + " "
                        + Job.shortVersion(r.from) + (r.sym === "↑" ? " → " : "") + Job.shortVersion(r.to)).join("\n")
                        + (Job.diffRows(d).length > 5 ? "\n+ " + (Job.diffRows(d).length - 5) + " more" : "") || "same packages";
                      out.push({ k: "vs now", v: v, c: Pal.overlay2 });
                      out.push({ k: "⇧⏎", v: "boot it next restart", c: Pal.overlay2 });
                      out.push({ k: "ctrl⏎", v: "full diff", c: Pal.overlay2 });
                    }
                    return out;
                  }
                  const out = [{ k: "type", v: cur.cat }];
                  if (cur.right && /\+/.test(cur.right)) out.push({ k: "keys", v: cur.right, c: panelRoot.colors[2] });
                  if (cur.danger && panelRoot.armedId === (cur.id || cur.label)) out.push({ k: "status", v: "confirm?", c: panelRoot.colors[1] });
                  if (cur.command) out.push({ k: "runs", v: cur.command.join(" "), c: Pal.overlay2 });
                  return out;
                }
                delegate: RowLayout {
                  required property var modelData
                  width: previewCol.width
                  spacing: 8
                  Text { Layout.preferredWidth: 48; Layout.alignment: Qt.AlignTop; text: modelData.k; color: panelRoot.mutedColor; font.family: "JetBrains Mono"; font.pixelSize: 12 }
                  Text { Layout.fillWidth: true; wrapMode: Text.Wrap; text: modelData.v; color: modelData.c || panelRoot.fgColor; font.family: "JetBrains Mono"; font.pixelSize: 12 }
                }
              }
            }

            Item { width: 1; height: 8 }

            RowLayout {
              spacing: 8
              visible: previewCol.cur !== null
              Rectangle {
                implicitWidth: 20; implicitHeight: 18; radius: Globals.eyeCandyOff ? 0 : 4
                border.width: 1; border.color: panelRoot.hoverColor
                Text { anchors.centerIn: parent; text: "⏎"; color: panelRoot.colors[2]; font.family: "JetBrains Mono"; font.pixelSize: 12 }
              }
              Text {
                text: {
                  const cur = previewCol.cur;
                  if (!cur) return "";
                  if (cur.genNumber !== undefined)
                    return cur.gen.current ? "already running"
                      : panelRoot.armedId === cur.id ? "confirm: switch to " + cur.genNumber : "switch to " + cur.genNumber;
                  if (cur.shareFix) return cur.shareFix;
                  if (cur.shareToggle) return ShareHub.visibility[cur.shareToggle] !== "off" ? "stop receiving"
                    : cur.shareToggle === "localsend" ? "receive until turned off" : "receive for 10 min";
                  if (cur.rows) return "share…";
                  if (cur.conv) return "copy result";
                  if (cur.calc) return cur.calc.ok ? "copy result · saves as ans" : "nothing to copy";
                  if (cur.clipboardLine !== undefined) return "copy to clipboard";
                  if (cur.emojiChar) return "copy emoji";
                  if (cur.sshHost !== undefined) return "enter: ssh in ghostty · shift+enter: copy command";
                  if (cur.danger && panelRoot.armedId === (cur.id || cur.label)) return "press again to confirm";
                  if (cur.panel) return "open panel";
                  if (cur.fill) return "try it";
                  if (cur.danger) return "run (asks to confirm)";
                  return Actions.verb(cur);
                }
                color: panelRoot.fgColor
                font.family: "JetBrains Mono"
                font.pixelSize: 12
              }
            }
          }
        }
      }


      // ----- footer -----
      Item {
        width: parent.width
        height: footerRow.implicitHeight + 14

        // Inset and rounded to sit inside the card's border: `clip` on the
        // card is rectangular, so a square fill would cover its corners.
        Rectangle {
          anchors.fill: parent
          anchors.leftMargin: 1; anchors.rightMargin: 1; anchors.bottomMargin: 1
          bottomLeftRadius: Math.max(0, card.radius - 1)
          bottomRightRadius: Math.max(0, card.radius - 1)
          color: Pal.base
        }
        Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: panelRoot.hoverColor }

        RowLayout {
          id: footerRow
          x: 16
          y: 7
          width: parent.width - 32
          spacing: 14

          Text {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: panelRoot.msg.length > 0 ? panelRoot.msg
              : panelRoot.hasQuery ? (panelRoot.list.length + " results")
              : panelRoot.categories[Math.min(panelRoot.catIndex, panelRoot.categories.length - 1)].label
            color: panelRoot.msg.length > 0 ? (panelRoot.armedId.length > 0 ? panelRoot.colors[1] : panelRoot.colors[3]) : panelRoot.mutedColor
            font.family: "JetBrains Mono"
            font.pixelSize: 13
          }

          Row {
            spacing: 14
            Repeater {
              model: panelRoot.hasQuery
                ? [{ k: "↑↓", l: "move" }, { k: "⏎", l: Actions.verb(panelRoot.currentItem()) }, { k: "esc", l: "clear" }]
                : [{ k: "tab", l: "category" }, { k: "↑↓", l: "move" }, { k: "⏎", l: Actions.verb(panelRoot.currentItem()) }, { k: "esc", l: "close" }]
              delegate: Row {
                required property var modelData
                spacing: 4
                Text { text: modelData.k; color: panelRoot.colors[2]; font.family: "JetBrains Mono"; font.pixelSize: 13 }
                Text { text: modelData.l; color: panelRoot.mutedColor; font.family: "JetBrains Mono"; font.pixelSize: 13 }
              }
            }
          }
        }
      }
    }
  }
}
