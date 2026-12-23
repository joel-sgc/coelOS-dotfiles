.pragma library

// The file manager's logic: locations, kinds, formatting, filtering, sorting,
// breakpoints. No QML in here (tests/quickshell/files.test.js).
//
// A location is a URI; a name that isn't valid text survives only that way.
// Paths are for showing, and for handing to programs.

function decode(part) {
  try { return decodeURIComponent(part); } catch (e) { return part; }
}

// "file:///home/a%20b" -> "/home/a b"; anything that isn't local stays a URI.
function pathOf(uri) {
  if (uri.indexOf("file://") !== 0) return uri;
  const p = uri.slice(7).split("/").map(decode).join("/");
  return p === "" ? "/" : p;
}

function uriOf(path) {
  return "file://" + path.split("/").map(encodeURIComponent).join("/");
}

// What was typed in the path field -> an absolute path or a URI.
function resolve(typed, here, home) {
  let p = typed.trim();
  if (p === "") return "";
  if (/^[a-z][a-z0-9+.-]*:\/\//i.test(p)) return p;
  if (p === "~" || p.indexOf("~/") === 0) p = home + p.slice(1);
  else if (p[0] !== "/") p = pathOf(here) + "/" + p;
  const out = [];
  for (const part of p.split("/")) {
    if (part === "..") out.pop();
    else if (part !== "" && part !== ".") out.push(part);
  }
  return uriOf("/" + out.join("/"));
}

function parent(uri) {
  const m = /^([a-z][a-z0-9+.-]*:\/\/[^\/]*)(\/.*)?$/i.exec(uri);
  if (!m) return "";
  const path = (m[2] || "").replace(/\/+$/, "");
  if (path === "") return "";
  return m[1] + (path.slice(0, path.lastIndexOf("/")) || "/");
}

function sameFolder(a, b) {
  const trim = s => pathOf(s).replace(/(.)\/+$/, "$1");
  return trim(a) === trim(b);
}

function pretty(uri, home) {
  const p = pathOf(uri);
  return p === home ? "~" : p.indexOf(home + "/") === 0 ? "~" + p.slice(home.length) : p;
}

// Would dropping these there do anything? Not a folder onto itself or into its own insides,
// and not a move back into the folder they are already in (a copy there makes a second one,
// and a link too, so those are fine).
function canDrop(urls, dest, action, trash) {
  if (trash || !urls.length) return true;
  const bare = u => u.replace(/\/+$/, "");
  if (urls.some(u => sameFolder(u, dest) || bare(dest).indexOf(bare(u) + "/") === 0)) return false;
  return action !== "auto" || !urls.every(u => sameFolder(parent(u), dest));
}

// ----- phones and servers (gvfs) -----

function isPhone(uri) { return /^(mtp|gphoto2|ptp|afc):\/\//i.test(uri); }

// Only a local disk has a Trash; what gvfs provides doesn't, even seen as a file under /run/user/N/gvfs.
function hasTrash(uri) { return uri.indexOf("file://") === 0 && !/^file:\/\/\/run\/user\/\d+\/gvfs(\/|$)/.test(uri); }

// The top of a phone is an address made of codes ("Nothing_TUNA-QRD_SN%3A..."): name its maker.
function phoneName(uri) {
  const m = /^[a-z0-9]+:\/\/([^\/]*)\/?$/i.exec(uri);
  if (!m || !isPhone(uri)) return "";
  const maker = decode(m[1]).split("_")[0];
  return maker ? maker + " phone" : "phone";
}

// An Android phone whose top level is just its one storage ("Internal shared storage"): that folder,
// to go straight into. "" with two storages (an SD card), nothing to see yet (locked), or not a phone's top.
function onlyStorage(uri, entries) {
  return /^mtp:/i.test(uri) && phoneName(uri) !== "" && entries.length === 1 && entries[0].dir ? entries[0].uri : "";
}

function label(uri, home) {
  if (sameFolder(uri, uriOf(home))) return "home";
  if (phoneName(uri)) return phoneName(uri);
  const p = pathOf(uri).replace(/\/+$/, "");
  if (p === "") return "/";
  const last = p.slice(p.lastIndexOf("/") + 1);
  return uri.indexOf("file://") === 0 ? last : decode(last);   // (pathOf leaves other addresses as they are)
}

// Breadcrumbs, starting at ~ inside home and at / outside. `compact` keeps the
// start and the last two; the "…" between them has no uri (it opens the path field).
function crumbs(uri, home, compact) {
  const chain = [];
  for (let u = uri; u !== ""; u = parent(u)) {
    const inHome = sameFolder(u, uriOf(home));
    const p = pathOf(u);
    const last = p === "/" ? "/" : p.replace(/\/+$/, "").split("/").pop();
    chain.unshift({ uri: u, icon: inHome ? "house" : phoneName(u) ? "device-mobile" : "",
      label: inHome ? "~" : phoneName(u) || (u.indexOf("file://") === 0 ? last : decode(last)) });
    if (inHome) break;
  }
  if (!compact || chain.length <= 3) return chain;
  return [chain[0], { uri: "", icon: "", label: "…" }].concat(chain.slice(-2));
}

function breakpoints(width) {
  return { wide: width >= 1300, rail: width < 1000, compact: width < 900, tiny: width < 680 };
}

// ----- kinds -----

const KINDS = {
  dir: { icon: "folder", color: "blue", label: "folder" },
  img: { icon: "file-image", color: "purple", label: "image" },
  code: { icon: "file-code", color: "yellow", label: "source" },
  nix: { icon: "snowflake", color: "cyan", label: "nix" },
  pdf: { icon: "file-pdf", color: "red", label: "PDF" },
  arc: { icon: "file-zip", color: "orange", label: "archive" },
  stl: { icon: "cube", color: "green", label: "3D model" },
  vid: { icon: "file-video", color: "purple", label: "video" },
  doc: { icon: "file-doc", color: "blue", label: "document" },
  md: { icon: "file-md", color: "fg", label: "markdown" },
  txt: { icon: "file-text", color: "dim", label: "text" },
  aud: { icon: "music-note", color: "green", label: "audio" },
  file: { icon: "file", color: "dim", label: "file" }
};

const EXTENSIONS = {};
for (const pair of [
  ["img", "png jpg jpeg gif webp svg bmp heic heif avif jxl tif tiff ico cr2 nef arw dng"],
  ["code", "lua py js ts jsx tsx qml c h cpp hpp rs go sh bash zsh java rb php css scss html xml json toml yaml yml sql"],
  ["nix", "nix"], ["pdf", "pdf"],
  ["arc", "zip tar gz tgz xz bz2 zst 7z rar iso"],
  ["stl", "stl 3mf obj step stp"],
  ["vid", "mp4 mkv webm mov avi m4v"],
  ["doc", "doc docx odt rtf xls xlsx ods csv ppt pptx odp"],
  ["md", "md markdown"], ["txt", "txt log conf cfg ini lock"],
  ["aud", "mp3 flac wav ogg m4a opus aac"]
]) for (const ext of pair[1].split(" ")) EXTENSIONS[ext] = pair[0];

function kindName(entry) {
  if (entry.dir) return "dir";
  const dot = entry.name.lastIndexOf(".");
  const ext = dot > 0 ? entry.name.slice(dot + 1).toLowerCase() : "";
  if (EXTENSIONS.hasOwnProperty(ext)) return EXTENSIONS[ext];
  const type = (entry.type || "").split("/")[0];
  return { image: "img", video: "vid", audio: "aud", text: "txt" }[type] || "file";
}

function kind(entry) { return KINDS[kindName(entry)]; }

// ----- formatting -----

function size(bytes) {
  if (bytes < 1000) return bytes + " B";
  const units = ["KB", "MB", "GB", "TB"];
  let v = bytes / 1000, i = 0;
  while (v >= 999.5 && i < units.length - 1) { v /= 1000; i++; }
  return (v < 9.95 ? v.toFixed(1) : String(Math.round(v))) + " " + units[i];
}

// "66/107 GB": free and total in the total's unit, for a line that has little room.
function sizePair(free, total) {
  if (!(total > 0)) return "";
  const units = ["B", "KB", "MB", "GB", "TB"];
  let i = 0, divisor = 1;
  while (i < units.length - 1 && total / divisor >= 1000) { divisor *= 1000; i++; }
  const show = v => { const x = v / divisor; return x === 0 ? "0" : x < 9.95 && i > 0 ? x.toFixed(1) : String(Math.round(x)); };
  return show(free) + "/" + show(total) + " " + units[i];
}

const MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"];

// "today 14:07", "nov 29", "oct 02 2025"; mtime in seconds, now a Date.
function date(mtime, now) {
  if (!mtime) return "";
  const d = new Date(mtime * 1000);
  const two = n => (n < 10 ? "0" : "") + n;
  if (d.toDateString() === now.toDateString()) return "today " + two(d.getHours()) + ":" + two(d.getMinutes());
  const day = MONTHS[d.getMonth()] + " " + two(d.getDate());
  return d.getFullYear() === now.getFullYear() ? day : day + " " + d.getFullYear();
}

// What git says about a name: letter -> [color, word]
const GIT = { M: ["yellow", "modified"], A: ["green", "added"], "?": ["muted", "untracked"], U: ["red", "conflict"] };

// The mark for `name`, "" when clean or not in a repository (repo is the helper's answer).
function markOf(repo, name) {
  return repo && Object.prototype.hasOwnProperty.call(repo.marks, name) ? repo.marks[name] : "";
}

// "0:42", "1:02:09"
function duration(seconds) {
  const s = Math.round(seconds), two = n => (n < 10 ? "0" : "") + n;
  const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
  return (h ? h + ":" + two(m) : String(m)) + ":" + two(s % 60);
}

// The preview pane's label / value rows. `p` is the helper's answer, or null
// while it is on its way.
function details(entry, p, now, mark) {
  const k = kind(entry), rows = [["kind", k.label, k.color]];
  const add = (label, value) => { if (value) rows.push([label, String(value), ""]); };
  const t = p ? p.type : "";
  if (!entry.dir) add("size", size(entry.size));
  else if (t === "folder") add("items", p.count + (p.more ? "+" : ""));
  add("modified", date(entry.mtime, now));
  if (mark && GIT[mark]) rows.push(["git", GIT[mark][1], GIT[mark][0]]);
  if ((t === "image" || t === "video") && p.width) add("dimensions", p.width + " × " + p.height);
  if (t === "video") { add("length", p.seconds ? duration(p.seconds) : ""); add("codec", p.codec); }
  if (t === "pdf") { add("pages", p.pages); add("title", p.title); }
  if (t === "text" && !p.more) add("lines", p.lines.length);
  if (t === "archive") add("entries", p.count + (p.more ? "+" : ""));
  return rows;
}

// ----- properties -----

// Rows of the permissions grid: who, and the bits for read, write, run.
const PERMISSIONS = [["owner", [256, 128, 64]], ["group", [32, 16, 8]], ["others", [4, 2, 1]]];

// 0o644 -> "rw-r--r--"
function modeString(mode) {
  let out = "";
  for (const who of PERMISSIONS) who[1].forEach((bit, i) => { out += (mode & bit) ? "rwx"[i] : "-"; });
  return out;
}

// 0o644 -> "644"
function modeOctal(mode) { return (mode & 511).toString(8).padStart(3, "0"); }

// Whether `bit` is set on none (0), all (1) or only some (2) of the items.
function bitState(items, bit) {
  const set = items.filter(i => (i.mode & bit) !== 0).length;
  return set === 0 ? 0 : set === items.length ? 1 : 2;
}

// What a click on a permission box does to those items: everything that isn't fully set is
// set, and only a fully set one is cleared.
function bitChange(items, bit) {
  return bitState(items, bit) === 1 ? { set: 0, clear: bit } : { set: bit, clear: 0 };
}

// 4182016 -> "4,182,016"
function grouped(n) {
  return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

// "4,182,016 bytes (4.2 MB)", or just "512 bytes"
function exactSize(n) {
  return grouped(n) + " byte" + (n === 1 ? "" : "s") + (n >= 1000 ? " (" + size(n) + ")" : "");
}

// 2026-12-01 14:07
function longDate(seconds) {
  if (!seconds) return "";
  const d = new Date(seconds * 1000), two = n => (n < 10 ? "0" : "") + n;
  return d.getFullYear() + "-" + two(d.getMonth() + 1) + "-" + two(d.getDate()) + " " + two(d.getHours()) + ":" + two(d.getMinutes());
}

// "2 files, 1 folder"
function kindsSummary(items) {
  const folders = items.filter(i => i.kind === "dir").length, links = items.filter(i => i.kind === "link").length;
  const files = items.length - folders - links;
  return [files ? plural(files, "file") : "", folders ? plural(folders, "folder") : "", links ? plural(links, "link") : ""].filter(x => x).join(", ");
}

// The folder two items share, or "" when they differ.
function commonFolder(items) {
  return items.length && items.every(i => i.where === items[0].where) ? items[0].where : "";
}

// ----- bulk rename -----

// The new names for `names`: `find` is a regular expression (everywhere it matches is replaced), `replace`
// the text for it ($1 is the first group, {n} counts the items that match, {n:02} pads to two digits).
// `taken` are the other names in the folder. Returns { rows: [{ old, now, state, why }], changes, problem, ok }
// where state is "same" | "change" | "bad" | "clash".
function bulkPlan(names, find, replace, taken) {
  const rows = names.map(n => ({ old: n, now: n, state: "same", why: "" }));
  if (find === "") return { rows: rows, changes: 0, problem: "type what to find", ok: false };
  let re;
  try { re = new RegExp(find, "g"); } catch (e) { return { rows: rows, changes: 0, problem: "that isn’t a valid pattern", ok: false }; }
  let counter = 0;
  for (const r of rows) {
    if (r.old.search(re) < 0) continue;
    counter += 1;
    const text = replace.replace(/\{n(?::0?(\d+))?\}/g, (_, width) => String(counter).padStart(width ? parseInt(width, 10) : 1, "0"));
    re.lastIndex = 0;
    r.now = r.old.replace(re, text);
    if (r.now !== r.old) r.state = "change";
  }
  // names that are being given up: the old names of the items that change (not of the ones that stay)
  const going = new Set(rows.filter(r => r.state === "change").map(r => r.old)), seen = {};
  for (const r of rows) {
    if (r.state !== "change") continue;
    const problem = nameProblem(r.now);
    if (problem) { r.state = "bad"; r.why = problem; continue; }
    if (seen[r.now]) { r.state = "clash"; r.why = "same as another new name"; continue; }
    seen[r.now] = true;
    if (taken.indexOf(r.now) >= 0 && !going.has(r.now)) { r.state = "clash"; r.why = "already exists"; }
  }
  const changes = rows.filter(r => r.state === "change").length;
  const broken = rows.some(r => r.state === "bad" || r.state === "clash");
  return { rows: rows, changes: changes, problem: broken ? "some names can’t be used" : changes === 0 ? "nothing matches" : "", ok: changes > 0 && !broken };
}

// ----- running programs -----

// A file you could run: it has a run bit set (the helper says so in "exec").
function runnable(entry) { return !!entry && entry.exec === true && !entry.dir; }

// Archives that Extract is offered on, and the folder one would unpack into: "a.tar.gz" -> "a".
function isArchive(entry) { return !!entry && typeof entry.name === "string" && !entry.dir && kindName(entry) === "arc"; }
function archiveStem(name) {
  const dot = name.lastIndexOf(".");
  let stem = dot > 0 ? name.slice(0, dot) : name;
  if (/\.tar$/i.test(stem)) stem = stem.slice(0, -4);
  return stem || name;
}

function isAppImage(name) { return /\.appimage$/i.test(name || ""); }

// ----- open with -----

// The apps shown for what was typed (any letters of the name, in order).
function appsFor(apps, filter) {
  return filter ? apps.filter(a => matches(a.name, filter)) : apps;
}

// "always use Viewer for image/png": what the checkbox promises.
function alwaysLabel(app, mime) {
  return "always use " + (app ? app.name : "this app") + " for " + mime;
}

// ----- marks -----

// The marks after a ctrl-click on `entryUri`: the item that is selected now is
// part of the selection too, so it is marked along with the one clicked.
function ctrlClickMarks(marks, currentUri, entryUri) {
  const next = Object.assign({}, marks);
  if (Object.keys(next).length === 0 && currentUri && currentUri !== entryUri) next[currentUri] = true;
  if (next.hasOwnProperty(entryUri)) delete next[entryUri];
  else next[entryUri] = true;
  return next;
}

// The marks once the highlight is about to move away (ctrl-arrows): what is selected stays selected.
function keepSelected(marks, currentUri) {
  const next = Object.assign({}, marks);
  if (Object.keys(next).length === 0 && currentUri) next[currentUri] = true;
  return next;
}

// ----- right-click menus -----

// The items of a menu, as plain data: { icon, label, key, act, sub, off, red, bold } or
// { sep: true } or { head }. `s` is what decides them: { entry, count, size, clip: { n } | null,
// hidden, view, sort, isText, local }. Only what works is offered.
const SEP = { sep: true };

function menuItems(kind, s) {
  const items = menuFor(kind, s);
  if (!s.noTrash) return items;
  // on a phone or server there is no Trash to move to
  return items.map(i => i.act !== "trash" ? i : Object.assign({}, i, { label: i.label.replace(/Move (\d+ )?to Trash/, (all, n) => "Delete " + (n || "") + "permanently…") }));
}

function menuFor(kind, s) {
  const I = (icon, label, key, act, o) => Object.assign({ icon: icon, label: label, key: key || "", act: act }, o || {});
  const clip = s.clip ? plural(s.clip.n, "item") : "";
  // the sidebar: a place, a drive, the Trash
  if (kind === "place") return [
    I("folder-open", "Open", "⏎", "go", { bold: true }),
    ...(s.local ? [I("terminal-window", "Open terminal here", "", "folderterminal")] : []),
    I("info", "Properties", "", "folderprops")];
  if (kind === "drive" && s.mounted === false && s.driveKind !== "network") return [I("hard-drive", "Mount and open", "⏎", "mount", { bold: true })];
  // a network place with nothing mounted: all there is to do is try again
  if (kind === "drive" && s.driveKind === "network" && s.state === "offline")
    return [s.connectable ? I("plugs-connected", "Connect now", "", "connect", { bold: true }) : I("plugs-connected", "Connect now", "", "connect", { off: true })];
  if (kind === "drive") {
    const what = s.driveKind || "removable";   // internal | removable | network
    return [
      I("folder-open", "Open", "⏎", "go", { bold: true }),
      ...(s.local ? [I("terminal-window", "Open terminal here", "", "folderterminal")] : []),
      ...(what === "network" && s.state === "stale" && s.connectable ? [I("plugs-connected", "Reconnect", "", "connect")] : []),
      ...(what === "removable" || (s.gvfs && s.mounted !== false) ? [SEP, I("eject", s.gvfs && what === "network" ? "Disconnect" : s.removable ? "Eject" : "Unmount", "", "eject")] : []), SEP,
      I("info", "Properties", "", "folderprops")];
  }
  if (kind === "trash") return [
    I("folder-open", "Open", "⏎", "go", { bold: true }),
    s.trashCount ? I("arrow-counter-clockwise", "Restore everything", "", "restoreall") : I("arrow-counter-clockwise", "Restore everything", "", "restoreall", { off: true }), SEP,
    s.trashCount ? I("trash", "Empty Trash…", "", "emptytrash", { red: true }) : I("trash", "Empty Trash…", "", "emptytrash", { off: true })];
  // in the Trash folder itself, things are put back or deleted for good, not moved to the Trash again
  if (s.inTrash && kind === "file") return [
    I("arrow-counter-clockwise", "Restore", "", "restore", { bold: true }),
    I("eye", "Quick look", "space", "look"),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Delete permanently…", "Delete", "purge", { red: true })];
  if (s.inTrash && kind === "folder") return [
    I("arrow-counter-clockwise", "Restore", "", "restore", { bold: true }),
    I("folder-open", "Open", "⏎", "open"),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Delete permanently…", "Delete", "purge", { red: true })];
  if (s.inTrash && kind === "multi") return [
    { head: plural(s.count, "item") + (s.size ? " · " + size(s.size) : "") },
    I("arrow-counter-clockwise", "Restore", "", "restore", { bold: true }),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Delete " + s.count + " permanently…", "Delete", "purge", { red: true })];
  if (s.inTrash && kind === "empty") return [
    s.trashCount ? I("arrow-counter-clockwise", "Restore everything", "", "restoreall", { bold: true }) : I("arrow-counter-clockwise", "Restore everything", "", "restoreall", { off: true }),
    s.trashCount ? I("trash", "Empty Trash…", "", "emptytrash", { red: true }) : I("trash", "Empty Trash…", "", "emptytrash", { off: true }), SEP,
    I("check-square", "Select all", "ctrl A", "selectall"),
    I("sort-ascending", "Sort by", "", "", { sub: "sort" }),
    I("rows", "View", "", "", { sub: "view" }), SEP,
    I("info", "Properties of the Trash", "", "props")];
  if (kind === "file") return [
    I("arrow-square-out", "Open", "⏎", "open", { bold: true }),
    I("app-window", "Open with…", "", "openwith"),
    ...(s.runnable ? [I("play-circle", "Run", "", "run"),
      s.appimage ? I("app-window", "Run with appimage-run", "", "runappimage") : I("terminal-window", "Run in terminal", "", "runterm")] : []),
    I("eye", "Quick look", "space", "look"),
    ...(s.archive ? [SEP, I("file-zip", "Extract here", "", "extracthere"), I("folder-open", "Extract to “" + s.archive + "/”", "", "extractto")] : []),
    ...(s.isText ? [I("code", "Edit in micro", "e", "edit")] : []),
    SEP,
    I("scissors", "Cut", "ctrl X", "cut"), I("copy", "Copy", "ctrl C", "copy"),
    ...(s.local ? [I("link-simple", "Copy path", "", "copypath")] : []),
    I("pencil-simple", "Rename", "F2", "rename"),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Move to Trash", "Delete", "trash", { red: true })];
  if (kind === "folder") return [
    I("folder-open", "Open", "⏎", "open", { bold: true }),
    ...(s.local ? [I("terminal-window", "Open terminal here", "t", "terminal"), I("chart-pie-slice", "Analyze disk usage", "", "analyze")] : []),
    SEP,
    I("scissors", "Cut", "ctrl X", "cut"), I("copy", "Copy", "ctrl C", "copy"),
    ...(s.clip ? [I("clipboard", "Paste " + clip + " into " + s.entry.name, "", "pasteinto")] : []),
    ...(s.local ? [I("link-simple", "Copy path", "", "copypath")] : []),
    I("pencil-simple", "Rename", "F2", "rename"),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Move to Trash", "Delete", "trash", { red: true })];
  if (kind === "multi") return [
    { head: plural(s.count, "item") + (s.size ? " · " + size(s.size) : "") },
    I("scissors", "Cut", "ctrl X", "cut"), I("copy", "Copy", "ctrl C", "copy"),
    ...(s.local ? [I("link-simple", "Copy paths", "", "copypath")] : []),
    I("textbox", "Rename " + s.count + "…", "F2", "bulk"),
    I("info", "Properties", "alt ⏎", "props"), SEP,
    I("trash", "Move " + s.count + " to Trash", "Delete", "trash", { red: true })];
  // empty space
  return [
    I("folder-plus", "New folder", "", "newfolder"),
    I("file-plus", "New file", "", "newfile"),
    s.clip ? I("clipboard", "Paste " + clip, "ctrl V", "paste", { bold: true }) : I("clipboard", "Paste", "ctrl V", "paste", { off: true }),
    SEP,
    ...(s.local ? [I("terminal-window", "Open terminal here", "t", "terminal"), I("chart-pie-slice", "Analyze disk usage", "", "analyze")] : []),
    I("check-square", "Select all", "ctrl A", "selectall"),
    I("sort-ascending", "Sort by", "", "", { sub: "sort" }),
    I("rows", "View", "", "", { sub: "view" }),
    I(s.hidden ? "eye-slash" : "eye", s.hidden ? "Hide hidden files" : "Show hidden files", ".", "hidden"),
    SEP,
    I("info", "Properties of this folder", "", "props")];
}

function menuSub(name, s) {
  const I = (on, label, key, act) => ({ icon: on ? "check" : "", label: label, key: key || "", act: act });
  if (name === "sort") return [["name", "Name"], ["size", "Size"], ["modified", "Modified"], ["kind", "Kind"]].map(x => I(s.sort === x[0], x[1], "", "sort:" + x[0]));
  if (name === "view") return [["columns", "Columns", "1"], ["list", "List", "2"], ["grid", "Grid", "3"]].map(x => I(s.view === x[0], x[1], x[2], "view:" + x[0]));
  return [];
}

// How tall a panel of these items is (the menu is placed from this).
function menuHeight(items) {
  return items.reduce((sum, it) => sum + (it.sep ? 9 : it.head !== undefined ? 26 : 28), 10);
}

// The next item an arrow key lands on, skipping separators, headings and dimmed ones; -1 if none.
function menuStep(items, from, direction) {
  const usable = i => !items[i].sep && items[i].head === undefined && !items[i].off;
  const start = from < 0 && direction < 0 ? items.length : from;   // up from nothing: the last one
  for (let n = 1; n <= items.length; n++) {
    const i = ((start + direction * n) % items.length + items.length) % items.length;
    if (usable(i)) return i;
  }
  return -1;
}

// ----- moving the selection -----

// Where an arrow-type key goes from `current` in a list of `count` items, or -1 when
// the key isn't one that moves. `row` is how far up/down goes (the grid's row length),
// `page` how far page up/down goes; left and right only move in the grid.
function navTarget(key, current, count, row, page, grid) {
  if (count === 0) return -1;
  const at = current < 0 ? 0 : current;
  const to = {
    Down: current < 0 ? 0 : at + row, Up: current < 0 ? 0 : at - row,
    PageDown: at + page, PageUp: at - page, Home: 0, End: count - 1,
    Right: grid ? (current < 0 ? 0 : at + 1) : null, Left: grid ? (current < 0 ? 0 : at - 1) : null
  }[key];
  return to === undefined || to === null ? -1 : Math.max(0, Math.min(count - 1, to));
}

// With every item marked, a plain arrow goes to the very first or last one.
function edgeTarget(key, count, grid) {
  if (count === 0) return -1;
  if (key === "Up" || grid && key === "Left") return 0;
  if (key === "Down" || grid && key === "Right") return count - 1;
  return -1;
}

// Type-to-select: the item a typed prefix lands on. `start` is where the search begins;
// it wraps round. One character (or the same one repeated) moves on to the next match.
function typeTarget(names, typed, current, start) {
  if (!typed || names.length === 0) return -1;
  const cycle = /^(.)\1*$/.test(typed.toLowerCase());
  const prefix = cycle ? typed[0].toLowerCase() : typed.toLowerCase();
  const from = cycle ? current + 1 : start;
  for (let i = 0; i < names.length; i++) {
    const at = (Math.max(0, from) + i) % names.length;
    if (names[at].toLowerCase().startsWith(prefix)) return at;
  }
  return -1;
}

// The uris of the items from `from` to `to`, whichever way round.
function between(list, from, to) {
  const out = [];
  for (let i = Math.max(0, Math.min(from, to)); i <= Math.min(list.length - 1, Math.max(from, to)); i++) out.push(list[i].uri);
  return out;
}

// ----- names, and what the operations need -----

function plural(n, word) { return n + " " + word + (n === 1 ? "" : "s"); }

// "name", or "stem (2).ext", "stem (3).ext"... the first not in `taken` (as the helper does).
function freeName(taken, name) {
  const dot = name.lastIndexOf("."), stem = dot > 0 ? name.slice(0, dot) : name, ext = dot > 0 ? name.slice(dot) : "";
  let candidate = name, n = 1;
  while (taken.indexOf(candidate) >= 0) { n += 1; candidate = stem + " (" + n + ")" + ext; }
  return candidate;
}

// Why a typed name can't be used, or "" when it can (the helper checks too).
function nameProblem(name) {
  if (name === "" || name === "." || name === "..") return "that isn’t a usable name";
  if (name.indexOf("/") >= 0) return "a name can’t contain /";
  if (name.indexOf("\u0000") >= 0) return "that isn’t a usable name";
  let bytes = 0;
  for (const ch of name) { const c = ch.codePointAt(0); bytes += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4; }
  return bytes > 255 ? "that name is too long" : "";
}

// ----- the file picker (what an app asking for a file gets; the contract is modules/files/coel_portal.py) -----
//
// spec: { mode: "open" | "folder" | "save" | "savefiles", title, accept, multiple, folder (uri or ""),
//         filters: [{ name, rules: [["glob", "*.png"] | ["mime", "image/*"]] }], filter (index or -1),
//         name (save), names (savefiles) }

// A shell pattern as a regular expression: the whole name, any case. *, ?, [abc], [a-z], [!abc] and
// backslash escapes. The brackets matter: Firefox and Chromium filter uploads with "*.[pP][dD][fF]".
function globRegex(glob) {
  const literal = c => /[.*+?^${}()|[\]\\\/]/.test(c) ? "\\" + c : c;
  let out = "";
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === "*") out += ".*";
    else if (c === "?") out += ".";
    else if (c === "\\" && i + 1 < glob.length) out += literal(glob[++i]);
    else if (c === "[") {
      let start = i + 1;
      const negated = glob[start] === "!" || glob[start] === "^";
      if (negated) start++;
      const end = glob.indexOf("]", start + 1);   // a "]" right at the start is one of the letters
      if (end < 0) { out += "\\["; continue; }
      out += "[" + (negated ? "^" : "") + glob.slice(start, end).replace(/[\\\]\[^]/g, "\\$&") + "]";
      i = end;
    } else out += literal(c);
  }
  try { return new RegExp("^" + out + "$", "i"); }
  catch (e) { return /$^/; }   // a range written backwards and the like: matches nothing
}

// A filter's name for its button. Browsers name some after their own patterns, so "[pP][dD][fF]"
// is read back as "pdf", and a long list is cut short.
function filterLabel(name) {
  const plain = String(name).replace(/\[([a-zA-Z])([a-zA-Z])\]/g, (all, a, b) => a.toLowerCase() === b.toLowerCase() ? a.toLowerCase() : all);
  return plain.length > 40 ? plain.slice(0, 39) + "…" : plain;
}

// Does the entry pass this filter (a name and rules)? No filter passes everything.
function pickMatches(filter, entry) {
  if (!filter || !filter.rules || !filter.rules.length) return true;
  const type = (entry.type || "").toLowerCase();
  // `also`: the subtypes of the MIME rules (a .md is text/plain too), worked out by the portal service
  if ((filter.also || []).indexOf(type) >= 0) return true;
  return filter.rules.some(r => {
    if (r[0] === "glob") return globRegex(r[1]).test(entry.name);
    const want = String(r[1]).toLowerCase();
    if (want === "application/octet-stream" || want === "*/*") return true;   // every file is one
    return want.endsWith("/*") ? type.indexOf(want.slice(0, -1)) === 0 : type === want;
  });
}

// What the folder shows: folders always (you walk through them), files only when something
// would take them: never when a folder is wanted, and only those the chosen filter passes.
function pickShows(spec, entry) {
  if (!spec) return true;
  if (entry.dir) return true;
  if (spec.mode === "folder" || spec.mode === "savefiles") return false;
  return pickMatches(spec.filters && spec.filter >= 0 ? spec.filters[spec.filter] : null, entry);
}

// The files the buttons would hand back, or null when it isn't ready: `chosen` are the
// selected entries, `here` the folder's uri, `name` what is typed in the name field.
function pickResult(spec, chosen, here, name) {
  const inHere = n => (here.replace(/\/+$/, "")) + "/" + encodeURIComponent(n);
  if (spec.mode === "open") {
    const files = chosen.filter(e => !e.dir);
    if (!files.length || files.length !== chosen.length || (!spec.multiple && files.length > 1)) return null;
    return files.map(e => e.uri);
  }
  if (spec.mode === "folder") {
    const dirs = chosen.filter(e => e.dir);
    if (chosen.length && (dirs.length !== chosen.length || (!spec.multiple && dirs.length > 1))) return null;
    return dirs.length ? dirs.map(e => e.uri) : [here];
  }
  if (spec.mode === "save") return nameProblem(name) === "" ? [inHere(name)] : null;
  if (spec.mode === "savefiles") {
    const dirs = chosen.filter(e => e.dir);
    const target = dirs.length === 1 && chosen.length === 1 ? dirs[0].uri : here;
    return (spec.names || []).map(n => target.replace(/\/+$/, "") + "/" + encodeURIComponent(n));
  }
  return null;
}

// Where the name's extension starts, so renaming selects only the stem.
function stemEnd(name) {
  const dot = name.lastIndexOf(".");
  return dot > 0 ? dot : name.length;
}

// The clipboard, shared between windows through a file: { mode, uris, from } or null.
function readClip(text) {
  let found;
  try { found = JSON.parse(text); } catch (e) { return null; }
  if (found === null || typeof found !== "object") return null;
  if ((found.mode !== "copy" && found.mode !== "cut") || !Array.isArray(found.uris) || !found.uris.length) return null;
  if (!found.uris.every(u => typeof u === "string" && u !== "")) return null;
  return { mode: found.mode, uris: found.uris, from: typeof found.from === "string" ? found.from : "" };
}

function writeClip(clip) { return JSON.stringify(clip ? { mode: clip.mode, uris: clip.uris, from: clip.from } : {}) + "\n"; }

// ----- what is remembered between windows -----

const VIEWS = ["columns", "list", "grid"];

const SIDEBAR = { fallback: 236, min: 150, max: 360 };
const PREVIEW = { fallback: 400, min: 240, max: 700 };

function limit(value, range) {
  return typeof value === "number" && isFinite(value) ? Math.max(range.min, Math.min(range.max, Math.round(value))) : range.fallback;
}

// ----- servers (gvfs: sftp://, smb://...) -----

// What can be connected to, and the name gvfs knows each of its aliases by.
const SERVER_SCHEMES = { sftp: "sftp", ssh: "sftp", smb: "smb", cifs: "smb", dav: "dav", webdav: "dav", davs: "davs", webdavs: "davs", ftp: "ftp", ftps: "ftps", nfs: "nfs", afp: "afp" };

// What was typed in "Connect to server" -> { uri, problem }. Takes a URI (ssh:// and cifs:// are
// sftp:// and smb://), a Windows share (\\host\share), or user@host:/path (sftp).
function serverUri(typed) {
  let t = String(typed === undefined || typed === null ? "" : typed).trim();
  if (t === "") return { uri: "", problem: "type where to connect" };
  if (/[\u0000-\u001f\u007f]/.test(t)) return { uri: "", problem: "that isn’t an address" };
  if (t.indexOf("\\\\") === 0) t = "smb://" + t.slice(2).replace(/\\/g, "/");
  t = t.replace(/ /g, "%20");
  let m = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/(.*)$/.exec(t);
  if (!m) {
    const scp = /^(?:([^@\s:\/]+)@)?([^:\/\s]+):(\/.*)?$/.exec(t);
    if (!scp) return { uri: "", problem: "start with sftp://, smb://, davs://, ftp:// or nfs://" };
    t = "sftp://" + (scp[1] ? scp[1] + "@" : "") + scp[2] + (scp[3] || "/");
    m = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/(.*)$/.exec(t);
  }
  const scheme = SERVER_SCHEMES[m[1].toLowerCase()];
  if (!scheme) return { uri: "", problem: "Files can’t connect to " + m[1].toLowerCase() + ":// (try sftp://, smb://, davs://, ftp:// or nfs://)" };
  const host = m[2].split("/")[0].replace(/^[^@]*@/, "");
  if (host === "" || host === ":" || /^:/.test(host)) return { uri: "", problem: "there is no server name in that" };
  return { uri: scheme + "://" + m[2], problem: "" };
}

// A short name for an address: "nas/photos" for smb://me@nas/photos/.
function serverLabel(uri) {
  const rest = String(uri).replace(/^[a-z][a-z0-9+.-]*:\/\//i, "").replace(/\/+$/, "");
  return decodeURIComponent(rest.replace(/^[^@\/]*@/, ""));
}

// The remembered addresses: valid, no repeats, the newest first, a handful.
function cleanServers(list) {
  const out = [];
  for (const s of Array.isArray(list) ? list : []) {
    if (typeof s !== "string") continue;
    const r = serverUri(s);
    if (r.uri === s && out.indexOf(s) < 0) out.push(s);
  }
  return out.slice(0, 8);
}

// ----- selecting with a dragged box -----

// Which items a box covers. `layout` is { row } (the list: rows that tall, as wide as the view)
// or { perRow, cellWidth, cellHeight, width, height } (the grid: the tile inside each cell).
// `box` is two corners in any order, { x0, y0, x1, y1 }, measured from the first item.
function bandHits(layout, count, box) {
  const left = Math.min(box.x0, box.x1), right = Math.max(box.x0, box.x1);
  const top = Math.min(box.y0, box.y1), bottom = Math.max(box.y0, box.y1);
  const out = [];
  if (layout.row) {
    const first = Math.max(0, Math.floor(top / layout.row)), last = Math.min(count - 1, Math.ceil(bottom / layout.row) - 1);
    for (let i = first; i <= last; i++) out.push(i);
    return out;
  }
  const per = Math.max(1, layout.perRow);
  const firstRow = Math.max(0, Math.floor(top / layout.cellHeight)), lastRow = Math.floor(bottom / layout.cellHeight);
  for (let row = firstRow; row <= lastRow; row++) {
    for (let col = 0; col < per; col++) {
      const i = row * per + col, x = col * layout.cellWidth, y = row * layout.cellHeight;
      if (i < count && right > x && left < x + layout.width && bottom > y && top < y + layout.height) out.push(i);
    }
  }
  return out;
}

// state.json -> { view, sidebar, preview, servers }; anything unreadable or unknown gives the defaults.
function readState(text) {
  let found = {};
  try { found = JSON.parse(text); } catch (e) { found = {}; }
  if (found === null || typeof found !== "object") found = {};
  return {
    view: VIEWS.indexOf(found.view) >= 0 ? found.view : "list",
    sidebar: limit(found.sidebar, SIDEBAR),
    preview: limit(found.preview, PREVIEW),
    servers: cleanServers(found.servers)
  };
}

function writeState(state) {
  return JSON.stringify({ view: state.view, sidebar: limit(state.sidebar, SIDEBAR), preview: limit(state.preview, PREVIEW), servers: cleanServers(state.servers) }) + "\n";
}

// A width kept inside its range and leaving `rest` pixels for what is beside it.
function width(value, range, room, rest) {
  return Math.max(range.min, Math.min(value, range.max, room - rest));
}

// ----- what is shown -----

// Letters in order, anywhere in the name.
function matches(name, filter) {
  const n = name.toLowerCase(), f = filter.toLowerCase();
  let i = 0;
  for (let j = 0; j < n.length && i < f.length; j++) if (n[j] === f[i]) i++;
  return i === f.length;
}

const SORTS = ["name", "size", "modified", "kind"];

// `entries` arrive from the helper already ordered: folders first, by name.
// Folders stay on top whichever way you sort; ties keep the name order.
function view(entries, o) {
  const shown = entries.filter(e => (o.hidden || !e.hidden) && (!o.filter || matches(e.name, o.filter)));
  const dir = o.dir < 0 ? -1 : 1;
  if (o.sort === "name" && dir === 1) return shown;
  const value = o.sort === "size" ? e => (e.dir ? 0 : e.size) : o.sort === "modified" ? e => e.mtime : o.sort === "kind" ? e => kind(e).label : null;
  return shown.map((e, i) => ({ e: e, i: i, v: value ? value(e) : i })).sort((a, b) =>
    (b.e.dir - a.e.dir) || (a.v < b.v ? -dir : a.v > b.v ? dir : a.i - b.i)).map(x => x.e);
}

// Where the selection goes after the list changed: the same item if it is still
// there, else whatever now sits where it was.
function reselect(list, uri, index) {
  const found = list.findIndex(e => e.uri === uri || sameFolder(e.uri, uri));
  if (found >= 0) return found;
  return list.length ? Math.max(0, Math.min(index, list.length - 1)) : -1;
}
