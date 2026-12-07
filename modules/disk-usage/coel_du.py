"""coel-du: ncdu does the scan (JSON export), this reads it for the Quickshell
disk usage modal (home/quickshell/du/). Design: example/Disk Usage.dc.html.

  coel_du.py helper                 JSON lines on stdin/stdout, one per shell
  coel_du.py alert                  one JSON line: filesystems running out of room
  coel_du.py root scan PATH         (via pkexec) export on stdout, progress on stderr
  coel_du.py root delete PATH...    (via pkexec) remove, with the same guards as here
  coel_du.py root vacuum            (via pkexec) old journal entries and coredumps

Everything that deletes goes through `refusal()` and `remove_path()`.
"""
import hashlib
import json
import os
import pwd
import re
import shutil
import signal
import stat
import subprocess
import sys
import threading
import time

NCDU = os.environ.get("COEL_DU_NCDU", "ncdu")
PKEXEC = "/run/wrappers/bin/pkexec"
ROOT_BIN = os.environ.get("COEL_DU_ROOT", "")
MAX_ROWS = 400
CACHE_KEEP = ("cliphist", "coel")   # in ~/.cache but not rebuildable
OLD_DOWNLOAD_DAYS = 90
JOURNAL_DAYS = 14
COREDUMP_DAYS = 7
COREDUMPS = "/var/lib/systemd/coredump"


# ---------------------------------------------------------------- places

def under(path, base):
    return path == base or path.startswith(base.rstrip("/") + "/")


def home_dir():
    return os.environ.get("HOME") or pwd.getpwuid(os.getuid()).pw_dir


def cache_dir():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(home_dir(), ".cache")
    return os.path.join(base, "coel", "du")


def unescape_mount(s):
    return re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), s)


def parse_mountinfo(text):
    out = []
    for line in text.splitlines():
        left, _, right = line.partition(" - ")
        a, b = left.split(), right.split()
        if len(a) < 5 or len(b) < 2:
            continue
        out.append({"root": unescape_mount(a[3]), "target": unescape_mount(a[4]),
                    "fstype": b[0], "source": unescape_mount(b[1])})
    return out


def mounts():
    path = os.environ.get("COEL_DU_MOUNTINFO", "/proc/self/mountinfo")
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        return parse_mountinfo(f.read())


def mount_of(path, table):
    """The mount `path` is on: the longest mount point above it, the last one winning."""
    best = None
    for m in table:
        if under(path, m["target"]) and (best is None or len(m["target"]) >= len(best["target"])):
            best = m
    return best


def disk_of(source):
    """The physical disk behind a /dev node (through LUKS), or the source itself."""
    if not source.startswith("/dev/"):
        return source
    try:
        r = subprocess.run(["lsblk", "-s", "-n", "-r", "-o", "NAME,TYPE", source],
                           capture_output=True, text=True, timeout=5)
        for line in r.stdout.splitlines():
            name, _, kind = line.partition(" ")
            if kind == "disk":
                return name
    except (OSError, subprocess.SubprocessError):
        pass
    return source


def drive_sources(table, disk=disk_of):
    """Every block source on the same physical disk as "/"."""
    root = mount_of("/", table)
    if not root:
        return set()
    here = disk(root["source"])
    return {m["source"] for m in table
            if m["source"] == root["source"] or (m["source"].startswith("/dev/") and disk(m["source"]) == here)}


def excludes(path, table, sources):
    """Mount points under `path` a scan must not enter: other filesystems, and
    binds that show files a second time. `sources` are the filesystems allowed."""
    skip = []
    for m in table:
        target = m["target"]
        if target == path or not under(target, path):
            continue
        if m["source"] not in sources:
            skip.append(target)
            continue
        # A bind: another mount of the same filesystem already shows these files elsewhere.
        for base in table:
            if base is m or base["source"] != m["source"] or base["target"] == target:
                continue
            if under(m["root"], base["root"]):
                natural = os.path.normpath(os.path.join(base["target"], os.path.relpath(m["root"], base["root"])))
                if natural != target and under(natural, path) and len(base["root"]) < len(m["root"]):
                    skip.append(target)
                    break
    # Outermost only.
    skip = sorted(set(skip))
    return [s for s in skip if not any(s != o and under(s, o) for o in skip)]


def scan_sources(path, table, disk=disk_of):
    """"/" means this drive (all its filesystems); anything else stays on its own."""
    if path == "/":
        return drive_sources(table, disk)
    m = mount_of(path, table)
    return {m["source"]} if m else set()


def glob_escape(s):
    return re.sub(r"([*?\[\\])", r"\\\1", s)


def ncdu_command(path, skip, out):
    cmd = [NCDU, "--ignore-config", "-1", "-o", out, "--exclude-kernfs"]
    for s in skip:
        cmd += ["--exclude", glob_escape(s)]
    return cmd + ["--", path]


# ---------------------------------------------------------------- guards

SYSTEM_TREES = ("/nix", "/boot", "/etc", "/proc", "/sys", "/dev", "/usr", "/bin", "/sbin", "/lib", "/lib64",
                "/var/lib/nixos")
EXACT = ("/var/lib", "/var/log", "/var/cache", "/var/lib/systemd", "/var/log/journal", COREDUMPS)


def refusal(path, table=None, homes=()):
    """Why `path` may not be removed: "nix", "system", "mount", "bad" or ""."""
    if not path.startswith("/") or os.path.normpath(path) != path or "\0" in path:
        return "bad"
    if under(path, "/nix"):
        return "nix"
    parts = path.strip("/").split("/")
    if len(parts) < 2 or any(under(path, t) for t in SYSTEM_TREES) or path in EXACT:
        return "system"
    if parts[0] == "run" and not (len(parts) >= 5 and parts[1] == "media"):
        return "system"
    if parts[0] == "home" and len(parts) == 2:
        return "system"
    if any(under(h, path) for h in homes if h):
        return "system"
    for m in (mounts() if table is None else table):
        if under(m["target"], path):
            return "mount"
    return ""


def remove_path(path):
    """Remove a file or folder without ever following a symlink, ancestors included."""
    parts = path.strip("/").split("/")
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in parts[:-1]:
            nxt = os.open(part, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = nxt
        name = parts[-1]
        if stat.S_ISDIR(os.stat(name, dir_fd=fd, follow_symlinks=False).st_mode):
            shutil.rmtree(name, dir_fd=fd)
        else:
            os.unlink(name, dir_fd=fd)
    finally:
        os.close(fd)


def needs_root(path):
    """The user cannot remove `path` themselves."""
    parent = os.path.dirname(path)
    if not os.access(parent, os.W_OK | os.X_OK):
        return True
    try:
        st, pst = os.lstat(path), os.stat(parent)
    except OSError:
        return False
    uid = os.getuid()
    if pst.st_mode & stat.S_ISVTX and st.st_uid != uid and pst.st_uid != uid:
        return True
    return st.st_uid != uid and stat.S_ISDIR(st.st_mode) and not os.access(path, os.W_OK | os.X_OK)


# ---------------------------------------------------------------- the tree

class Node:
    __slots__ = ("name", "a", "d", "kids", "ino", "dev", "flag", "size", "asum", "items")

    def __init__(self, info, kids=None):
        self.name = info.get("name", "")
        self.a = info.get("asize", 0)
        self.d = info.get("dsize", 0)
        self.kids = kids
        self.ino = info.get("ino") if info.get("hlnkc") else None
        self.dev = info.get("dev")
        self.flag = "unreadable" if info.get("read_error") else "skipped" if info.get("excluded") else ""
        self.size = self.d
        self.asum = self.a
        self.items = 1

    @property
    def dir(self):
        return self.kids is not None

    def child(self, name):
        for k in self.kids or ():
            if k.name == name:
                return k
        return None


def build(entry, dev=0):
    """An export's [info, child...] arrays as Nodes."""
    if isinstance(entry, list):
        info = entry[0]
        dev = info.get("dev", dev)
        node = Node(info, [])
        node.dev = dev
        node.kids = [build(e, dev) for e in entry[1:]]
        return node
    node = Node(entry)
    node.dev = entry.get("dev", dev)
    return node


def total(node, seen=None):
    """Fill in size / asum / items. A hard-linked file counts once."""
    seen = set() if seen is None else seen
    size, asum, items = node.d, node.a, 1
    if node.ino is not None and node.kids is None:
        key = (node.dev, node.ino)
        if key in seen:
            size = asum = 0
        seen.add(key)
    for k in node.kids or ():
        total(k, seen)
        size += k.size
        asum += k.asum
        items += k.items
    node.size, node.asum, node.items = size, asum, items


def load_export(path):
    with open(path, encoding="utf-8", errors="surrogateescape") as f:
        data = json.load(f)
    root = build(data[3])
    total(root)
    return root


def export_entry(node):
    info = {"name": node.name}
    for key, val in (("asize", node.a), ("dsize", node.d), ("dev", node.dev)):
        if val:
            info[key] = val
    if node.ino is not None:
        info.update(ino=node.ino, hlnkc=True)
    if node.flag == "unreadable":
        info["read_error"] = True
    elif node.flag == "skipped":
        info["excluded"] = "pattern"
    if node.kids is None:
        return info
    return [info] + [export_entry(k) for k in node.kids]


def write_private(path, text):
    tmp = path + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with open(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(text)
    os.replace(tmp, path)


def save_export(root, path):
    write_private(path, json.dumps([1, 2, {"progname": "coel-du"}, export_entry(root)]))


class Tree:
    """One scan: a Node for `path`, addressed by absolute paths."""

    def __init__(self, path, root):
        self.path = path
        self.root = root

    def chain(self, path):
        """Nodes from the scan root down to `path`, or None."""
        if not under(path, self.path):
            return None
        nodes = [self.root]
        rest = path[len(self.path):].strip("/")
        for part in rest.split("/") if rest else ():
            n = nodes[-1].child(part)
            if n is None:
                return None
            nodes.append(n)
        return nodes

    def at(self, path):
        c = self.chain(path)
        return c[-1] if c else None

    def adjust(self, chain, size, asum, items):
        for n in chain:
            n.size -= size
            n.asum -= asum
            n.items -= items

    def drop(self, path):
        """Forget `path` after it was removed. Returns the bytes it held."""
        c = self.chain(path)
        if not c or len(c) < 2:
            return 0
        node = c[-1]
        c[-2].kids.remove(node)
        self.adjust(c[:-1], node.size, node.asum, node.items)
        return node.size

    def splice(self, path, node):
        """Put a rescan of `path` in place of the old one."""
        c = self.chain(path)
        if not c:
            return False
        old = c[-1]
        node.name = old.name
        if len(c) == 1:
            self.root = node
            return True
        c[-2].kids[c[-2].kids.index(old)] = node
        self.adjust(c[:-1], old.size - node.size, old.asum - node.asum, old.items - node.items)
        return True


# ---------------------------------------------------------------- what things are

CATEGORY_NAMES = {
    "Steam": "games", ".steam": "games", "Games": "games", "steamapps": "games",
    "containers": "containers", "docker": "containers",
    ".cache": "cache", "cache": "cache", "Cache": "cache", "caches": "cache",
    "node_modules": "build", ".next": "build",
    "Videos": "media", "Pictures": "media", "Music": "media",
    "Projects": "dev",
    "flatpak": "apps", ".var": "apps",
    "Trash": "trash",
    "Downloads": "downloads",
}


def category(path):
    """The colour group of a path; the deepest telling folder wins."""
    if under(path, "/nix"):
        return "nix"
    for part in reversed(path.split("/")):
        if part == ".nixos":
            return "nix"
        if part in CATEGORY_NAMES:
            return CATEGORY_NAMES[part]
    return ""


def regenerates(path):
    if path.startswith(COREDUMPS) or under(path, "/var/log/journal"):
        return True
    parts = path.split("/")
    if "node_modules" in parts or ".next" in parts:
        return True
    if ".cache" in parts:
        i = parts.index(".cache")
        return len(parts) <= i + 1 or parts[i + 1] not in CACHE_KEEP
    return under(path, "/var/cache")


def by_category(node, path, out):
    """Bytes per category: a categorised folder takes everything in it."""
    cat = category(path)
    if cat or node.kids is None:
        out[cat or "other"] = out.get(cat or "other", 0) + node.size
        return out
    out["other"] = out.get("other", 0) + node.d
    for k in node.kids:
        by_category(k, os.path.join(path, k.name), out)
    return out


def row_for(node, path):
    full = os.path.join(path, node.name)
    flag = ("skipped" if node.flag == "skipped" else "unreadable" if node.flag else
            "nix" if under(full, "/nix") else "regen" if regenerates(full) else "")
    return {"name": node.name, "path": full, "dir": node.dir, "size": node.size, "asize": node.asum,
            "items": node.items, "cat": category(full), "flag": flag}


def listing(tree, path, sort="size", apparent=False):
    node = tree.at(path)
    if node is None or node.kids is None:
        return None
    if sort == "name":
        key = lambda k: (k.name.lower(), k.name)
    elif sort == "items":
        key = lambda k: (-k.items, k.name)
    else:
        key = lambda k: (-(k.asum if apparent else k.size), k.name)
    kids = sorted(node.kids, key=key)
    rows = [row_for(k, path) for k in kids[:MAX_ROWS]]
    for r in rows:
        r["root"] = r["flag"] in ("", "regen") and needs_root(r["path"])
    # The treemap is always by space, whatever the list is sorted by.
    tiles = sorted(node.kids, key=lambda k: -(k.asum if apparent else k.size))
    big = [row_for(k, path) for k in tiles[:14] if k.size > 0]
    rest = tiles[len(big):]
    return {"path": path, "root": tree.path, "size": node.size, "asize": node.asum, "items": node.items - 1,
            "rows": rows, "more": max(0, len(kids) - len(rows)), "tiles": big,
            "rest": {"count": len(rest), "size": sum(k.size for k in rest), "asize": sum(k.asum for k in rest)}}


def fs_numbers(path):
    s = os.statvfs(path)
    return {"total": s.f_blocks * s.f_frsize, "used": (s.f_blocks - s.f_bfree) * s.f_frsize,
            "free": s.f_bavail * s.f_frsize}


def drive_numbers(path, table, disk=disk_of):
    """The filesystem `path` is on; for "/", every filesystem of that drive."""
    mount = mount_of(path, table) or {"source": "?", "fstype": "?", "target": "/"}
    if path != "/":
        return dict(fs_numbers(mount["target"]), name=os.path.basename(mount["source"]),
                    fstype=mount["fstype"], mounted=mount["target"])
    out = {"total": 0, "used": 0, "free": 0}
    done = set()
    for m in table:
        if m["source"] in done or m["source"] not in drive_sources(table, disk):
            continue
        done.add(m["source"])
        for k, v in fs_numbers(m["target"]).items():
            out[k] += v
    return dict(out, name=disk(mount["source"]), fstype="%d filesystems" % len(done) if len(done) > 1 else mount["fstype"],
                mounted="/")


# ---------------------------------------------------------------- cache of scans

def key_for(path):
    if path == home_dir():
        return "home"
    if path == "/":
        return "root"
    if path == "/nix/store":
        return "nix"
    return hashlib.sha1(path.encode("utf-8", "surrogateescape")).hexdigest()[:12]


def export_path(key):
    return os.path.join(cache_dir(), key + ".json")


def meta_path(key):
    return os.path.join(cache_dir(), key + ".meta.json")


def read_json(path, default):
    try:
        with open(path, encoding="utf-8", errors="surrogateescape") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def all_meta():
    try:
        names = os.listdir(cache_dir())
    except OSError:
        return []
    out = [read_json(os.path.join(cache_dir(), n), None) for n in names if n.endswith(".meta.json")]
    return sorted((m for m in out if m), key=lambda m: -m.get("time", 0))


def save_meta(tree, elevated, rescanned=True):
    key = key_for(tree.path)
    old = read_json(meta_path(key), None)
    meta = {"key": key, "path": tree.path, "size": tree.root.size, "items": tree.root.items - 1,
            "elevated": elevated, "time": time.time(),
            "top": {k.name: k.size for k in tree.root.kids or ()}}
    if old:
        if rescanned:
            meta["prev"] = {"time": old.get("time"), "top": old.get("top", {})}
        else:   # removing something is not a new scan
            meta.update(time=old.get("time"), prev=old.get("prev"))
    write_private(meta_path(key), json.dumps(meta))
    return meta


def biggest_change(meta):
    """(name, bytes) that grew most between the last two scans, or None."""
    prev = (meta or {}).get("prev")
    if not prev:
        return None
    grown = [(v - prev["top"].get(k, 0), k) for k, v in meta.get("top", {}).items()]
    if not grown or max(grown)[0] <= 0:
        return None
    delta, name = max(grown)
    return name, delta


# ---------------------------------------------------------------- targets

def removable_mounts(table, user):
    base = "/run/media/%s" % user
    return [m for m in table if under(m["target"], base) and m["target"] != base]


def needs_elevation(path, home, user):
    """Anything outside home asks first; the Nix store and your USB drives are readable."""
    return not (under(path, home) or under(path, "/nix/store") or under(path, "/run/media/%s" % user))


def targets():
    home, user, table = home_dir(), pwd.getpwuid(os.getuid()).pw_name, mounts()
    meta = {m["key"]: m for m in all_meta()}
    out = [{"id": "home", "path": home}, {"id": "root", "path": "/", "elevated": True},
           {"id": "nix", "path": "/nix/store"}]
    for m in removable_mounts(table, user)[:1]:
        try:
            n = fs_numbers(m["target"])
        except OSError:
            continue
        out.append({"id": "usb", "path": m["target"], "label": os.path.basename(m["target"]),
                    "used": n["used"], "total": n["total"]})
    for t in out:
        last = meta.get(key_for(t["path"]))
        t["last"] = {"size": last["size"], "time": last["time"]} if last else None
    fixed = {t["path"] for t in out}
    recent = [{"path": m["path"], "size": m["size"], "time": m["time"], "elevated": m.get("elevated", False)}
              for m in all_meta() if m["path"] not in fixed][:3]
    return {"targets": out, "recent": recent, "home": home, "last": (all_meta() or [None])[0]}


def complete(text):
    """Folders that finish what is typed. `~` is home."""
    home = home_dir()
    if text == "~" or text.startswith("~/"):
        text = home + text[1:]
    cut = text.rfind("/")
    if cut < 0:
        return {"text": text, "dir": "", "options": [], "exists": False}
    base, prefix = text[:cut] or "/", text[cut + 1:]
    options = []
    try:
        with os.scandir(base) as it:
            for e in it:
                if e.name.lower().startswith(prefix.lower()) and (prefix.startswith(".") or not e.name.startswith(".")):
                    # Never follow a link: it may point into a dead network mount.
                    if e.is_dir(follow_symlinks=False):
                        options.append(e.name)
    except OSError:
        pass
    options.sort(key=str.lower)
    path = os.path.normpath(text)
    exists = os.path.isdir(path) and not os.path.islink(path)
    return {"text": text, "dir": base, "options": options[:7], "exists": exists}


# ---------------------------------------------------------------- scanning

PROGRESS = re.compile(r"^\s*([\d ]+) files / ([\d.]+) ([KMGTP]i)?B")
CURRENT = re.compile(r"^\s*#\d+: (.*)$")
UNITS = {None: 1, "Ki": 1024, "Mi": 1024 ** 2, "Gi": 1024 ** 3, "Ti": 1024 ** 4, "Pi": 1024 ** 5}


def parse_progress(line, state):
    """Fold one line of `ncdu -1` into {files, size, path}; True when it changed the counts."""
    m = PROGRESS.match(line)
    if m:
        state["files"] = int(m.group(1).replace(" ", ""))
        state["size"] = int(float(m.group(2)) * UNITS[m.group(3)])
        return True
    m = CURRENT.match(line)
    if m:
        state["path"] = m.group(1)
    return False


def kill_group(proc):
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except (OSError, AttributeError):
        pass


class Scan:
    """One ncdu run, on a thread. `done(ok, tmpfile, why)` is called once."""

    def __init__(self, path, elevated, expected, emit, done):
        self.path, self.elevated, self.expected = path, elevated, expected
        self.emit, self.done = emit, done
        self.cancelled = False
        self.proc = None
        os.makedirs(cache_dir(), mode=0o700, exist_ok=True)
        self.out = os.path.join(cache_dir(), "scan-%d-%d.part" % (os.getpid(), time.monotonic_ns()))
        self.thread = threading.Thread(target=self.run, daemon=True)

    def command(self):
        if self.elevated:
            return [PKEXEC, ROOT_BIN, "scan", self.path]
        table = mounts()
        return ncdu_command(self.path, excludes(self.path, table, scan_sources(self.path, table)), self.out)

    def run(self):
        started, last, state, tail = time.monotonic(), 0.0, {"files": 0, "size": 0, "path": ""}, []
        try:
            fd = os.open(self.out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with open(fd, "wb") as sink:
                # Root's half stops its scan when our end of stdin closes.
                self.proc = subprocess.Popen(
                    self.command(), stdin=subprocess.PIPE if self.elevated else subprocess.DEVNULL,
                    stdout=sink if self.elevated else subprocess.DEVNULL, stderr=subprocess.PIPE,
                    start_new_session=True)
            if self.cancelled:
                self.stop()
            for raw in self.proc.stderr:
                line = raw.decode("utf-8", "replace").rstrip("\n").replace("\x1b[J", "")
                if parse_progress(line, state):
                    pass
                elif line.strip() and not CURRENT.match(line):
                    tail = (tail + [line.strip()])[-3:]
                if state["files"] and time.monotonic() - last > 0.2:
                    last = time.monotonic()
                    self.emit({"ev": "progress", "path": self.path, "files": state["files"], "size": state["size"],
                               "current": state["path"], "total": self.expected, "seconds": int(last - started)})
            code = self.proc.wait()
            self.proc.stderr.close()
        except OSError as e:
            code, tail = -1, [str(e)]
        if self.cancelled:
            why = "cancelled"
        elif self.elevated and code in (126, 127):
            why = "denied"
        else:
            why = "" if code == 0 else (tail[-1] if tail else "ncdu failed (%s)" % code)
        try:
            self.done(self, why)
        finally:
            if os.path.exists(self.out):
                os.unlink(self.out)

    def stop(self):
        self.cancelled = True
        p = self.proc
        if not p:
            return
        if self.elevated and p.stdin:
            try:
                p.stdin.close()
            except OSError:
                pass
        kill_group(p)


# ---------------------------------------------------------------- cleanup

def tree_bytes(path):
    """Disk usage of a file or folder, never following links or leaving its filesystem."""
    try:
        st = os.lstat(path)
    except OSError:
        return 0
    size, dev, stack = st.st_blocks * 512, st.st_dev, [path] if stat.S_ISDIR(st.st_mode) else []
    while stack:
        try:
            with os.scandir(stack.pop()) as it:
                for e in it:
                    try:
                        s = e.stat(follow_symlinks=False)
                    except OSError:
                        continue
                    if s.st_dev != dev:
                        continue
                    size += s.st_blocks * 512
                    if e.is_dir(follow_symlinks=False):
                        stack.append(e.path)
        except OSError:
            continue
    return size


def entries(path):
    try:
        with os.scandir(path) as it:
            return list(it)
    except OSError:
        return []


def cache_items(home):
    return [e.path for e in entries(os.path.join(home, ".cache")) if e.name not in CACHE_KEEP]


def build_dirs(home, depth=6):
    """node_modules and .next folders next to a package.json, outside hidden folders."""
    found, stack = [], [(home, 0)]
    while stack:
        path, level = stack.pop()
        listed = entries(path)
        package = any(e.name == "package.json" for e in listed)
        for e in listed:
            if not e.is_dir(follow_symlinks=False):
                continue
            if e.name in ("node_modules", ".next"):
                if package:
                    found.append(e.path)
            elif not e.name.startswith(".") and level < depth:
                try:
                    if e.stat(follow_symlinks=False).st_dev == os.lstat(path).st_dev:
                        stack.append((e.path, level + 1))
                except OSError:
                    pass
    return sorted(found)


def old_downloads(home, now=None):
    cutoff = (now or time.time()) - OLD_DOWNLOAD_DAYS * 86400
    out = []
    for e in entries(os.path.join(home, "Downloads")):
        try:
            s = e.stat(follow_symlinks=False)
        except OSError:
            continue
        if stat.S_ISREG(s.st_mode) and max(s.st_atime, s.st_mtime) < cutoff:
            out.append((e.path, s.st_blocks * 512))
    return out


def old_files(path, days, now=None):
    cutoff = (now or time.time()) - days * 86400
    out, stack = [], [path]
    while stack:
        for e in entries(stack.pop()):
            try:
                if e.is_dir(follow_symlinks=False):
                    stack.append(e.path)
                    continue
                s = e.stat(follow_symlinks=False)
            except OSError:
                continue
            if stat.S_ISREG(s.st_mode) and s.st_mtime < cutoff:
                out.append((e.path, s.st_blocks * 512))
    return out


def json_command(cmd, timeout=60):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return json.loads(r.stdout) if r.returncode == 0 else None
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


def container_tool():
    return shutil.which("podman") or shutil.which("docker")


def container_bytes(rows):
    """Reclaimable bytes from `podman system df --format json`."""
    total_bytes = 0
    for r in rows or []:
        raw = r.get("RawReclaimable")
        if raw is None:
            m = re.match(r"\s*([\d.]+)\s*([kKMGT]?)i?B", str(r.get("Reclaimable", "")))
            raw = float(m.group(1)) * {"": 1, "K": 1e3, "M": 1e6, "G": 1e9, "T": 1e12}[m.group(2).upper()] if m else 0
        total_bytes += int(raw)
    return total_bytes


def cleanup_rows(emit_row):
    """Only things that come back by themselves. Each row says what its button runs."""
    home = home_dir()

    def row(rid, label, size, why, act, path, command, files=()):
        if size > 0:
            emit_row({"id": rid, "label": label, "size": size, "why": why, "act": act, "path": path,
                      "command": command, "files": list(files)[:6]})

    items = cache_items(home)
    row("cache", "~/.cache", sum(tree_bytes(p) for p in items), "browser, build and package caches · rebuilt on demand",
        "clear", os.path.join(home, ".cache"), "delete everything in ~/.cache except " + ", ".join(CACHE_KEEP), items)

    dirs = build_dirs(home)
    row("build", "node_modules / .next", sum(tree_bytes(p) for p in dirs),
        "%d folders beside a package.json · npm install brings them back" % len(dirs), "clear %d" % len(dirs),
        os.path.dirname(dirs[0]) if dirs else home, "delete these folders", dirs)

    tool = container_tool()
    if tool:
        name = os.path.basename(tool)
        row("containers", name, container_bytes(json_command([tool, "system", "df", "--format", "json"])),
            "unused images, stopped containers, build cache", "prune…", "", name + " system prune --all --force")

    est = json_command(["coel-job", "estimate", "5"], timeout=300)
    if est:
        row("nix", "/nix/store", est.get("bytes", 0), "generations older than the last 5, and dead paths",
            "purge…", "/nix/store", "opens the purge preview (System jobs)")

    old = old_files("/var/log/journal", JOURNAL_DAYS) + old_files(COREDUMPS, COREDUMP_DAYS)
    row("journal", "systemd journal + coredumps", sum(s for _, s in old),
        "journal older than 2 weeks, coredumps older than a week", "vacuum", "/var/log/journal",
        "journalctl --vacuum-time=%ddays · delete coredumps older than %d days" % (JOURNAL_DAYS, COREDUMP_DAYS))

    downloads = old_downloads(home)
    row("downloads", "old downloads", sum(s for _, s in downloads),
        "%d files in Downloads not opened in %d days" % (len(downloads), OLD_DOWNLOAD_DAYS), "review",
        os.path.join(home, "Downloads"), "", [p for p, _ in downloads])


def clean(rid):
    """Run one cleanup row. Returns (bytes freed, error text)."""
    home, errors = home_dir(), []
    if rid in ("cache", "build"):
        paths = cache_items(home) if rid == "cache" else build_dirs(home)
        freed = 0
        table = mounts()
        for p in paths:
            if refusal(p, table, (home,)):
                continue
            size = tree_bytes(p)
            try:
                remove_path(p)
                freed += size
            except OSError as e:
                freed += max(0, size - tree_bytes(p))
                errors.append(str(e))
        return freed, errors[0] if errors else ""
    if rid == "containers":
        tool = container_tool()
        if not tool:
            return 0, "no container tool"
        before = container_bytes(json_command([tool, "system", "df", "--format", "json"]))
        r = subprocess.run([tool, "system", "prune", "--all", "--force"], capture_output=True, text=True)
        if r.returncode:
            return 0, r.stderr.strip()[-200:]
        after = container_bytes(json_command([tool, "system", "df", "--format", "json"]))
        return max(0, before - after), ""
    if rid == "journal":
        def size():
            return sum(s for _, s in old_files("/var/log/journal", 0) + old_files(COREDUMPS, 0))
        before = size()
        r = subprocess.run([PKEXEC, ROOT_BIN, "vacuum"], capture_output=True, text=True)
        if r.returncode:
            return 0, "denied" if r.returncode in (126, 127) else r.stderr.strip()[-200:]
        return max(0, before - size()), ""
    return 0, "nothing to run"


# ---------------------------------------------------------------- the helper

class Helper:
    def __init__(self, out):
        self.out = out
        self.lock = threading.Lock()        # output
        self.guard = threading.RLock()      # tree
        self.tree = None
        self.elevated = False
        self.scan = None

    def emit(self, event):
        with self.lock:
            self.out.write(json.dumps(event) + "\n")
            self.out.flush()

    def handle(self, req):
        fn = getattr(self, "op_" + str(req.get("op", "")), None)
        if not fn:
            return self.emit({"ev": "error", "message": "unknown request"})
        try:
            fn(req)
        except Exception as e:   # one bad request must not end the helper
            self.emit({"ev": "error", "message": "%s: %s" % (type(e).__name__, e)})

    def thread(self, fn, *args):
        def run():
            try:
                fn(*args)
            except Exception as e:
                self.emit({"ev": "error", "message": "%s: %s" % (type(e).__name__, e)})
        threading.Thread(target=run, daemon=True).start()

    def op_targets(self, req):
        self.emit(dict(targets(), ev="targets"))

    def op_complete(self, req):
        self.emit(dict(complete(str(req.get("text", ""))), ev="complete", typed=req.get("text", "")))

    # ---- scanning ----

    def start_scan(self, path, elevated, rescan):
        if self.scan:
            self.scan.stop()
        expected = 0
        old = read_json(meta_path(key_for(path)), None)
        if rescan:
            node = self.tree.at(path)
            expected = node.size if node else 0
        elif old:
            expected = old.get("size", 0)
        elif path in ("/", home_dir()):
            expected = drive_numbers(path, mounts())["used"]
        self.scan = Scan(path, elevated, expected, self.emit, lambda s, why: self.scanned(s, why, rescan))
        self.emit({"ev": "scanning", "path": path, "total": expected, "rescan": rescan, "elevated": elevated})
        self.scan.thread.start()

    def op_scan(self, req):
        path = os.path.normpath(str(req.get("path", "")))
        if not path.startswith("/") or not os.path.isdir(path):
            return self.emit({"ev": "scanfail", "path": path, "why": "not a folder"})
        path = os.path.realpath(path)
        self.start_scan(path, needs_elevation(path, home_dir(), pwd.getpwuid(os.getuid()).pw_name), False)

    def op_rescan(self, req):
        path = str(req.get("path", ""))
        with self.guard:
            if not self.tree or not self.tree.at(path):
                return
        self.start_scan(path, self.elevated or needs_elevation(path, home_dir(), pwd.getpwuid(os.getuid()).pw_name), True)

    def op_cancel(self, req):
        if self.scan:
            self.scan.stop()

    def scanned(self, scan, why, rescan):
        if scan is not self.scan:
            return
        if not why:
            try:
                node = load_export(scan.out)
            except (OSError, ValueError, IndexError, RecursionError) as e:
                why = "could not read the export: %s" % e
        if why:
            self.scan = None
            return self.emit({"ev": "scanfail", "path": scan.path, "why": why, "rescan": rescan})
        with self.guard:
            if rescan and self.tree and self.tree.splice(scan.path, node):
                pass
            else:
                node.name = scan.path
                self.tree = Tree(scan.path, node)
                self.elevated = scan.elevated
            self.save(True)
        self.scan = None
        self.emit(dict(self.summary(), ev="opened", rescan=rescan, scanned=scan.path))

    def save(self, rescanned):
        save_export(self.tree.root, export_path(key_for(self.tree.path)))
        save_meta(self.tree, self.elevated, rescanned)

    def summary(self):
        with self.guard:
            tree = self.tree
            meta = read_json(meta_path(key_for(tree.path)), {})
            cats = by_category(tree.root, tree.path, {})
            return {"root": tree.path, "size": tree.root.size, "items": tree.root.items - 1,
                    "time": meta.get("time", time.time()), "elevated": self.elevated,
                    "segments": sorted(([k, v] for k, v in cats.items() if v > 0), key=lambda s: (s[0] == "other", -s[1])),
                    "disk": drive_numbers(tree.path, mounts())}

    def op_open(self, req):
        path = str(req.get("path", ""))
        meta = read_json(meta_path(key_for(path)), None)
        if not meta:
            return self.emit({"ev": "scanfail", "path": path, "why": "never scanned"})
        node = load_export(export_path(meta["key"]))
        with self.guard:
            self.tree = Tree(meta["path"], node)
            self.elevated = meta.get("elevated", False)
        self.emit(dict(self.summary(), ev="opened", rescan=False, scanned=""))

    # ---- looking ----

    def op_list(self, req):
        with self.guard:
            out = self.tree and listing(self.tree, str(req.get("path", "")), req.get("sort", "size"),
                                        bool(req.get("apparent")))
        self.emit(dict(out, ev="list") if out else {"ev": "nolist", "path": req.get("path", "")})

    def op_info(self, req):
        path = str(req.get("path", ""))
        with self.guard:
            node = self.tree and self.tree.at(path)
            if not node:
                return
            folders, links, stack = 0, 0, list(node.kids or ())
            while stack:
                n = stack.pop()
                if n.kids is not None:
                    folders += 1
                    stack.extend(n.kids)
                elif n.ino is not None:
                    links += 1
            out = {"ev": "info", "path": path, "name": node.name, "dir": node.dir, "size": node.size,
                   "asize": node.asum, "items": node.items - 1 if node.dir else 1, "folders": folders,
                   "links": links, "modified": 0, "owner": ""}
        try:
            st = os.lstat(path)
            out["modified"] = st.st_mtime
            out["owner"] = pwd.getpwuid(st.st_uid).pw_name
        except (OSError, KeyError):
            pass
        self.emit(out)

    def op_nix(self, req):
        def work():
            keep = json_command(["coel-job", "estimate", "5"], timeout=300)
            dead = json_command(["coel-job", "estimate", "100000"], timeout=300)
            if not keep or not dead:
                return self.emit({"ev": "nix", "error": "could not ask coel-job"})
            self.emit({"ev": "nix", "store": dead["store"], "dead": dead["bytes"],
                       "live": dead["store"] - dead["bytes"], "old": max(0, keep["bytes"] - dead["bytes"])})
        self.thread(work)

    # ---- removing ----

    def op_remove(self, req):
        """mode "trash" (gio) or "delete". Root-owned paths can only be deleted."""
        mode, paths = req.get("mode"), [str(p) for p in req.get("paths", [])]
        if mode not in ("trash", "delete") or not paths:
            return self.emit({"ev": "error", "message": "nothing to remove"})
        self.thread(self.remove, mode, paths)

    def remove(self, mode, paths):
        table, home = mounts(), home_dir()
        done, errors, mine, theirs = [], [], [], []
        with self.guard:
            tree = self.tree
            known = [p for p in paths if tree and p != tree.path and tree.at(p)]
        for p in paths:
            why = "not in this scan" if p not in known else refusal(p, table, (home,))
            if why:
                errors.append("%s: %s" % (p, {"nix": "managed by Nix", "system": "part of the system",
                                              "mount": "has a drive mounted in it", "bad": "bad path"}.get(why, why)))
            else:
                (theirs if needs_root(p) else mine).append(p)
        for p in mine:
            try:
                if mode == "delete":
                    remove_path(p)
                else:
                    r = subprocess.run(["gio", "trash", "--", p], capture_output=True, text=True)
                    if r.returncode:
                        raise OSError(r.stderr.strip())
                done.append(p)
            except OSError as e:
                errors.append("%s: %s" % (p, e.strerror or e))
        if theirs and mode == "trash":
            errors.append("root-owned files can't go to your Trash: D deletes them")
        elif theirs:
            r = subprocess.run([PKEXEC, ROOT_BIN, "delete"] + theirs, capture_output=True, text=True)
            if r.returncode in (126, 127):
                errors.append("not authorized")
            else:
                done += [p for p in theirs if not os.path.lexists(p)]
                if r.returncode:
                    errors.append(r.stderr.strip()[-200:])
        freed = 0
        with self.guard:
            if tree is self.tree:
                for p in done:
                    freed += tree.drop(p)
                if done:
                    self.save(False)
            summary = self.summary() if self.tree else None
        self.emit({"ev": "removed", "mode": mode, "paths": done, "freed": freed if mode == "delete" else 0,
                   "moved": freed, "errors": errors, "summary": summary})

    # ---- cleanup ----

    def op_cleanup(self, req):
        def work():
            self.emit({"ev": "cleanup-start"})
            cleanup_rows(lambda row: self.emit({"ev": "cleanup-row", "row": row}))
            self.emit({"ev": "cleanup-done"})
        self.thread(work)

    def op_clean(self, req):
        rid = str(req.get("id", ""))

        def work():
            freed, error = clean(rid)
            self.emit({"ev": "cleaned", "id": rid, "freed": freed, "error": error})
        self.thread(work)

    def op_disk(self, req):
        path = str(req.get("path", "")) or home_dir()
        self.emit({"ev": "disk", "disk": drive_numbers(path, mounts())})


def run_helper():
    helper = Helper(sys.stdout)
    for line in sys.stdin:
        try:
            req = json.loads(line)
        except ValueError:
            continue
        helper.handle(req)
    if helper.scan:
        helper.scan.stop()
        helper.scan.thread.join(2)
    return 0


# ---------------------------------------------------------------- disk almost full

def alert_state(samples, warned, path, numbers, now):
    """(alert or None, samples, warned): warn once while under 10 % free."""
    samples = [s for s in samples if now - s[0] < 8 * 86400]
    if not samples or now - samples[-1][0] > 6 * 3600:
        samples = samples + [[now, numbers["free"]]]
    low = numbers["total"] > 0 and numbers["free"] / numbers["total"] < 0.10
    if not low:
        return None, samples, False
    week = [s for s in samples if now - s[0] <= 7 * 86400]
    return ({"path": path, "percent": round(100 * (1 - numbers["free"] / numbers["total"])),
             "free": numbers["free"], "down": max(0, week[0][1] - numbers["free"]) if week else 0},
            samples, True) if not warned else (None, samples, True)


def run_alert():
    state_file = os.path.join(cache_dir(), "alert.state")
    state = read_json(state_file, {})
    table, now, alerts, seen = mounts(), time.time(), [], set()
    for path in ("/nix", home_dir()):
        mount = mount_of(path, table)
        if not mount or mount["source"] in seen or not mount["source"].startswith("/dev/"):
            continue
        seen.add(mount["source"])
        entry = state.get(mount["target"], {})
        alert, samples, warned = alert_state(entry.get("samples", []), entry.get("warned", False),
                                             mount["target"], fs_numbers(mount["target"]), now)
        state[mount["target"]] = {"samples": samples, "warned": warned}
        if alert:
            meta = read_json(meta_path("home" if under(home_dir(), mount["target"]) else "root"), None)
            change = biggest_change(meta)
            alert["change"] = {"path": os.path.join(meta["path"], change[0]), "bytes": change[1]} if change else None
            alerts.append(alert)
    os.makedirs(cache_dir(), mode=0o700, exist_ok=True)
    write_private(state_file, json.dumps(state))
    print(json.dumps({"alerts": alerts}))
    return 0


# ---------------------------------------------------------------- root's half

def root_scan(path):
    if not path.startswith("/") or os.path.normpath(path) != path or not os.path.isdir(path):
        print("not a folder", file=sys.stderr)
        return 2
    table = mounts()
    proc = subprocess.Popen(ncdu_command(path, excludes(path, table, scan_sources(path, table)), "-"),
                            stdin=subprocess.DEVNULL, start_new_session=True)

    def watch():   # the caller can't signal us; it closes the pipe instead
        while os.read(0, 64):
            pass
        kill_group(proc)

    threading.Thread(target=watch, daemon=True).start()
    return proc.wait()


def root_delete(paths, homes):
    failed = 0
    for p in paths:
        why = refusal(p, None, homes)
        if why:
            print("%s: refused (%s)" % (p, why), file=sys.stderr)
            failed = 1
            continue
        try:
            remove_path(p)
        except OSError as e:
            print("%s: %s" % (p, e.strerror or e), file=sys.stderr)
            failed = 1
    return failed


def root_vacuum():
    code = subprocess.run(["journalctl", "--vacuum-time=%ddays" % JOURNAL_DAYS]).returncode
    for p, _ in old_files(COREDUMPS, COREDUMP_DAYS):
        try:
            remove_path(p)
        except OSError as e:
            print("%s: %s" % (p, e.strerror or e), file=sys.stderr)
            code = 1
    return code


def run_root(argv):
    if os.geteuid() != 0:
        print("this half runs as root", file=sys.stderr)
        return 2
    if len(argv) == 2 and argv[0] == "scan":
        return root_scan(argv[1])
    if len(argv) >= 2 and argv[0] == "delete":
        return root_delete(argv[1:], [u.pw_dir for u in pwd.getpwall() if u.pw_uid >= 1000] + ["/root"])
    if argv == ["vacuum"]:
        return root_vacuum()
    print("usage: scan PATH | delete PATH... | vacuum", file=sys.stderr)
    return 2


def main(argv):
    sys.setrecursionlimit(5000)   # deep trees
    if argv[:1] == ["helper"]:
        return run_helper()
    if argv[:1] == ["alert"]:
        return run_alert()
    if argv[:1] == ["root"]:
        return run_root(argv[1:])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
