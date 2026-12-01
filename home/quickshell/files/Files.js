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

function label(uri, home) {
  if (sameFolder(uri, uriOf(home))) return "home";
  const p = pathOf(uri).replace(/\/+$/, "");
  return p === "" ? "/" : p.slice(p.lastIndexOf("/") + 1);
}

// Breadcrumbs, starting at ~ inside home and at / outside. `compact` keeps the
// start and the last two; the "…" between them has no uri (it opens the path field).
function crumbs(uri, home, compact) {
  const chain = [];
  for (let u = uri; u !== ""; u = parent(u)) {
    const inHome = sameFolder(u, uriOf(home));
    const p = pathOf(u);
    chain.unshift({ uri: u, icon: inHome ? "house" : "", label: inHome ? "~" : p === "/" ? "/" : p.replace(/\/+$/, "").split("/").pop() });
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
  ["img", "png jpg jpeg gif webp svg bmp heic avif tif tiff ico"],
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

// ----- what is remembered between windows -----

const VIEWS = ["columns", "list", "grid"];

const SIDEBAR = { fallback: 236, min: 150, max: 360 };
const PREVIEW = { fallback: 400, min: 240, max: 700 };

function limit(value, range) {
  return typeof value === "number" && isFinite(value) ? Math.max(range.min, Math.min(range.max, Math.round(value))) : range.fallback;
}

// state.json -> { view, sidebar, preview }; anything unreadable or unknown gives the defaults.
function readState(text) {
  let found = {};
  try { found = JSON.parse(text); } catch (e) { found = {}; }
  if (found === null || typeof found !== "object") found = {};
  return {
    view: VIEWS.indexOf(found.view) >= 0 ? found.view : "list",
    sidebar: limit(found.sidebar, SIDEBAR),
    preview: limit(found.preview, PREVIEW)
  };
}

function writeState(state) {
  return JSON.stringify({ view: state.view, sidebar: limit(state.sidebar, SIDEBAR), preview: limit(state.preview, PREVIEW) }) + "\n";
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
