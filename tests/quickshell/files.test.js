// Tests for home/quickshell/files/Files.js:  python3 tests/run.py files-view
// (or directly: node tests/quickshell/files.test.js). Files.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "files", "Files.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const F = new Function(src + "\nreturn { pathOf, uriOf, resolve, parent, sameFolder, pretty, label, crumbs, breakpoints, kindName, size, date, duration, details, matches, view, reselect, readState, writeState, width, SIDEBAR, PREVIEW, markOf, GIT, plural, freeName, nameProblem, stemEnd, readClip, writeClip, navTarget, edgeTarget, typeTarget, between, ctrlClickMarks, keepSelected, menuItems, menuSub, menuHeight, menuStep, modeString, modeOctal, bitState, bitChange, grouped, exactSize, longDate, kindsSummary, commonFolder, sizePair, bulkPlan, PERMISSIONS, appsFor, alwaysLabel, runnable, isAppImage, isArchive, archiveStem, globRegex, pickMatches, pickShows, pickResult, serverUri, serverLabel, cleanServers, SERVER_SCHEMES, bandHits, filterLabel, isPhone, hasTrash, phoneName, onlyStorage, canDrop };")();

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

const home = "/home/me";
const H = "file:///home/me";

test("paths and URIs go both ways, awkward characters included", () => {
  const p = "/home/me/100% #1? a b";
  eq(F.pathOf(F.uriOf(p)), p);
  eq(F.pathOf("file:///"), "/");
});

test("a name that isn't text is left readable, not thrown on", () => {
  eq(F.pathOf("file:///tmp/x-%FF"), "/tmp/x-%FF");
});

test("what you type in the path field", () => {
  eq(F.resolve("~", H, home), H);
  eq(F.resolve("~/Downloads/", "file:///", home), H + "/Downloads");
  eq(F.resolve("../x", H + "/a", home), H + "/x");
  eq(F.resolve("sub", H, home), H + "/sub");
  eq(F.resolve("/a/./b//c/..", H, home), "file:///a/b");
  eq(F.resolve("/../..", H, home), "file:///");
  eq(F.resolve("sftp://host/srv", H, home), "sftp://host/srv");
  eq(F.resolve("  ", H, home), "");
});

test("up stops at the root", () => {
  eq(F.parent(H), "file:///home");
  eq(F.parent("file:///home"), "file:///");
  eq(F.parent("file:///"), "");
  eq(F.parent("sftp://host"), "");
  eq(F.parent("sftp://host/srv"), "sftp://host/");
});

test("home is ~", () => {
  eq(F.pretty(H + "/a", home), "~/a");
  eq(F.pretty("file:///home/meow", home), "/home/meow");
  eq(F.label(H, home), "home");
  eq(F.label("file:///", home), "/");
});

test("breadcrumbs start at ~ inside home and / outside", () => {
  eq(F.crumbs(H + "/a/b", home, false).map(c => c.label), ["~", "a", "b"]);
  eq(F.crumbs("file:///etc/nix", home, false).map(c => c.label), ["/", "etc", "nix"]);
});

test("narrow windows keep the start and the last two folders", () => {
  const c = F.crumbs(H + "/a/b/c/d", home, true);
  eq(c.map(x => x.label), ["~", "…", "c", "d"]);
  eq(c[1].uri, "");
  eq(F.crumbs(H + "/a/b", home, true).length, 3);
});

test("breakpoints as designed: full, half, third", () => {
  eq(F.breakpoints(2232), { wide: true, rail: false, compact: false, tiny: false });
  eq(F.breakpoints(1110), { wide: false, rail: false, compact: false, tiny: false });
  eq(F.breakpoints(742), { wide: false, rail: true, compact: true, tiny: false });
  eq(F.breakpoints(600).tiny, true);
});

test("kind by extension, then by type", () => {
  eq(F.kindName({ name: "a.PNG" }), "img");
  eq(F.kindName({ name: "flake.nix" }), "nix");
  eq(F.kindName({ name: "photos.png", dir: true }), "dir");
  eq(F.kindName({ name: "README", type: "text/plain" }), "txt");
  eq(F.kindName({ name: ".png", type: "" }), "file");
  eq(F.kindName({ name: "x.constructor" }), "file");
});

test("sizes", () => {
  eq([0, 999, 1000, 6200, 18000, 999600, 4100000, 3.2e9].map(F.size), ["0 B", "999 B", "1.0 KB", "6.2 KB", "18 KB", "1.0 MB", "4.1 MB", "3.2 GB"]);
});

test("dates", () => {
  const now = new Date(2026, 11, 1, 15, 0);
  const at = (...a) => new Date(...a).getTime() / 1000;
  eq(F.date(at(2026, 11, 1, 9, 5), now), "today 09:05");
  eq(F.date(at(2026, 10, 29), now), "nov 29");
  eq(F.date(at(2025, 9, 2), now), "oct 02 2025");
  eq(F.date(0, now), "");
});

test("durations", () => {
  eq([0, 42.4, 129, 3729].map(F.duration), ["0:00", "0:42", "2:09", "1:02:09"]);
});

test("preview details: only what is known", () => {
  const now = new Date(2026, 11, 1);
  const labels = (e, p) => F.details(e, p, now).map(r => r[0]);
  eq(labels({ name: "a.png", size: 5, mtime: 0 }, null), ["kind", "size"]);
  eq(labels({ name: "a.png", size: 5, mtime: 9 }, { type: "image", width: 4, height: 3 }), ["kind", "size", "modified", "dimensions"]);
  eq(labels({ name: "a.pdf", size: 5, mtime: 0 }, { type: "pdf", pages: 0, title: "" }), ["kind", "size"]);
  eq(F.details({ name: "d", dir: true, mtime: 0 }, { type: "folder", count: 2000, more: true }, now)[1], ["items", "2000+", ""]);
});

const defaults = { view: "list", sidebar: 236, preview: 400, servers: [] };

test("the remembered view and widths: anything odd gives the defaults", () => {
  eq(F.readState('{"view":"grid"}'), { ...defaults, view: "grid" });
  for (const bad of ["", "not json", "null", "[]", '{"view":"table"}', '{"view":5}', "{}"]) eq(F.readState(bad), defaults, bad);
  eq(F.readState(F.writeState({ view: "columns", sidebar: 300, preview: 520 })), { view: "columns", sidebar: 300, preview: 520, servers: [] });
});

test("a remembered width is kept sensible", () => {
  eq(F.readState('{"sidebar":5000,"preview":10}'), { ...defaults, sidebar: 360, preview: 240 });
  eq(F.readState('{"sidebar":"wide","preview":null}'), defaults);
  eq(F.readState('{"sidebar":200.6}').sidebar, 201);
});

test("a width leaves room for what is beside it", () => {
  eq(F.width(400, F.PREVIEW, 1000, 320), 400);
  eq(F.width(400, F.PREVIEW, 600, 320), 280);
  eq(F.width(900, F.PREVIEW, 2000, 320), 700);
  eq(F.width(400, F.PREVIEW, 400, 320), 240);  // never under the minimum
});

test("git marks: only own names, never inherited ones", () => {
  const repo = { marks: { "a.txt": "M", sub: "?" } };
  eq([F.markOf(repo, "a.txt"), F.markOf(repo, "sub"), F.markOf(repo, "clean"), F.markOf(repo, "constructor"), F.markOf(repo, "__proto__")], ["M", "?", "", "", ""]);
  eq(F.markOf(null, "a.txt"), "");
});

test("a marked item says so in the preview", () => {
  const rows = F.details({ name: "a.txt", size: 5, mtime: 0 }, null, new Date(), "M");
  eq(rows.find(r => r[0] === "git"), ["git", "modified", "yellow"]);
  eq(F.details({ name: "a.txt", size: 5, mtime: 0 }, null, new Date(), "").some(r => r[0] === "git"), false);
});

test("numbered names, as the helper makes them", () => {
  eq(F.freeName(["a.txt"], "b.txt"), "b.txt");
  eq(F.freeName(["a.txt"], "a.txt"), "a (2).txt");
  eq(F.freeName(["a.tar.gz", "a.tar (2).gz"], "a.tar.gz"), "a.tar (3).gz");
  eq(F.freeName(["untitled folder"], "untitled folder"), "untitled folder (2)");
  eq(F.freeName([".bashrc"], ".bashrc"), ".bashrc (2)");
});

test("names that can't be used", () => {
  for (const bad of ["", ".", "..", "a/b", "é".repeat(200)]) eq(F.nameProblem(bad) !== "", true, JSON.stringify(bad));
  for (const good of ["a", "a b.txt", ".hidden", "é".repeat(127), "…"]) eq(F.nameProblem(good), "", good);
});

test("renaming selects the stem, not the extension", () => {
  eq([F.stemEnd("a.txt"), F.stemEnd("a.tar.gz"), F.stemEnd(".bashrc"), F.stemEnd("README")], [1, 5, 7, 6]);
});

test("the shared clipboard: only well-formed ones count", () => {
  const good = { mode: "cut", uris: ["file:///a"], from: "file:///" };
  eq(F.readClip(F.writeClip(good)), good);
  for (const bad of ["", "{}", "null", "[]", '{"mode":"move","uris":["x"]}', '{"mode":"copy","uris":[]}', '{"mode":"copy","uris":[5]}', '{"mode":"copy","uris":[""]}', "nope"]) eq(F.readClip(bad), null, bad);
  eq(F.readClip(F.writeClip(null)), null);
  eq(F.plural(1, "item"), "1 item");
  eq(F.plural(3, "item"), "3 items");
});

test("where the arrow keys go", () => {
  eq(["Down", "Up", "PageDown", "PageUp", "Home", "End"].map(k => F.navTarget(k, 5, 20, 1, 8, false)), [6, 4, 13, 0, 0, 19]);
  eq(["Down", "Up"].map(k => F.navTarget(k, 5, 20, 4, 8, true)), [9, 1]);
  eq(["Down", "Up", "PageDown", "End"].map(k => F.navTarget(k, 2, 4, 1, 8, false)), [3, 1, 3, 3]);
});

test("left and right only move through the grid", () => {
  eq([F.navTarget("Left", 5, 20, 4, 8, false), F.navTarget("Right", 5, 20, 4, 8, false)], [-1, -1]);
  eq([F.navTarget("Left", 5, 20, 4, 8, true), F.navTarget("Right", 5, 20, 4, 8, true)], [4, 6]);
  eq([F.navTarget("Left", 0, 20, 4, 8, true), F.navTarget("Right", 19, 20, 4, 8, true)], [0, 19]);
});

test("with nothing selected the first key lands on the first item", () => {
  eq(["Down", "Up", "Right", "PageDown"].map(k => F.navTarget(k, -1, 5, 1, 3, true)), [0, 0, 0, 3]);
  eq(F.navTarget("Down", -1, 0, 1, 3, true), -1);
  eq(F.navTarget("Tab", 2, 5, 1, 3, true), -1);
});

test("with everything marked, up and down go to the ends", () => {
  eq(["Up", "Down", "Left", "Right", "PageUp"].map(k => F.edgeTarget(k, 9, false)), [0, 8, -1, -1, -1]);
  eq(["Up", "Down", "Left", "Right"].map(k => F.edgeTarget(k, 9, true)), [0, 8, 0, 8]);
  eq(F.edgeTarget("Down", 0, true), -1);
});

test("typing a name jumps to the first item that starts with it", () => {
  const names = ["Apple", "apricot", "Banana", "bar", "cherry"];
  eq(F.typeTarget(names, "b", 0, 0), 2);
  eq(F.typeTarget(names, "ba", 0, 0), 2);
  eq(F.typeTarget(names, "bar", 0, 0), 3);
  eq(F.typeTarget(names, "AP", 4, 4), 0);          // case is ignored, and it wraps round
  eq(F.typeTarget(names, "b", 2, 2), 3);           // one letter again: the next match
  eq(F.typeTarget(names, "bb", 2, 2), 3);          // the same letter repeated cycles too
  eq(F.typeTarget(names, "z", 0, 0), -1);
  eq(F.typeTarget(names, "", 0, 0), -1);
  eq(F.typeTarget([], "a", -1, -1), -1);
  eq(F.typeTarget(names, "c", -1, -1), 4);         // nothing selected yet
});

test("a range is the same whichever way it is dragged", () => {
  const items = ["a", "b", "c", "d", "e"].map(n => ({ uri: "file:///" + n }));
  eq(F.between(items, 1, 3), ["file:///b", "file:///c", "file:///d"]);
  eq(F.between(items, 3, 1), ["file:///b", "file:///c", "file:///d"]);
  eq(F.between(items, 2, 2), ["file:///c"]);
  eq(F.between(items, -3, 1), ["file:///a", "file:///b"]);
  eq(F.between(items, 3, 99), ["file:///d", "file:///e"]);
});

test("ctrl-click keeps what is selected as part of the selection", () => {
  eq(F.ctrlClickMarks({}, "b", "d"), { b: true, d: true });
  eq(F.ctrlClickMarks({}, "d", "d"), { d: true });
  eq(F.ctrlClickMarks({ b: true, d: true }, "d", "b"), { d: true });
  eq(F.ctrlClickMarks({ b: true }, "b", "f"), { b: true, f: true });
  eq(F.ctrlClickMarks({}, "", "f"), { f: true });
  eq(F.ctrlClickMarks({ b: true }, "x", "b"), {});
});

test("moving the highlight with ctrl keeps the selected item selected", () => {
  eq(F.keepSelected({}, "c"), { c: true });
  eq(F.keepSelected({ a: true }, "c"), { a: true });
  eq(F.keepSelected({}, ""), {});
});

const menu = (kind, s) => F.menuItems(kind, { entry: { name: "x" }, count: 3, size: 2000, clip: null, hidden: false, view: "list", sort: "name", isText: false, local: true, ...s });
const acts = items => items.filter(i => i.act).map(i => i.act);

test("empty space offers new folder and new file first", () => {
  eq(acts(menu("empty", {})).slice(0, 2), ["newfolder", "newfile"]);
  eq(menu("empty", {}).filter(i => i.act).pop(), { icon: "info", label: "Properties of this folder", key: "", act: "props" });
  eq(menu("empty", {}).find(i => i.act === "paste").off, true);
  eq(menu("empty", { clip: { n: 2 } }).find(i => i.act === "paste").label, "Paste 2 items");
  eq(menu("empty", { clip: { n: 2 } }).find(i => i.act === "paste").off, undefined);
  eq(menu("empty", { hidden: true }).find(i => i.act === "hidden").label, "Hide hidden files");
  eq(menu("empty", {}).filter(i => i.sub).map(i => i.sub), ["sort", "view"]);
});

test("a file, a folder and several items", () => {
  eq(acts(menu("file", {})), ["open", "openwith", "look", "cut", "copy", "copypath", "rename", "props", "trash"]);
  eq(acts(menu("file", { isText: true })).includes("edit"), true);
  eq(menu("folder", { clip: { n: 1 }, entry: { name: "docs" } }).find(i => i.act === "pasteinto").label, "Paste 1 item into docs");
  eq(acts(menu("folder", {})).includes("pasteinto"), false);
  eq(menu("multi", {})[0], { head: "3 items · 2.0 KB" });
  eq(menu("multi", {}).find(i => i.act === "trash").label, "Move 3 to Trash");
  eq(acts(menu("multi", {})).includes("rename"), false);
  eq(menu("multi", {}).find(i => i.act === "bulk").label, "Rename 3…");
  eq(acts(menu("multi", { inTrash: true })).includes("bulk"), false);
});

test("nothing that needs a local path is offered elsewhere", () => {
  eq(acts(menu("file", { local: false })).includes("copypath"), false);
  eq(acts(menu("folder", { local: false })).includes("terminal"), false);
  eq(acts(menu("empty", { local: false })).includes("terminal"), false);
});

test("trash is the only red item, and last", () => {
  for (const kind of ["file", "folder", "multi"]) {
    const items = menu(kind, {});
    eq(items.filter(i => i.red).map(i => i.act), ["trash"], kind);
    eq(items[items.length - 1].act, "trash", kind);
  }
});

test("sort and view submenus mark the current choice", () => {
  const sort = F.menuSub("sort", { sort: "size", view: "list" });
  eq(sort.map(i => [i.label, i.icon]), [["Name", ""], ["Size", "check"], ["Modified", ""], ["Kind", ""]]);
  eq(F.menuSub("view", { sort: "name", view: "grid" }).find(i => i.icon === "check").act, "view:grid");
  eq(F.menuSub("nope", {}), []);
});

test("arrow keys in a menu skip what can't be chosen and wrap round", () => {
  const items = [{ head: "h" }, { act: "a" }, { sep: true }, { act: "b", off: true }, { act: "c" }];
  eq([F.menuStep(items, -1, 1), F.menuStep(items, 1, 1), F.menuStep(items, 4, 1), F.menuStep(items, 1, -1), F.menuStep(items, -1, -1)], [1, 4, 1, 4, 4]);
  eq(F.menuStep([{ sep: true }], -1, 1), -1);
  eq(F.menuHeight([{ act: "a" }, { sep: true }, { head: "x" }]), 10 + 28 + 9 + 26);
});

test("permission bits as text", () => {
  eq([0o644, 0o755, 0o000, 0o777, 0o4755].map(F.modeString), ["rw-r--r--", "rwxr-xr-x", "---------", "rwxrwxrwx", "rwxr-xr-x"]);
  eq([0o644, 0o7, 0o4755, 0o0].map(F.modeOctal), ["644", "007", "755", "000"]);
});

test("a permission box is on, off or mixed across several items", () => {
  const items = [{ mode: 0o644 }, { mode: 0o755 }];
  eq([F.bitState(items, 0o400), F.bitState(items, 0o100), F.bitState(items, 0o002)], [1, 2, 0]);
  eq(F.bitState([], 0o100), 0);
});

test("clicking a box sets it everywhere, unless it already is everywhere", () => {
  const items = [{ mode: 0o644 }, { mode: 0o755 }];
  eq(F.bitChange(items, 0o400), { set: 0, clear: 0o400 });
  eq(F.bitChange(items, 0o100), { set: 0o100, clear: 0 });   // mixed: everyone gets it
  eq(F.bitChange(items, 0o002), { set: 0o002, clear: 0 });
});

test("sizes and dates for the properties", () => {
  eq([0, 999, 1000, 4182016, 1234567890].map(F.grouped), ["0", "999", "1,000", "4,182,016", "1,234,567,890"]);
  eq([1, 512, 4182016].map(F.exactSize), ["1 byte", "512 bytes", "4,182,016 bytes (4.2 MB)"]);
  eq(F.longDate(new Date(2026, 11, 1, 9, 5).getTime() / 1000), "2026-12-01 09:05");
  eq(F.longDate(0), "");
});

test("what a group of items is", () => {
  eq(F.kindsSummary([{ kind: "file" }, { kind: "file" }, { kind: "dir" }]), "2 files, 1 folder");
  eq(F.kindsSummary([{ kind: "dir" }, { kind: "link" }]), "1 folder, 1 link");
  eq(F.commonFolder([{ where: "file:///a" }, { where: "file:///a" }]), "file:///a");
  eq(F.commonFolder([{ where: "file:///a" }, { where: "file:///b" }]), "");
  eq(F.commonFolder([]), "");
});

test("which files get a Run item", () => {
  eq([{ exec: true }, { exec: true, dir: true }, { exec: false }, {}, null].map(F.runnable), [true, false, false, false, false]);
  eq([F.archiveStem("a.tar.gz"), F.archiveStem("pics.ZIP"), F.archiveStem("x.TAR.xz"), F.archiveStem(".zip"), F.archiveStem("noext")], ["a", "pics", "x", ".zip", "noext"]);
  eq([F.isArchive({ name: "a.zip" }), F.isArchive({ name: "a.zip", dir: true }), F.isArchive({ name: "a.txt" }), F.isArchive(null), F.isArchive({ label: "a drive in the sidebar" })], [true, false, false, false, false]);
  const labels = (s) => F.menuItems("file", s).map(i => i.label);
  eq(labels({ archive: "pics" }).filter(l => /^Extract/.test(l)), ["Extract here", "Extract to “pics/”"]);
  eq(labels({ archive: "" }).filter(l => /^Extract/.test(l)), []);
  eq([F.isAppImage("Cool.AppImage"), F.isAppImage("a.appimage"), F.isAppImage("a.sh"), F.isAppImage("appimage"), F.isAppImage("")], [true, true, false, false, false]);
  eq(acts(menu("file", { runnable: true })), ["open", "openwith", "run", "runterm", "look", "cut", "copy", "copypath", "rename", "props", "trash"]);
  eq(acts(menu("file", { runnable: true, appimage: true })).slice(2, 4), ["run", "runappimage"]);
  eq(acts(menu("file", { runnable: false })).includes("run"), false);
  eq(acts(menu("folder", { runnable: true })).includes("run"), false);
});

test("a network place that is down only offers to connect, and says so when it can't", () => {
  eq(acts(menu("drive", { driveKind: "network", state: "offline", connectable: true })), ["connect"]);
  const off = menu("drive", { driveKind: "network", state: "offline", connectable: false });
  eq([off.length, off[0].act, off[0].off], [1, "connect", true]);
  eq(acts(menu("drive", { driveKind: "network", state: "stale", connectable: true })), ["go", "folderterminal", "connect", "folderprops"]);
  eq(acts(menu("drive", { driveKind: "network", state: "stale", connectable: false })).includes("connect"), false);
});

test("a drive that isn't mounted offers to mount it", () => {
  eq(acts(menu("drive", { mounted: false })), ["mount"]);
  eq(acts(menu("drive", { mounted: true })).includes("eject"), true);
  eq(acts(menu("drive", {})).includes("eject"), true);
});

test("free and total on one short line", () => {
  eq([[66e9, 107e9], [13e9, 63e9], [0.9e12, 1e12], [5.2e9, 8e9], [500e6, 999e6], [0, 120e9], [5, 0]].map(a => F.sizePair(a[0], a[1])),
    ["66/107 GB", "13/63 GB", "0.9/1.0 TB", "5.2/8.0 GB", "500/999 MB", "0/120 GB", ""]);
});

const plan = (names, find, replace, taken) => F.bulkPlan(names, find, replace, taken || names);
const nows = p => p.rows.map(r => r.now);

test("bulk rename: the design's example", () => {
  const p = plan(["PXL_20261129_1402.jpg", "PXL_20261129_1403.jpg", "IMG_2041.png", "render-enclosure.png"], "^(PXL|IMG)_[0-9_]+", "enclosure-{n:02}");
  eq(nows(p), ["enclosure-01.jpg", "enclosure-02.jpg", "enclosure-03.png", "render-enclosure.png"]);
  eq([p.changes, p.ok, p.problem], [3, true, ""]);
  eq(p.rows.map(r => r.state), ["change", "change", "change", "same"]);
});

test("bulk rename: numbering counts only what matches, and pads as asked", () => {
  eq(nows(plan(["a.txt", "skip.md", "b.txt", "c.txt"], "\\.txt$", "-{n}.txt")), ["a-1.txt", "skip.md", "b-2.txt", "c-3.txt"]);
  eq(nows(plan(["a", "b"], "^", "{n:3}_")), ["001_a", "002_b"]);
  eq(nows(plan(["a", "b"], "^", "{n:03}_")), ["001_a", "002_b"]);
  eq(nows(plan(["a"], "a", "{n}{n}")), ["11"]);
});

test("bulk rename: groups and every occurrence", () => {
  eq(nows(plan(["photo 1.jpg", "photo 2.jpg"], "photo (\\d)", "pic-$1")), ["pic-1.jpg", "pic-2.jpg"]);
  eq(nows(plan(["a b c"], " ", "_")), ["a_b_c"]);
  eq(nows(plan(["IMG.JPG"], "img", "x")), ["IMG.JPG"]);   // case matters
});

test("bulk rename: nothing to do says why", () => {
  eq([plan(["a"], "", "x").problem, plan(["a"], "(", "x").problem, plan(["a"], "zzz", "x").problem], ["type what to find", "that isn’t a valid pattern", "nothing matches"]);
  eq([plan(["a"], "", "x").ok, plan(["a"], "a", "a").ok], [false, false]);   // matching but unchanged is nothing
});

test("bulk rename: names that can't be used stop it", () => {
  const bad = plan(["a", "b"], "a", "x/y");
  eq([bad.rows[0].state, bad.rows[0].why, bad.ok], ["bad", "a name can’t contain /", false]);
  const same = plan(["a", "b"], "[ab]", "same");
  eq([same.rows.map(r => r.state), same.ok], [["change", "clash"], false]);
  const taken = F.bulkPlan(["a"], "a", "b", ["a", "b"]);
  eq([taken.rows[0].state, taken.rows[0].why, taken.ok], ["clash", "already exists", false]);
});

test("bulk rename: a name another item is giving up is free (swaps and chains)", () => {
  eq(plan(["a", "b"], "^a$|^b$", "z").ok, false);
  const chain = F.bulkPlan(["a", "b"], "^(a|b)$", "$1$1", ["a", "b", "aa"]);
  eq([nows(chain), chain.ok], [["aa", "bb"], false]);   // aa exists and isn't going anywhere
  const swap = F.bulkPlan(["x", "y"], "^x$|^y$", "-", ["x", "y"]);
  eq(swap.ok, false);
  const shift = F.bulkPlan(["f1", "f2"], "f(\\d)", "f$1$1", ["f1", "f2", "f11"]);
  eq(shift.rows.map(r => r.state), ["clash", "change"]);
  const move = F.bulkPlan(["a", "b"], "^a$", "b", ["a", "b"]);   // a -> b while b stays: a clash
  eq([move.rows[0].state, move.ok], ["clash", false]);
  const free = F.bulkPlan(["a", "b"], "^(a|b)$", "{n}", ["a", "b"]);   // 1, 2: nobody in the way
  eq([nows(free), free.ok], [["1", "2"], true]);
});

test("the sidebar's menus", () => {
  eq(acts(menu("place", {})), ["go", "folderterminal", "folderprops"]);
  eq(acts(menu("place", { local: false })), ["go", "folderprops"]);
  eq(menu("drive", { removable: true }).find(i => i.act === "eject").label, "Eject");
  eq(menu("drive", { removable: false }).find(i => i.act === "eject").label, "Unmount");
  eq(acts(menu("drive", { driveKind: "internal" })), ["go", "folderterminal", "folderprops"]);   // an internal disk is not ejected
  eq(acts(menu("drive", { driveKind: "network", state: "mounted" })), ["go", "folderterminal", "folderprops"]);
  eq(acts(menu("trash", { trashCount: 3 })), ["go", "restoreall", "emptytrash"]);
  eq(menu("trash", { trashCount: 3 }).find(i => i.act === "emptytrash").red, true);
  const empty = menu("trash", { trashCount: 0 });
  eq([empty.find(i => i.act === "restoreall").off, empty.find(i => i.act === "emptytrash").off], [true, true]);
});

test("in the Trash, things are restored or deleted for good, never trashed again", () => {
  for (const kind of ["file", "folder", "multi"]) {
    const items = menu(kind, { inTrash: true });
    eq(acts(items).includes("trash"), false, kind);
    eq(acts(items).includes("restore"), true, kind);
    eq(items[items.length - 1].act, "purge", kind);
    eq(items.filter(i => i.red).map(i => i.act), ["purge"], kind);
  }
  eq(menu("multi", { inTrash: true }).find(i => i.act === "purge").label, "Delete 3 permanently…");
  eq(acts(menu("empty", { inTrash: true, trashCount: 2 })).slice(0, 2), ["restoreall", "emptytrash"]);
  eq(acts(menu("empty", { inTrash: true })).includes("newfolder"), false);
  eq(acts(menu("empty", { inTrash: true })).includes("paste"), false);
});

test("typing narrows the apps; the checkbox says what it will do", () => {
  const apps = [{ name: "Viewer" }, { name: "Editor" }, { name: "Zebra" }];
  eq(F.appsFor(apps, "").length, 3);
  eq(F.appsFor(apps, "vwr").map(a => a.name), ["Viewer"]);
  eq(F.appsFor(apps, "zzz"), []);
  eq(F.alwaysLabel({ name: "imv" }, "image/png"), "always use imv for image/png");
  eq(F.alwaysLabel(null, "image/png"), "always use this app for image/png");
});

const entry = (name, o = {}) => ({ name, uri: H + "/" + name, dir: false, hidden: name[0] === ".", size: 0, mtime: 0, ...o });
const list = [entry(".git", { dir: true }), entry("src", { dir: true, mtime: 5 }), entry("a.txt", { size: 30, mtime: 1 }),
  entry("b.png", { size: 10, mtime: 9 }), entry("c.txt", { size: 20, mtime: 1 })];
const names = o => F.view(list, { sort: "name", dir: 1, hidden: false, filter: "", ...o }).map(e => e.name);

test("hidden files only when asked", () => {
  eq(names({}), ["src", "a.txt", "b.png", "c.txt"]);
  eq(names({ hidden: true })[0], ".git");
});

test("the filter is letters in order", () => {
  eq(names({ filter: "BG" }), ["b.png"]);
  eq(names({ filter: "gb" }), []);
});

test("folders stay on top in every order and direction", () => {
  eq(names({ dir: -1 }), ["src", "c.txt", "b.png", "a.txt"]);
  eq(names({ sort: "size" }), ["src", "b.png", "c.txt", "a.txt"]);
  eq(names({ sort: "size", dir: -1 }), ["src", "a.txt", "c.txt", "b.png"]);
});

test("ties keep the name order", () => {
  eq(names({ sort: "modified" }), ["src", "a.txt", "c.txt", "b.png"]);
  eq(names({ sort: "kind" }), ["src", "b.png", "a.txt", "c.txt"]);
});

test("the selection follows the item, or stays where it was", () => {
  eq(F.reselect(list, H + "/b.png", 0), 3);
  eq(F.reselect(list, H + "/gone", 2), 2);
  eq(F.reselect(list, H + "/gone", 99), 4);
  eq(F.reselect([], H + "/gone", 2), -1);
});

test("picker filters: globs in any case, mime types and wildcards", () => {
  const png = { name: "Cat.PNG", type: "image/png" }, txt = { name: "a.txt", type: "text/plain" }, odd = { name: "we(ir)d+name.png", type: "" };
  eq([F.globRegex("*.png").test("cat.PNG"), F.globRegex("*.png").test("cat.png.bak"), F.globRegex("a?c").test("abc"), F.globRegex("a?c").test("abbc")], [true, false, true, false]);
  eq(F.globRegex("we(ir)d+*").test("we(ir)d+name.png"), true);
  const images = { name: "Images", rules: [["mime", "image/*"], ["glob", "*.jpeg"]] };
  eq([png, txt, odd, { name: "x.jpeg", type: "" }].map(e => F.pickMatches(images, e)), [true, false, false, true]);
  eq([F.pickMatches({ name: "pngs", rules: [["mime", "IMAGE/PNG"]] }, png), F.pickMatches(null, txt), F.pickMatches({ name: "all", rules: [] }, txt)], [true, true, true]);
});

test("what a picker shows", () => {
  const dir = { name: "d", dir: true }, png = { name: "a.png", type: "image/png" }, txt = { name: "a.txt", type: "text/plain" };
  const open = { mode: "open", filters: [{ name: "Images", rules: [["mime", "image/*"]] }], filter: 0 };
  eq([dir, png, txt].map(e => F.pickShows(open, e)), [true, true, false]);
  eq([dir, png, txt].map(e => F.pickShows({ mode: "open", filters: open.filters, filter: -1 }, e)), [true, true, true]);
  eq([dir, png].map(e => F.pickShows({ mode: "folder" }, e)), [true, false]);
  eq([dir, png].map(e => F.pickShows({ mode: "savefiles" }, e)), [true, false]);
  eq(F.pickShows(null, png), true);
});

test("what a picker hands back", () => {
  const f1 = { uri: "file:///h/a.txt" }, f2 = { uri: "file:///h/b.txt" }, d = { uri: "file:///h/sub", dir: true }, d2 = { uri: "file:///h/other", dir: true };
  const here = "file:///h";
  eq(F.pickResult({ mode: "open" }, [f1], here, ""), [f1.uri]);
  eq(F.pickResult({ mode: "open" }, [], here, ""), null);
  eq(F.pickResult({ mode: "open" }, [f1, f2], here, ""), null);
  eq(F.pickResult({ mode: "open", multiple: true }, [f1, f2], here, ""), [f1.uri, f2.uri]);
  eq(F.pickResult({ mode: "open", multiple: true }, [f1, d], here, ""), null);
  eq(F.pickResult({ mode: "open" }, [d], here, ""), null);
  eq(F.pickResult({ mode: "folder" }, [], here, ""), [here]);
  eq(F.pickResult({ mode: "folder" }, [d], here, ""), [d.uri]);
  eq(F.pickResult({ mode: "folder" }, [d, d2], here, ""), null);
  eq(F.pickResult({ mode: "folder", multiple: true }, [d, d2], here, ""), [d.uri, d2.uri]);
  eq(F.pickResult({ mode: "folder" }, [f1], here, ""), null);
  eq(F.pickResult({ mode: "save" }, [], here + "/", "my file (1).txt"), ["file:///h/my%20file%20(1).txt"]);
  eq(F.pickResult({ mode: "save" }, [], here, ""), null);
  eq(F.pickResult({ mode: "save" }, [], here, "a/b"), null);
  eq(F.pickResult({ mode: "savefiles", names: ["x.txt", "y z.txt"] }, [], here, ""), ["file:///h/x.txt", "file:///h/y%20z.txt"]);
  eq(F.pickResult({ mode: "savefiles", names: ["x.txt"] }, [d], here, ""), ["file:///h/sub/x.txt"]);
});

test("what is typed in Connect to server", () => {
  const u = t => F.serverUri(t);
  eq(u("sftp://me@host/home/me").uri, "sftp://me@host/home/me");
  eq(u("  smb://nas/photos ").uri, "smb://nas/photos");
  eq([u("ssh://host/x").uri, u("cifs://nas/s").uri, u("webdavs://h/p").uri, u("SFTP://Host/").uri], ["sftp://host/x", "smb://nas/s", "davs://h/p", "sftp://Host/"]);
  eq(u("\\\\nas\\photos\\2026").uri, "smb://nas/photos/2026");
  eq([u("me@host:/srv").uri, u("host:/srv").uri, u("host:").uri, u("me@host:").uri], ["sftp://me@host/srv", "sftp://host/srv", "sftp://host/", "sftp://me@host/"]);
  eq(u("smb://nas/my photos").uri, "smb://nas/my%20photos");
  for (const bad of ["", "   ", "host", "http://x", "javascript:alert(1)", "sftp://", "sftp:///path", "smb://@/x", "file:///etc", "a\nb", "sftp://h/\u0000"])
    eq([bad, u(bad).uri, u(bad).problem !== ""], [bad, "", true]);
  eq(u("nfs://:/x").uri, "");
});

test("servers are named and remembered", () => {
  eq([F.serverLabel("smb://me@nas/photos/"), F.serverLabel("sftp://host/"), F.serverLabel("sftp://host/my%20dir")], ["nas/photos", "host", "host/my dir"]);
  eq(F.cleanServers(["smb://a/b", "smb://a/b", "javascript:x", 5, null, "sftp://h/"]), ["smb://a/b", "sftp://h/"]);
  eq(F.cleanServers("nope"), []);
  eq(F.cleanServers(Array.from({ length: 20 }, (_, i) => "sftp://h" + i + "/")).length, 8);
  const state = F.readState(F.writeState({ view: "grid", sidebar: 200, preview: 300, servers: ["sftp://h/", "junk"] }));
  eq([state.view, state.servers], ["grid", ["sftp://h/"]]);
  eq(F.readState("{}").servers, []);
});

test("the sidebar menu of a server found by gvfs, and of a phone", () => {
  const labels = (s) => F.menuItems("drive", s).filter(i => i.label).map(i => i.label);
  eq(labels({ driveKind: "network", gvfs: true, mounted: true, state: "mounted", removable: true }), ["Open", "Disconnect", "Properties"]);
  eq(labels({ driveKind: "phone", gvfs: true, mounted: true, removable: true }), ["Open", "Eject", "Properties"]);
  eq(labels({ driveKind: "phone", gvfs: true, mounted: false }), ["Mount and open"]);
  eq(labels({ driveKind: "removable", mounted: true, removable: true }).includes("Eject"), true);
  eq(F.menuItems("drive", { driveKind: "network", gvfs: true, mounted: true, state: "mounted", removable: true }).find(i => i.label === "Disconnect").act, "eject");
  eq(labels({ driveKind: "network", state: "mounted" }).includes("Disconnect"), false);   // the sshfs one is not gvfs's to disconnect
});

test("a dragged box over the list takes the rows it crosses", () => {
  const hits = (y0, y1, count) => F.bandHits({ row: 30 }, count === undefined ? 10 : count, { x0: 5, y0: y0, x1: 400, y1: y1 });
  eq(hits(35, 95), [1, 2, 3]);
  eq(hits(95, 35), [1, 2, 3]);                  // dragged upwards
  eq(hits(30, 60), [1]);                        // touching an edge is not crossing it
  eq(hits(-50, 10), [0]);
  eq(hits(250, 900), [8, 9]);                   // past the end
  eq(hits(400, 900), []);                       // all empty space
  eq(hits(0, 100, 0), []);
});

test("a dragged box over the grid takes the tiles it crosses, not the gaps", () => {
  const layout = { perRow: 3, cellWidth: 100, cellHeight: 120, width: 90, height: 108 };
  const hits = (x0, y0, x1, y1, count) => F.bandHits(layout, count === undefined ? 8 : count, { x0, y0, x1, y1 });
  eq(hits(10, 10, 150, 50), [0, 1]);
  eq(hits(150, 150, 10, 10), [0, 1, 3, 4]);     // any corner first
  eq(hits(92, 0, 98, 500), []);                 // only the gap between two columns
  eq(hits(0, 109, 500, 118), []);               // only the gap between two rows
  eq(hits(250, 250, 400, 400, 8), []);          // the cell after the last item is empty
  eq(hits(0, 0, 1000, 1000), [0, 1, 2, 3, 4, 5, 6, 7]);
  eq(hits(-20, -20, 5, 5), [0]);
});

test("glob patterns: bracket pairs, ranges, negation and plain punctuation", () => {
  const m = (g, n) => F.globRegex(g).test(n);
  eq([m("*.[pP][dD][fF]", "a.pdf"), m("*.[pP][dD][fF]", "A.PDF"), m("*.[pP][dD][fF]", "a.pdfx"), m("*.[pP][dD][fF]", "apdf")], [true, true, false, false]);
  eq([m("part[0-9].bin", "part7.bin"), m("part[0-9].bin", "partx.bin"), m("[!a-c]*", "dog"), m("[!a-c]*", "cat"), m("[^a-c]*", "cat")], [true, false, true, false, false]);
  eq([m("a[.]b", "a.b"), m("a[.]b", "axb"), m("[]]x", "]x"), m("odd[name", "odd[name"), m("a\\*b", "a*b"), m("a\\*b", "axxb")], [true, false, true, true, true, false]);
  eq([m("we(ir)d+*", "we(ir)d+name"), m("?.c", "a.c"), m("*", ".hidden")], [true, true, true]);
});

test("what a browser upload offers for each kind of filter (browser_filters.json)", () => {
  const fixture = JSON.parse(require("fs").readFileSync(require("path").join(__dirname, "..", "files", "browser_filters.json"), "utf8"));
  for (const c of fixture.cases) {
    const spec = { mode: "open", filter: 0, filters: c.request };
    eq([c.what, fixture.files.filter(f => F.pickShows(spec, f)).map(f => f.name)], [c.what, c.shown]);
  }
});

test("a filter's name is readable on its button", () => {
  eq(F.filterLabel("*.[pP][dD][fF]"), "*.pdf");
  eq(F.filterLabel("*.[cC][sS][vV]; *.[xX][lL][sS][xX]"), "*.csv; *.xlsx");
  eq(F.filterLabel("Image Files"), "Image Files");
  eq(F.filterLabel("[draft] notes"), "[draft] notes");
  const long = F.filterLabel("*.jpe; *.jpg; *.jpeg; *.gif; *.png; *.bmp; *.ico; *.svg; *.webp; *.tif; *.tiff; *.avif; *.jxl");
  eq([long.length <= 40, long.endsWith("…")], [true, true]);
});

test("a phone: its address, its names and its path bar", () => {
  const root = "mtp://Nothing_TUNA-QRD_SN%3AEE1A7454_000483574000317/", store = root + "Internal%20shared%20storage";
  eq([F.isPhone(root), F.isPhone("afc://x/"), F.isPhone("sftp://h/"), F.isPhone("file:///mtp")], [true, true, false, false]);
  eq([F.phoneName(root), F.phoneName(store), F.phoneName("sftp://h/")], ["Nothing phone", "", ""]);
  eq([F.label(root, "/home/me"), F.label(store + "/DCIM", "/home/me"), F.label(store, "/home/me")], ["Nothing phone", "DCIM", "Internal shared storage"]);
  eq(F.crumbs(store, "/home/me", false).map(c => [c.label, c.icon]), [["Nothing phone", "device-mobile"], ["Internal shared storage", ""]]);
  eq(F.label("file:///home/me/100%25", "/home/me"), "100%");
});

test("without a Trash, deleting says it is for good", () => {
  eq(["file:///home/me", "file:///run/user/1000/gvfs/mtp:host=P/x", "file:///run/user/1000/server", "mtp://P/x", "sftp://h/"].map(F.hasTrash),
     [true, false, true, false, false]);
  const labels = (kind, s) => F.menuItems(kind, s).filter(i => i.act === "trash").map(i => i.label);
  for (const kind of ["file", "folder"]) {
    eq(labels(kind, {}), ["Move to Trash"]);
    eq(labels(kind, { noTrash: true }), ["Delete permanently…"]);
  }
  eq(labels("multi", { count: 3, noTrash: true }), ["Delete 3 permanently…"]);
});

test("a phone with one storage is opened straight into it", () => {
  const root = "mtp://Nothing_TUNA_1/", inner = { uri: root + "Internal%20shared%20storage", dir: true };
  eq(F.onlyStorage(root, [inner]), inner.uri);
  eq(F.onlyStorage(root, [inner, { uri: root + "SD%20card", dir: true }]), "");   // choose
  eq(F.onlyStorage(root, []), "");                                                // locked, or not allowed yet
  eq(F.onlyStorage(root, [{ uri: root + "x", dir: false }]), "");
  eq(F.onlyStorage(inner.uri, [{ uri: inner.uri + "/DCIM", dir: true }]), "");    // only at the top
  eq(F.onlyStorage("sftp://host/", [{ uri: "sftp://host/home", dir: true }]), "");
});

test("where a drag can be dropped", () => {
  const w = "file:///h/work", a = w + "/a.txt", dir = w + "/folder";
  eq(F.canDrop([a], dir, "auto", false), true);
  eq(F.canDrop([a], "file:///h", "auto", false), true);                 // up a level
  eq(F.canDrop([a], w, "auto", false), false);                          // it is already there
  eq([F.canDrop([a], w, "copy", false), F.canDrop([a], w, "link", false)], [true, true]);
  eq(F.canDrop([dir], dir, "auto", false), false);                      // onto itself
  eq(F.canDrop([dir], dir + "/sub", "copy", false), false);             // into its own insides
  eq(F.canDrop([dir], dir + "-2", "auto", false), true);                // only looks like its inside
  eq(F.canDrop([a, "file:///elsewhere/b"], w, "auto", false), true);    // one of them would move
  eq(F.canDrop([a], "", "auto", true), true);                           // the Trash
  eq(F.canDrop([], w, "auto", false), true);                            // dropped text
});

module.exports = { passed, failed, results };
if (require.main === module) {
  failures.forEach(f => console.log(f));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed ? 1 : 0);
}
