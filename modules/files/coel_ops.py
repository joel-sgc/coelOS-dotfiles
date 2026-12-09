"""File operations for the file manager (see coel_files.py for the protocol).

Every job runs in its own thread with synchronous GIO calls and reports through
`emit` from the main loop. Rules that hold for all of them:

  * nothing is ever overwritten without being asked: a name that is taken goes to
    the window as a "conflict" and the job waits for the answer;
  * links are copied as links and never followed; special files (pipes, devices,
    sockets) are not copied;
  * a folder can't be moved or copied into itself;
  * names come from GIO children (a single path component), never from a string
    that could say "../";
  * a failure on one item is recorded and the others carry on;
  * moving between filesystems copies first and removes the original only after
    the copy succeeded.

Trash follows the freedesktop spec for the home trash on the same filesystem
(so it is shared with every other app, and can be undone); anywhere else GIO's
own trash is used, which can't be undone from here.
"""

import datetime
import itertools
import os
import shutil
import stat
import subprocess
import tempfile
import threading
import time
from urllib.parse import quote, unquote

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

NOFOLLOW = Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS
INFO = "standard::name,standard::type,standard::size,standard::is-symlink,time::modified,unix::device"
CHUNK = 4 * 1024 * 1024  # copied between progress reports and chances to cancel
partials = itertools.count()
REPORT_EVERY = float(os.environ.get("COEL_FILES_REPORT_EVERY", "0.15"))  # seconds between progress events (tests ask for 0)


class Cancelled(Exception):
    pass


class Failed(Exception):
    """One item could not be done; the message is shown to the user."""


def stat_is_regular(mode):
    return stat.S_ISREG(mode)


def say(error):
    return error.message if isinstance(error, GLib.Error) else str(error)


# ----- names -----

def check_name(name):
    """A new name for one item: text, one path component, something real."""
    if not isinstance(name, str) or name in ("", ".", ".."):
        raise Failed("that isn't a usable name")
    if "/" in name or "\0" in name:
        raise Failed("a name can't contain /")
    if len(name.encode("utf-8", "surrogateescape")) > 255:
        raise Failed("that name is too long")
    return name


def local_path(file):
    """The path of a file on an ordinary filesystem, or None for anything gvfs provides (phones, servers).
    Those have paths too, under $XDG_RUNTIME_DIR/gvfs, but that folder can't do what a disk can: over MTP
    it refuses permissions, timestamps and writing in place, so everything there goes through GIO."""
    if file.get_uri_scheme() != "file":
        return None
    path = file.get_path()
    fuse = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}", "gvfs") + os.sep
    return None if path is None or (path + os.sep).startswith(fuse) else path


def same_mount(a, b):
    """Two places on one phone or server."""
    first, second = a.get_uri(), b.get_uri()
    return not first.startswith("file:") and first.split("/")[:3] == second.split("/")[:3]


def keeps_names(a, b):
    """A copy or move within one phone is done by the phone itself, which keeps the file's own name
    whatever was asked for (seen with gvfs MTP: copying b.txt "as c.txt" made another b.txt)."""
    return a.get_uri_scheme() in ("mtp", "gphoto2") and same_mount(a, b)


def same_device(a, b):
    """Are these two on one filesystem (so that moving is a rename)? False when it can't tell."""
    first, second = local_path(a), local_path(b)
    if first is None or second is None:
        return same_mount(a, b)
    try:
        return os.lstat(first).st_dev == os.stat(second).st_dev
    except OSError:
        return False


def split_extension(name):
    dot = name.rfind(".")
    return (name[:dot], name[dot:]) if dot > 0 else (name, "")


def archive_stem(name):
    """"photos.tar.gz" -> "photos", "a.zip" -> "a"."""
    stem, ext = split_extension(name)
    if stem.lower().endswith(".tar"):
        stem = stem[:-4]
    return stem or name


def free_name(folder, name):
    """name, or "stem (2).ext", "stem (3).ext"... the first one not taken."""
    stem, ext = split_extension(name)
    candidate, n = name, 1
    while exists(folder.get_child(candidate)):
        n += 1
        candidate = f"{stem} ({n}){ext}"
    return candidate


def exists(file):
    """Is something there? On a phone this has to be read from its folder's listing: after a move, gvfs
    still answers for the OLD path until the folder is listed again, and "replacing" that ghost deletes
    the file that was moved (seen on a real phone)."""
    parent = file.get_parent() if file.get_uri_scheme() in ("mtp", "gphoto2") else None
    if parent is not None:
        try:
            name = file.get_basename()
            return any(info.get_name() == name for info in parent.enumerate_children("standard::name", NOFOLLOW, None))
        except GLib.Error:
            return False
    try:
        file.query_info("standard::type", NOFOLLOW, None)
        return True
    except GLib.Error:
        return False


def describe(file):
    info = file.query_info(INFO, NOFOLLOW, None)
    return {"size": info.get_size(), "mtime": info.get_attribute_uint64("time::modified"),
            "dir": info.get_file_type() == Gio.FileType.DIRECTORY}


# ----- the trash -----

def trash_root():
    return os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "Trash")


def trash_into_home(path):
    """Move `path` into the home trash by the spec; return the trashed file's URI,
    or None when it lives on another filesystem (the caller falls back to GIO)."""
    root = trash_root()
    files, info = os.path.join(root, "files"), os.path.join(root, "info")
    for d in (root, files, info):
        os.makedirs(d, mode=0o700, exist_ok=True)
    stat = os.lstat(path)
    if os.stat(files).st_dev != stat.st_dev:
        return None
    if os.path.realpath(os.path.dirname(path)).startswith(os.path.realpath(root)):
        raise Failed("that is already in the Trash")
    base = os.path.basename(path)
    stored = ""
    for n in range(1, 10000):
        candidate = base if n == 1 else f"{base}.{n}"
        if os.path.lexists(os.path.join(files, candidate)):
            continue
        try:  # claim the name: the info file is created exclusively
            fd = os.open(os.path.join(info, candidate + ".trashinfo"), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        except FileExistsError:
            continue
        stored = candidate
        break
    if not stored:
        raise Failed("the Trash has too many items with that name")
    when = datetime.datetime.now().strftime("%Y-%m-%dT%H:%M:%S")
    with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
        f.write(f"[Trash Info]\nPath={quote(os.fsencode(os.path.abspath(path)), safe='/')}\nDeletionDate={when}\n")
    try:
        os.rename(path, os.path.join(files, stored))
    except OSError:
        os.unlink(os.path.join(info, stored + ".trashinfo"))
        raise
    return Gio.File.new_for_path(os.path.join(files, stored)).get_uri()


def trash_files():
    return os.path.join(trash_root(), "files")


def in_trash(path):
    """Is `path` one of the things directly in the home trash? (Only those can be restored or deleted.)"""
    return os.path.dirname(os.path.normpath(path)) == os.path.normpath(trash_files())


def original_of(trashed_path):
    """Where a trashed thing came from, from its .trashinfo; raises Failed when that isn't known."""
    info = os.path.join(trash_root(), "info", os.path.basename(trashed_path) + ".trashinfo")
    try:
        with open(info, encoding="utf-8", errors="surrogateescape") as f:
            for line in f:
                if line.startswith("Path="):
                    where = unquote(line[5:].strip(), errors="surrogateescape")
                    if os.path.isabs(where):
                        return where
    except OSError:
        pass
    raise Failed("it doesn't say where it came from")


def remove_tree(path):
    """Delete a file, link or folder (links are removed, not followed)."""
    if os.path.isdir(path) and not os.path.islink(path):
        def fix(function, target, _error):  # a folder that forbids it: allow it, try again
            for folder in (os.path.dirname(target), target):
                if os.path.isdir(folder) and not os.path.islink(folder):
                    os.chmod(folder, 0o700)
            function(target)

        shutil.rmtree(path, onerror=fix)
    else:
        os.unlink(path)


def forget_trash_info(trashed_path):
    """After a restore: the .trashinfo of what came out of the trash."""
    files = os.path.join(trash_root(), "files")
    if os.path.dirname(trashed_path) == files:
        try:
            os.unlink(os.path.join(trash_root(), "info", os.path.basename(trashed_path) + ".trashinfo"))
        except OSError:
            pass


def drop_plan(uris, dest_uri):
    """What dropping `uris` into `dest_uri` would do, for the hint shown while dragging."""
    dest = Gio.File.new_for_uri(dest_uri)
    path = dest.get_path()
    sources = [Gio.File.new_for_uri(u) for u in uris]
    parents = [s.get_parent() for s in sources]
    return {
        "count": len(uris),
        "local": bool(path) and all(s.get_path() for s in sources),
        "writable": bool(path) and os.access(path, os.W_OK | os.X_OK),
        "same_folder": bool(parents) and all(p is not None and p.equal(dest) for p in parents),
        "same_device": bool(sources) and all(same_device(s, dest) for s in sources),
    }


# ----- one job -----

class Job:
    def __init__(self, emit, spec):
        self.emit = emit
        self.spec = spec
        self.id = spec["id"]
        self.kind = spec["kind"]
        self.cancel = Gio.Cancellable()
        self.answered = threading.Event()
        self.answer = None
        self.policy = None  # "replace" | "keep" | "skip" once "do the same" was ticked
        self.results, self.failed = [], []
        self.total = self.done = 0
        self.finished_items = 0
        self.last_report = 0.0
        self.thread = threading.Thread(target=self.main, daemon=True)

    def start(self):
        self.thread.start()

    def stop(self):
        self.cancel.cancel()
        self.answered.set()

    def resolve(self, how, everywhere):
        self.answer = (how, everywhere)
        self.answered.set()

    # -- output, always from the main loop --
    def send(self, **message):
        GLib.idle_add(lambda: self.emit(req=None, **message) or GLib.SOURCE_REMOVE)

    def progress(self, name, force=False):
        now = time.monotonic()
        if force or now - self.last_report >= REPORT_EVERY:
            self.last_report = now
            self.send(event="job", id=self.id, done=self.done, total=self.total, count=self.finished_items,
                      of=len(self.spec.get("items", [])) or 1, name=name)

    def check(self):
        if self.cancel.is_cancelled():
            raise Cancelled()

    # -- the work --
    def main(self):
        try:
            getattr(self, "do_" + self.kind.replace("-", "_"))()
        except Cancelled:
            pass
        except Exception as e:  # a bug here must not leave the window waiting
            self.failed.append({"uri": "", "name": "", "message": say(e)})
        if self.kind in ("copy", "move") and not self.cancel.is_cancelled():
            self.progress("", force=True)
        self.send(event="job-done", id=self.id, kind=self.kind, cancelled=self.cancel.is_cancelled(),
                  results=self.results, failed=self.failed)

    def each(self, items, work):
        for item in items:
            self.check()
            uri = item if isinstance(item, str) else item.get("from") or item.get("trash") or item.get("to") or ""
            name = unquote(uri.rstrip("/").rsplit("/", 1)[-1])
            self.progress(name, force=True)
            try:
                work(item)
            except Cancelled:
                raise
            except (GLib.Error, OSError, Failed) as e:
                self.failed.append({"uri": uri, "name": name, "message": say(e)})
            self.finished_items += 1

    def do_trash(self):
        def work(uri):
            file = Gio.File.new_for_uri(uri)
            path = local_path(file)
            if path is None:
                raise Failed("phones and servers have no Trash")
            trashed = trash_into_home(path)
            if trashed is None:
                file.trash(self.cancel)  # elsewhere: can't be undone from here
            self.results.append({"from": uri, "trash": trashed})

        self.each(self.spec["items"], work)

    def do_restore(self):
        def work(item):
            trashed, to = Gio.File.new_for_uri(item["trash"]), Gio.File.new_for_uri(item["to"])
            if exists(to):
                raise Failed("something is already there")
            trashed.move(to, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
            forget_trash_info(trashed.get_path() or "")
            self.results.append({"to": item["to"]})

        self.each(self.spec["items"], work)

    def do_untrash(self):
        """Put things back where they came from (never replacing anything there); "all" is everything."""
        if self.spec.get("all"):
            names = sorted(os.listdir(trash_files())) if os.path.isdir(trash_files()) else []
            self.spec["items"] = [Gio.File.new_for_path(os.path.join(trash_files(), n)).get_uri() for n in names]

        def work(uri):
            path = Gio.File.new_for_uri(uri).get_path()
            if not path or not in_trash(path):
                raise Failed("that isn't in the Trash")
            to = Gio.File.new_for_path(original_of(path))
            if exists(to):
                raise Failed("something is already there")
            os.makedirs(os.path.dirname(to.get_path()), exist_ok=True)
            Gio.File.new_for_path(path).move(to, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
            forget_trash_info(path)
            self.results.append({"to": to.get_uri()})

        self.each(self.spec["items"], work)

    def do_purge(self):
        """Delete things in the Trash for good. Only what is directly in the Trash can go."""
        def work(uri):
            path = Gio.File.new_for_uri(uri).get_path()
            if not path or not in_trash(path):
                raise Failed("only things in the Trash can be deleted for good")
            remove_tree(path)
            forget_trash_info(path)
            self.results.append({"from": uri})

        self.each(self.spec["items"], work)

    def do_delete(self):
        """Delete for good on a phone or server, which have no Trash. Refuses anything on a local disk:
        there, things go to the Trash."""
        def remove(file):
            self.check()
            info = file.query_info("standard::type", NOFOLLOW, self.cancel)
            if info.get_file_type() == Gio.FileType.DIRECTORY:
                for child in list(file.enumerate_children("standard::name", NOFOLLOW, self.cancel)):
                    remove(file.get_child(child.get_name()))
            file.delete(self.cancel)

        def work(uri):
            file = Gio.File.new_for_uri(uri)
            if local_path(file) is not None:
                raise Failed("things on this computer go to the Trash instead")
            parent = file.get_parent()
            if parent is None or parent.get_parent() is None:
                raise Failed("that is a whole phone, storage or server, not something in it")
            if not exists(file):
                raise Failed("that isn't there any more")
            remove(file)
            self.results.append({"from": uri})

        self.each(self.spec["items"], work)

    def do_empty_trash(self):
        root = trash_root()
        names = sorted(os.listdir(trash_files())) if os.path.isdir(trash_files()) else []
        self.spec["items"] = [Gio.File.new_for_path(os.path.join(trash_files(), n)).get_uri() for n in names]

        def work(uri):
            path = Gio.File.new_for_uri(uri).get_path()
            remove_tree(path)
            forget_trash_info(path)
            self.results.append({"from": uri})

        self.each(self.spec["items"], work)
        info = os.path.join(root, "info")
        for leftover in os.listdir(info) if os.path.isdir(info) else []:  # notes about things that are gone
            if leftover.endswith(".trashinfo") and not os.path.lexists(os.path.join(trash_files(), leftover[:-10])):
                try:
                    os.unlink(os.path.join(info, leftover))
                except OSError:
                    pass

    def do_put(self):
        """Move things to exact places (undoing a move or a rename); nothing is replaced."""
        def work(item):
            src, to = Gio.File.new_for_uri(item["from"]), Gio.File.new_for_uri(item["to"])
            if exists(to):
                raise Failed("something is already there")
            self.move_one(src, to)
            self.results.append({"from": item["from"], "to": item["to"]})

        self.each(self.spec["items"], work)

    def do_rename(self):
        def work(uri):
            src = Gio.File.new_for_uri(uri)
            to = src.get_parent().get_child(check_name(self.spec["name"]))
            if exists(to):
                raise Failed("a file with that name already exists")
            src.move(to, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
            self.results.append({"from": uri, "to": to.get_uri()})

        self.each(self.spec["items"], work)

    def do_chmod(self):
        """Change permission bits. An item has either "mode" (exactly that) or "set" / "clear" (bits).
        With "recursive", the same set / clear goes to everything inside folders; links are never
        followed, and the run bits are only touched on folders and on files that already can run."""
        recursive = self.spec.get("recursive", False)

        def change(path, item, top):
            st = os.lstat(path)
            if stat.S_ISLNK(st.st_mode):
                return
            before = stat.S_IMODE(st.st_mode)
            if "mode" in item:
                after = item["mode"] & 0o7777
            else:
                set_bits, clear_bits = item.get("set", 0) & 0o7777, item.get("clear", 0) & 0o7777
                if not top and stat.S_ISREG(st.st_mode) and not before & 0o111:
                    set_bits &= ~0o111  # a file that couldn't run doesn't start to because its folder can
                after = (before | set_bits) & ~clear_bits
            if after != before:
                os.chmod(path, after)
            if top:
                self.results.append({"uri": Gio.File.new_for_path(path).get_uri(), "before": before, "after": after})

        def walk(path, item):
            for entry in os.scandir(path):
                self.check()
                try:
                    change(entry.path, item, False)
                    if entry.is_dir(follow_symlinks=False):
                        walk(entry.path, item)
                except OSError as e:
                    self.failed.append({"uri": Gio.File.new_for_path(entry.path).get_uri(), "name": entry.name,
                                        "message": say(e)})

        def work(item):
            path = Gio.File.new_for_uri(item["uri"]).get_path()
            if not path:
                raise Failed("permissions can only be changed on this computer")
            change(path, item, True)
            if recursive and os.path.isdir(path) and not os.path.islink(path):
                walk(path, item)

        self.each(self.spec["items"], work)

    def do_rename_many(self):
        """Give several items new names at once. Nothing is touched unless every new name is
        usable and free (names the items themselves are giving up count as free), and names that
        swap or chain (a -> b while b -> c) go through temporary names so none is ever replaced."""
        items = self.spec["items"]
        plan, olds, finals = [], {}, {}
        for item in items:
            src = Gio.File.new_for_uri(item["uri"])
            parent = src.get_parent()
            if parent is None:
                self.failed.append({"uri": item["uri"], "name": "", "message": "that can't be renamed"})
                continue
            try:
                name = check_name(item["name"])
            except Failed as e:
                self.failed.append({"uri": item["uri"], "name": item["name"], "message": say(e)})
                continue
            key = parent.get_uri().rstrip("/")
            olds.setdefault(key, set()).add(src.get_basename())
            if name in finals.setdefault(key, {}):
                self.failed.append({"uri": item["uri"], "name": name, "message": "two items would get the same name"})
            finals[key][name] = item["uri"]
            plan.append((src, parent, name, key))
        for src, parent, name, key in plan:
            if name != src.get_basename() and name not in olds[key] and exists(parent.get_child(name)):
                self.failed.append({"uri": src.get_uri(), "name": name, "message": "a file with that name already exists"})
        if self.failed:
            return  # all or nothing
        # When any new name is still some item's old one, every item that changes steps aside first, so
        # that no step depends on the order of the others.
        chained = any(name != src.get_basename() and name in olds[key] for src, parent, name, key in plan)
        made = []
        for n, (src, parent, name, key) in enumerate(plan):
            self.check()
            if chained and name != src.get_basename():
                temp = parent.get_child(f".{name}.coel-rename-{os.getpid()}-{n}")
                src.move(temp, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
                made.append((src, temp, parent, name))
            else:
                made.append((src, src, parent, name))
        for n, (src, now, parent, name) in enumerate(made):
            self.check()
            self.progress(name, force=True)
            if name == src.get_basename() and now.equal(src):
                self.finished_items += 1
                continue
            to = parent.get_child(name)
            try:
                if exists(to):
                    raise Failed("a file with that name already exists")
                now.move(to, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
                self.results.append({"from": src.get_uri(), "to": to.get_uri()})
            except (GLib.Error, OSError, Failed) as e:
                self.failed.append({"uri": src.get_uri(), "name": name, "message": say(e)})
            self.finished_items += 1

    def do_link(self):
        """Symbolic links to things, made in a folder (never replacing anything)."""
        dest = Gio.File.new_for_uri(self.spec["dest"])

        def work(uri):
            src = Gio.File.new_for_uri(uri)
            path = src.get_path()
            if not path or not dest.get_path():
                raise Failed("links can only be made on this computer")
            name = free_name(dest, f"{src.get_basename()} (link)" if src.get_parent() and src.get_parent().equal(dest) else src.get_basename())
            os.symlink(os.path.abspath(path), dest.get_child(name).get_path())
            self.results.append({"from": uri, "to": dest.get_child(name).get_uri()})

        self.each(self.spec["items"], work)

    def do_write_text(self):
        """Dropped text becomes a file; an existing name is never touched."""
        dest = Gio.File.new_for_uri(self.spec["dest"])
        text = self.spec["text"].encode("utf-8")
        if len(text) > 1_000_000:
            self.failed.append({"uri": "", "name": self.spec["name"], "message": "that is too much text to save (over 1 MB)"})
            return
        try:
            name = free_name(dest, check_name(self.spec["name"]))
            fd = os.open(dest.get_child(name).get_path(), os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            with os.fdopen(fd, "wb") as f:
                f.write(text)
            self.results.append({"to": dest.get_child(name).get_uri()})
        except (OSError, Failed, TypeError) as e:
            self.failed.append({"uri": "", "name": self.spec["name"], "message": say(e)})

    FETCH_TYPES = {"image/png": ".png", "image/jpeg": ".jpg", "image/gif": ".gif", "image/webp": ".webp", "image/svg+xml": ".svg",
                   "image/avif": ".avif", "application/pdf": ".pdf", "text/plain": ".txt", "text/html": ".html",
                   "video/mp4": ".mp4", "audio/mpeg": ".mp3"}
    FETCH_LIMIT = 200 * 1000 * 1000

    def do_fetch(self):
        """Save what a web link points at. http and https only, bounded in size and time, and the
        file is named from the link (and the kind of thing it turned out to be)."""
        dest = Gio.File.new_for_uri(self.spec["dest"])
        url = self.spec["url"]
        if not (url.startswith("http://") or url.startswith("https://")) or any(c in url for c in " \n\r\0"):
            self.failed.append({"uri": url, "name": url, "message": "only http and https links can be saved"})
            return
        folder = local_path(dest)
        if not folder:
            self.failed.append({"uri": url, "name": url, "message": "links can only be saved on this computer"})
            return
        partial = os.path.join(folder, f".coel-fetch-{os.getpid()}-{self.id}.part")
        self.progress(url.split("/")[-1], force=True)
        try:
            run = subprocess.Popen(
                ["curl", "--silent", "--show-error", "--fail", "--location", "--max-redirs", "5", "--proto", "=http,https",
                 "--proto-redir", "=http,https", "--max-filesize", str(self.FETCH_LIMIT), "--max-time", "300",
                 "--output", partial, "--write-out", "%{content_type}", "--", url],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            while True:
                try:
                    out, err = run.communicate(timeout=0.3)
                    break
                except subprocess.TimeoutExpired:
                    if self.cancel.is_cancelled():
                        run.kill()
                        run.communicate()
                        raise Cancelled()
            if run.returncode != 0:
                raise Failed((err.strip().splitlines() or ["it couldn't be fetched"])[-1])
            kind = out.split(";")[0].strip().lower()
            name = unquote(url.split("#")[0].split("?")[0].rstrip("/").rsplit("/", 1)[-1]) or "download"
            try:
                name = check_name(name)
            except Failed:
                name = "download"
            stem, ext = split_extension(name)
            if not ext and kind in self.FETCH_TYPES:
                name += self.FETCH_TYPES[kind]
            name = free_name(dest, name)
            target = dest.get_child(name).get_path()
            try:  # never replaces
                os.link(partial, target)
            except FileExistsError:
                raise Failed("something with that name appeared")
            self.results.append({"from": url, "to": dest.get_child(name).get_uri()})
        except (OSError, Failed) as e:
            self.failed.append({"uri": url, "name": url.split("/")[-1], "message": say(e)})
        finally:
            try:
                os.unlink(partial)
            except OSError:
                pass

    def do_create(self):
        folder = Gio.File.new_for_uri(self.spec["dest"])
        name = check_name(self.spec["name"])
        target = folder.get_child(name)
        try:
            if self.spec["what"] == "folder":
                target.make_directory(self.cancel)
            else:
                target.create(Gio.FileCreateFlags.NONE, self.cancel).close(None)
        except (GLib.Error, OSError) as e:
            self.failed.append({"uri": target.get_uri(), "name": name, "message": say(e)})
        else:
            self.results.append({"to": target.get_uri()})

    # -- archives --
    def do_extract(self):
        """Unpack archives with bsdtar into a scratch folder next to the destination, then put
        the result in place: mode "folder" (default) makes one folder named after the archive,
        "here" puts what is inside straight into the destination (asking about clashes). bsdtar
        itself refuses paths that climb out ("../", absolute, through symlinks), and what it
        unpacked is only moved in when it finished, so a bad or stopped archive leaves nothing."""
        dest = Gio.File.new_for_uri(self.spec["dest"])
        here = self.spec.get("mode") == "here"

        def work(uri):
            src = Gio.File.new_for_uri(uri)
            path, folder = local_path(src), local_path(dest)
            if not path or not folder:
                raise Failed("archives can only be unpacked on this computer")
            scratch = os.path.join(folder, f".coel-extract-{os.getpid()}-{self.id}-{next(partials)}")
            os.mkdir(scratch)
            try:
                run = subprocess.Popen(["bsdtar", "-x", "-f", path, "-C", scratch, "--no-same-owner"],
                                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
                while True:
                    try:
                        _, err = run.communicate(timeout=0.3)
                        break
                    except subprocess.TimeoutExpired:
                        if self.cancel.is_cancelled():
                            run.kill()
                            run.communicate()
                            raise Cancelled()
                if run.returncode != 0:
                    raise Failed((err.strip().splitlines() or ["it couldn't be unpacked"])[-1])
                inside = Gio.File.new_for_path(scratch)
                if here:
                    for child in sorted(os.listdir(scratch)):
                        self.check()
                        try:
                            made = self.place(inside.get_child(child), dest.get_child(child), True)
                        except (GLib.Error, OSError, Failed) as e:
                            self.failed.append({"uri": uri, "name": child, "message": say(e)})
                            continue
                        if made:
                            self.results.append({"from": uri, "to": made.get_uri()})
                else:
                    name = free_name(dest, archive_stem(src.get_basename()))
                    os.rename(scratch, os.path.join(folder, name))
                    self.results.append({"from": uri, "to": dest.get_child(name).get_uri()})
            finally:
                shutil.rmtree(scratch, ignore_errors=True)

        self.each(self.spec["items"], work)

    # -- copy and move --
    def do_copy(self):
        self.transfer(move=False)

    def do_move(self):
        self.transfer(move=True)

    def do_drop(self):
        """Things dropped here: "auto" moves what is on the same filesystem and copies the rest."""
        self.transfer(move={"copy": False, "move": True}.get(self.spec.get("mode"), None))

    def transfer(self, move):
        dest = Gio.File.new_for_uri(self.spec["dest"])
        sources = [Gio.File.new_for_uri(u) for u in self.spec["items"]]
        if move is not True:  # how much there is to copy, for the progress
            for src in sources:
                self.check()
                try:
                    if move is None and same_device(src, dest):
                        continue
                    self.total += self.measure(src)
                except (GLib.Error, OSError):
                    pass
            self.progress("", force=True)

        def work(uri):
            src = Gio.File.new_for_uri(uri)
            name = src.get_basename()
            if not name:
                raise Failed("nothing to " + ("move" if move else "copy"))
            same_folder = src.get_parent() is not None and src.get_parent().equal(dest)
            moving = same_device(src, dest) if move is None else move
            if moving and same_folder:
                return
            if (dest.equal(src) or dest.has_prefix(src)) and describe(src)["dir"]:
                raise Failed("a folder can't go into itself")
            target = dest.get_child(free_name(dest, name) if same_folder else name)
            made = self.place(src, target, moving)
            if made:
                self.results.append({"from": uri, "to": made.get_uri(), "moved": bool(moving)})

        self.each(self.spec["items"], work)

    def measure(self, file):
        info = file.query_info(INFO, NOFOLLOW, self.cancel)
        total = info.get_size()
        if info.get_file_type() == Gio.FileType.DIRECTORY:
            children = file.enumerate_children(INFO, NOFOLLOW, self.cancel)
            for child in children:
                total += self.measure(file.get_child(child.get_name()))
        return total

    def ask(self, src, target):
        """Wait for the window to say what to do about a taken name; "replace", "keep" or "skip"."""
        if self.policy:
            return self.policy
        self.answered.clear()
        self.send(event="conflict", id=self.id, name=target.get_basename(), src=describe(src), dst=describe(target))
        self.answered.wait()
        self.check()
        how, everywhere = self.answer
        if how not in ("replace", "keep", "skip"):
            how = "skip"
        if everywhere:
            self.policy = how
        return how

    def place(self, src, target, move):
        """Put `src` at `target`, asking when it is taken. Returns the file made, or None if skipped."""
        self.check()
        kind = src.query_info("standard::type", NOFOLLOW, self.cancel).get_file_type()
        if exists(target):
            there = target.query_info("standard::type", NOFOLLOW, self.cancel).get_file_type()
            if kind == Gio.FileType.DIRECTORY and there == Gio.FileType.DIRECTORY:
                return self.merge(src, target, move)  # folders join; their files are asked about one by one
            how = self.ask(src, target)
            if how == "skip":
                return None
            if how == "keep":
                target = target.get_parent().get_child(free_name(target.get_parent(), target.get_basename()))
            elif kind == Gio.FileType.DIRECTORY or there == Gio.FileType.DIRECTORY:
                raise Failed("a folder and a file can't replace each other")
            else:
                if there == Gio.FileType.SYMBOLIC_LINK:
                    target.delete(self.cancel)
        if kind == Gio.FileType.DIRECTORY:
            return self.copy_folder(src, target, move)
        if kind not in (Gio.FileType.REGULAR, Gio.FileType.SYMBOLIC_LINK):
            raise Failed("this kind of file can't be copied")
        if move:
            self.move_one(src, target, overwrite=exists(target))
        else:
            self.copy_file(src, target)
        return target

    def merge(self, src, target, move):
        for child in src.enumerate_children("standard::name", NOFOLLOW, self.cancel):
            self.check()
            name = child.get_name()
            try:
                self.place(src.get_child(name), target.get_child(name), move)
            except Cancelled:
                raise
            except (GLib.Error, OSError, Failed) as e:
                self.failed.append({"uri": src.get_child(name).get_uri(), "name": name, "message": say(e)})
        if move:
            try:
                src.delete(self.cancel)  # only goes if everything inside left
            except GLib.Error:
                pass
        return target

    def copy_folder(self, src, target, move):
        if move:
            try:
                self.move_one(src, target)
                return target
            except Failed:
                raise
            except GLib.Error as e:
                if not e.matches(Gio.io_error_quark(), Gio.IOErrorEnum.WOULD_RECURSE) and \
                        not e.matches(Gio.io_error_quark(), Gio.IOErrorEnum.NOT_SUPPORTED):
                    raise
        target.make_directory(self.cancel)
        for child in src.enumerate_children("standard::name", NOFOLLOW, self.cancel):
            self.check()
            name = child.get_name()
            try:
                self.place(src.get_child(name), target.get_child(name), move)
            except Cancelled:
                raise
            except (GLib.Error, OSError, Failed) as e:
                self.failed.append({"uri": src.get_child(name).get_uri(), "name": name, "message": say(e)})
        try:
            src.copy_attributes(target, Gio.FileCopyFlags.ALL_METADATA | Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel)
        except GLib.Error:
            pass
        if move:
            try:
                src.delete(self.cancel)  # only an empty folder goes: a failure inside keeps it
            except GLib.Error:
                pass
        return target

    def copy_file(self, src, target):
        before = self.done
        src_path, target_path = local_path(src), local_path(target)
        if src_path is None or target_path is None:
            return self.copy_through_gio(src, target)
        kind = src.query_info("standard::type", NOFOLLOW, None).get_file_type()
        if kind == Gio.FileType.SYMBOLIC_LINK:  # a link is copied as a link
            if exists(target):
                target.delete(self.cancel)
            os.symlink(os.readlink(src_path), target_path)
            return
        overwrite = exists(target)
        # Written beside the target under another name and put in place at the end, so
        # nothing half-written is ever seen, and a replaced file is never half-replaced.
        partial = f"{target_path}.coel-{os.getpid()}-{next(partials)}.part"
        fd_in = os.open(src_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC)
        fd_out = -1
        try:
            st = os.fstat(fd_in)
            if not stat_is_regular(st.st_mode):
                raise Failed("this kind of file can't be copied")
            fd_out = os.open(partial, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_CLOEXEC, 0o600)
            copied = 0
            while True:
                self.check()
                n = self.chunk(fd_in, fd_out, copied)
                if n == 0:
                    break
                copied += n
                self.done = before + copied
                self.progress(src.get_basename())
            os.fchmod(fd_out, st.st_mode & 0o777)
            os.close(fd_out)
            fd_out = -1
            os.utime(partial, ns=(st.st_atime_ns, st.st_mtime_ns))
            try:  # extended attributes and the like; best effort
                src.copy_attributes(Gio.File.new_for_path(partial),
                                    Gio.FileCopyFlags.ALL_METADATA | Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, None)
            except GLib.Error:
                pass
            if overwrite:
                os.replace(partial, target_path)
            else:
                try:  # never replaces, even if something appeared meanwhile
                    os.link(partial, target_path)
                except FileExistsError:
                    raise Failed("something with that name appeared")
                except OSError:  # no hard links here (FAT, some network shares)
                    if os.path.lexists(target_path):
                        raise Failed("something with that name appeared")
                    os.rename(partial, target_path)
                    partial = ""
                if partial:
                    os.unlink(partial)
                    partial = ""
            partial = ""
        finally:
            os.close(fd_in)
            if fd_out >= 0:
                os.close(fd_out)
            if partial:
                try:
                    os.unlink(partial)
                except OSError:
                    pass

    def chunk(self, fd_in, fd_out, offset):
        """Copy up to CHUNK bytes; how many (0 at the end)."""
        try:
            return os.copy_file_range(fd_in, fd_out, CHUNK)
        except OSError:  # across filesystems on older kernels, or not supported
            data = os.read(fd_in, CHUNK)
            view = memoryview(data)
            while view:
                view = view[os.write(fd_out, view):]
            return len(data)

    def copy_through_gio(self, src, target):
        """To or from a phone or server. A file that is being replaced stays until its replacement has
        arrived whole; a copy that fails or is stopped leaves nothing half-written behind."""
        before = self.done
        size = src.query_info("standard::size", NOFOLLOW, self.cancel).get_size()
        replacing = exists(target)
        into = target
        if replacing:
            into = target.get_parent().get_child(f"{target.get_basename()}.coel-{os.getpid()}-{next(partials)}.part")

        def progress(current, total, *_):
            self.done = before + current
            self.progress(src.get_basename())

        stage = None
        try:
            if keeps_names(src, into):  # through this computer, so it can be given its name
                stage = tempfile.mkdtemp(prefix="coel-stage-", dir=os.environ.get("XDG_CACHE_HOME") or None)
                held = Gio.File.new_for_path(os.path.join(stage, "file"))
                src.copy(held, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, None, None)
                src = held
            src.copy(into, Gio.FileCopyFlags.NOFOLLOW_SYMLINKS, self.cancel, progress, None)
        except GLib.Error as error:
            if not error.matches(Gio.io_error_quark(), Gio.IOErrorEnum.EXISTS):  # then it isn't ours to remove
                try:
                    into.delete(None)
                except GLib.Error:
                    pass
            if self.cancel.is_cancelled():
                raise Cancelled()
            raise
        finally:
            if stage:
                shutil.rmtree(stage, ignore_errors=True)
        if replacing:
            target.delete(None)
            into.set_display_name(target.get_basename(), None)
        self.done = before + size

    def move_one(self, src, target, overwrite=False):
        """A rename when it can be one; otherwise copy, check, then remove the original."""
        flags = Gio.FileCopyFlags.NOFOLLOW_SYMLINKS | (Gio.FileCopyFlags.OVERWRITE if overwrite else 0)
        # Between a disk and a phone or server (or two of those) it is always copy, check, remove;
        # GIO is only asked to move within one filesystem or one mount.
        renaming = keeps_names(src, target) and (overwrite or src.get_basename() != target.get_basename())
        if (local_path(src) and local_path(target)) or (same_mount(src, target) and not renaming):
            try:
                src.move(target, flags, self.cancel, None, None)
                if keeps_names(src, target) and not exists(target):
                    raise Failed("the phone said it moved it, but it isn't there")
                return
            except GLib.Error as e:
                if not (e.matches(Gio.io_error_quark(), Gio.IOErrorEnum.NOT_SUPPORTED)
                        or e.matches(Gio.io_error_quark(), Gio.IOErrorEnum.WOULD_RECURSE)):
                    raise
        kind = src.query_info("standard::type", NOFOLLOW, None).get_file_type()
        if kind == Gio.FileType.DIRECTORY:
            raise GLib.Error.new_literal(Gio.io_error_quark(), "would recurse", Gio.IOErrorEnum.WOULD_RECURSE)
        self.copy_file(src, target)
        if kind == Gio.FileType.REGULAR and describe(src)["size"] != describe(target)["size"]:
            raise Failed("the copy came out a different size, so the original was kept")
        src.delete(self.cancel)
