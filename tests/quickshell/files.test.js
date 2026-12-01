// Tests for home/quickshell/files/Files.js:  python3 tests/run.py files-view
// (or directly: node tests/quickshell/files.test.js). Files.js is a QML library, so its `.pragma library` line is
// stripped first. require()ing this file runs the tests and EXPORTS { passed, failed, results } without printing or exiting;
// running it as a script prints a summary and sets the exit code.
const fs = require("fs");
const path = require("path");
const src = fs.readFileSync(path.join(__dirname, "..", "..", "home", "quickshell", "files", "Files.js"), "utf8").replace(/^\.pragma library\s*$/m, "");
const F = new Function(src + "\nreturn { pathOf, uriOf, resolve, parent, sameFolder, pretty, label, crumbs, breakpoints, kindName, size, date, duration, details, matches, view, reselect, readState, writeState, width, SIDEBAR, PREVIEW, markOf, GIT };")();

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

const defaults = { view: "list", sidebar: 236, preview: 400 };

test("the remembered view and widths: anything odd gives the defaults", () => {
  eq(F.readState('{"view":"grid"}'), { ...defaults, view: "grid" });
  for (const bad of ["", "not json", "null", "[]", '{"view":"table"}', '{"view":5}', "{}"]) eq(F.readState(bad), defaults, bad);
  eq(F.readState(F.writeState({ view: "columns", sidebar: 300, preview: 520 })), { view: "columns", sidebar: 300, preview: 520 });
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

module.exports = { passed, failed, results };
if (require.main === module) {
  failures.forEach(f => console.log(f));
  console.log(passed + " passed, " + failed + " failed");
  process.exit(failed ? 1 : 0);
}
