"""coel-files helper: the file manager's side of GIO, as JSON lines.

stdin, one object per line:
  {"op": "list", "req": 1, "path": "~/Downloads", "hidden": false}   path or URI
  {"op": "places", "paths": ["~", "~/Downloads"]}                    which are folders?
  {"op": "preview", "req": 1, "uri": ...}                            see coel_preview.py
  {"op": "thumbs", "uris": [...], "reset": false}                    see coel_thumbs.py
  {"op": "git", "req": 1, "uri": ...}                                see coel_git.py
  {"op": "props", "req": 1, "uris": [...]}                           see coel_props.py
  {"op": "props-stop"}
  {"op": "apps", "req": 1, "mime": "image/png", "all": false}       see coel_apps.py
  {"op": "launch", "req": 1, "id": "imv.desktop", "uris": [...], "terminal": ["ghostty", "-e"]}
  {"op": "sidebar"}                                                  drives and the Trash, sent when they change
  {"op": "eject", "path": mountpoint}                                see coel_devices.py
  {"op": "mount", "device": "/dev/sdb1"}
  {"op": "connect", "label": "server"}                               run a network place's own connect command
  {"op": "connect-uri", "id": 1, "uri": "sftp://host/"}              mount a server or phone through gvfs (see coel_remote.py)
  {"op": "answer", "id": 1, ...}  {"op": "stop-connect", "id": 1}  {"op": "unmount", "uri": root}
  {"op": "drop-plan", "req": 1, "uris": [...], "dest": uri}          what a drop would do (see coel_ops.py)
  {"op": "refresh"}                                                  read the listed folders again now
  {"op": "job", "id": 1, "kind": ..., ...}                           change files, see coel_ops.py
  {"op": "resolve", "id": 1, "how": "replace"|"keep"|"skip", "all": false}   answer a conflict
  {"op": "stop-job", "id": 1}
  {"op": "cancel"}

"list" takes an optional "slot" ("main", or "parent" for the columns view); each
slot reads and watches one folder, with its own "req" numbering.

stdout:
  {"req": 1, "event": "listing", "slot": "main",  (entries say "exec": true for files that can be run) "uri": ..., "free": bytes | null, "refresh": false,
   "entries": [...]}                                                  folders first, by name
  {"req": null, "event": "places", "places": [{"path": ..., "uri": ...}]}   those that are
  {"req": 1, "event": "preview", "uri": ..., "type": "text" | "folder" | "image" | "pdf"
   | "video" | "archive" | "none", ...}          preview "req"s are numbered on their own
  {"req": 1, "event": "error", "code": "not-found" | "denied" | "not-folder" | "failed", "message": ...}
  {"req": null, "event": "error", "code": "bad-request", ...}

An entry's "uri" identifies it (any filename survives that); "name" is for
display only. A newer "list" cancels the one in progress, which then says
nothing; likewise a newer "preview". Thumbnails come one per uri, as made:
  {"req": null, "event": "thumb", "uri": ..., "thumb": uri of the PNG, or ""}

Jobs (kinds and their fields; items are URIs):
  copy / move   items, dest (a folder)            -> results [{"from", "to"}]
  trash         items                              -> results [{"from", "trash": uri | null}]  (null: can't be undone)
  restore       items [{"trash", "to"}]            -> results [{"to"}]
  put           items [{"from", "to"}]             exact places, nothing replaced -> results [{"from", "to"}]
  rename        items [one], name                  -> results [{"from", "to"}]
  drop          items, dest, mode "auto" | "copy" | "move"  "auto": move on one filesystem, copy across
  link          items, dest                         -> results [{"from", "to"}]   symbolic links
  extract       items (archives), dest, mode "folder"|"here" -> results [{"from", "to"}]   unpacked with bsdtar
  write-text    dest, name, text                    -> results [{"to"}]           dropped text becomes a file
  fetch         dest, url (http or https)           -> results [{"from", "to"}]   a dropped web link, saved
  rename-many   items [{"uri", "name"}]            -> results [{"from", "to"}]   all or nothing; swaps are fine
  chmod         items [{"uri", "mode" | "set", "clear"}], recursive   -> results [{"uri", "before", "after"}]
  untrash       items (things in the Trash), or "all": true   -> results [{"to"}]   back where they came from
  purge         items (things in the Trash)        delete for good, nothing else can be
  delete        items on a phone or server         delete for good (they have no Trash); local disks are refused
  empty-trash   (no items)                         delete everything in the Trash
  create        dest (a folder), name, what "file" | "folder"   -> results [{"to"}]
  {"req": null, "event": "job", "id", "done", "total", "count", "of", "name"}      now and then
  {"req": null, "event": "conflict", "id", "name", "src": {...}, "dst": {...}}     waits for "resolve"
  {"req": null, "event": "job-done", "id", "kind", "cancelled", "results", "failed": [{"uri", "name", "message"}]} A listed folder is watched: when it changes, its listing is sent
again with the same "req" and "refresh": true. Closing stdin ends the process.
"""

import json
import os
import sys

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python -I leaves it out
from coel_preview import Preview, prune_cache  # noqa: E402
from coel_apps import command, list_apps  # noqa: E402
from coel_devices import Sidebar  # noqa: E402
from coel_git import Git  # noqa: E402
from coel_ops import Job, drop_plan  # noqa: E402
from coel_props import Props  # noqa: E402
from coel_thumbs import Thumbnails  # noqa: E402

ATTRIBUTES = ",".join((
    "standard::name",
    "standard::display-name",
    "standard::type",
    "standard::size",
    "standard::is-hidden",
    "standard::is-symlink",
    "standard::fast-content-type",
    "time::modified",
    "unix::mode",
))
BATCH = 500
SETTLE_MS = 600  # a folder that keeps changing is re-read this often at most
LINK_WAIT_MS = 400  # a listing waits this long for where its symbolic links lead, then goes without
LINK_DELAY_MS = int(os.environ.get("COEL_FILES_LINK_DELAY_MS", "0"))  # tests: make every link slow to answer
LINK_ATTRS = "standard::type,standard::size,unix::mode,time::modified,standard::fast-content-type"

ERRORS = {
    Gio.IOErrorEnum.NOT_FOUND: "not-found",
    Gio.IOErrorEnum.PERMISSION_DENIED: "denied",
    Gio.IOErrorEnum.NOT_DIRECTORY: "not-folder",
    Gio.IOErrorEnum.NOT_MOUNTED: "not-mounted",
}


def location(path):
    return Gio.File.new_for_commandline_arg(os.path.expanduser(path))


def fields(info):
    """What an entry says about what it is, from a file's own info (or from where a link leads)."""
    is_dir = info.get_file_type() == Gio.FileType.DIRECTORY
    mode = info.get_attribute_uint32("unix::mode") & 0o7777
    return {
        "dir": is_dir,
        "exec": not is_dir and bool(mode & 0o111) and info.get_file_type() == Gio.FileType.REGULAR,
        "size": info.get_size(),
        "mtime": info.get_attribute_uint64("time::modified"),
        "type": info.get_attribute_string("standard::fast-content-type") or "",
    }


def entry(folder, info):
    """One listing row. A folder is read without following links (a link's target may be on a
    mount that has stopped answering, and asking would hold the whole listing up); where links
    lead is found out separately, see Links."""
    uri = folder.get_child(info.get_name()).get_uri()
    row = fields(info)
    row.update({
        "name": info.get_display_name(),
        "uri": uri,
        "hidden": info.get_attribute_boolean("standard::is-hidden"),
        "link": info.get_attribute_boolean("standard::is-symlink"),
    })
    if row["link"] and Links.known.get(uri):
        row.update(Links.known[uri])   # "a link to a folder reports as a folder"
    return row


class Links:
    """Where symbolic links lead. Asked one by one in the background and remembered: a link into a
    network mount that is reconnecting can take minutes to answer, and must only hold up its own
    row, never the folder it sits in. (A question that never returns is never asked again.)"""

    known = {}       # uri -> fields of the target, or None for a link that leads nowhere
    asking = set()
    listeners = []   # the live Listings

    @classmethod
    def ask(cls, uri):
        if uri in cls.asking:
            return
        cls.asking.add(uri)
        file = Gio.File.new_for_uri(uri)
        start = lambda: file.query_info_async(LINK_ATTRS, Gio.FileQueryInfoFlags.NONE, GLib.PRIORITY_LOW, None, cls.answer, uri) or False
        if LINK_DELAY_MS:
            GLib.timeout_add(LINK_DELAY_MS, start)
        else:
            start()

    @classmethod
    def answer(cls, file, result, uri):
        cls.asking.discard(uri)
        try:
            now = fields(file.query_info_finish(result))
        except GLib.Error:
            now = None
        changed = cls.known.get(uri, False) != now
        cls.known[uri] = now
        for listing in list(cls.listeners):
            listing.linked(uri, changed)


def order(e):
    return (not e["dir"], e["name"].lstrip(".").casefold(), e["name"])


class Listing:
    """One folder: read in batches so a newer request can interrupt, then watched."""

    def __init__(self, req, path, hidden, emit, slot="main"):
        self.req, self.hidden, self.emit, self.slot = req, hidden, emit, slot
        self.folder = location(path)
        self.cancel = Gio.Cancellable()
        self.monitor = None
        self.timer = 0
        self.reading = False
        self.stale = False
        self.hold = self.resend_timer = 0
        self.waiting, self.byuri, self.entries, self.sent, self.free = set(), {}, [], False, None
        Links.listeners.append(self)
        self.start(refresh=False)

    def stop(self):
        if self in Links.listeners:
            Links.listeners.remove(self)
        for name in ("hold", "resend_timer"):
            if getattr(self, name):
                GLib.source_remove(getattr(self, name))
                setattr(self, name, 0)
        self.cancel.cancel()
        if self.monitor:
            self.monitor.cancel()
            self.monitor = None
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0

    def start(self, refresh):
        self.refresh, self.reading, self.stale = refresh, True, False
        for name in ("hold", "resend_timer"):
            if getattr(self, name):
                GLib.source_remove(getattr(self, name))
                setattr(self, name, 0)
        self.entries, self.waiting, self.byuri, self.sent = [], set(), {}, False
        self.folder.enumerate_children_async(
            ATTRIBUTES, Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, GLib.PRIORITY_DEFAULT, self.cancel, self.opened)

    def opened(self, folder, result):
        try:
            children = folder.enumerate_children_finish(result)
        except GLib.Error as e:
            return self.failed(e)
        # Watch before reading, so nothing that happens meanwhile is missed.
        self.watch()
        self.next(children)

    def next(self, children):
        children.next_files_async(BATCH, GLib.PRIORITY_DEFAULT, self.cancel, self.read)

    def read(self, children, result):
        try:
            infos = children.next_files_finish(result)
        except GLib.Error as e:
            return self.failed(e)
        if self.cancel.is_cancelled():
            return
        if infos:
            for info in infos:
                e = entry(self.folder, info)
                if self.hidden or not e["hidden"]:
                    self.entries.append(e)
            return self.next(children)
        children.close_async(GLib.PRIORITY_DEFAULT, None, None)
        self.entries.sort(key=order)
        self.folder.query_filesystem_info_async(
            "filesystem::free", GLib.PRIORITY_DEFAULT, self.cancel, self.done)

    def done(self, folder, result):
        try:
            info = folder.query_filesystem_info_finish(result)
            free = info.get_attribute_uint64("filesystem::free") if info.has_attribute("filesystem::free") else None
        except GLib.Error:
            free = None
        if self.cancel.is_cancelled():
            return
        self.free = free
        self.byuri = {e["uri"]: e for e in self.entries if e["link"]}
        for uri in self.byuri:
            if uri not in Links.known:
                self.waiting.add(uri)
            Links.ask(uri)   # (known ones are asked again: a link can be pointed somewhere else)
        if self.waiting:
            self.hold = GLib.timeout_add(LINK_WAIT_MS, self.release)
        else:
            self.send()

    def release(self):
        """Waited long enough for the links: go without the answers of those that are slow."""
        self.hold = 0
        self.waiting.clear()
        self.send()
        return GLib.SOURCE_REMOVE

    def linked(self, uri, changed):
        """A link's target has been found out."""
        row = self.byuri.get(uri)
        if row is None or self.cancel.is_cancelled():
            return
        known = Links.known.get(uri)
        if known:
            row.update(known)
        if uri in self.waiting:
            self.waiting.discard(uri)
            if not self.waiting and self.hold:
                GLib.source_remove(self.hold)
                self.hold = 0
                self.send()
        elif self.sent and changed and not self.resend_timer:
            self.resend_timer = GLib.timeout_add(150, self.resend)   # late: tell the window again

    def send(self):
        self.reading = False
        self.sent = True
        self.entries.sort(key=order)
        self.emit(req=self.req, event="listing", slot=self.slot, uri=self.folder.get_uri(), free=self.free,
                  refresh=self.refresh, entries=self.entries)
        if self.stale:
            self.changed()

    def resend(self):
        self.resend_timer = 0
        if not self.cancel.is_cancelled() and not self.reading:
            self.entries.sort(key=order)
            self.emit(req=self.req, event="listing", slot=self.slot, uri=self.folder.get_uri(), free=self.free,
                      refresh=True, entries=self.entries)
        return GLib.SOURCE_REMOVE

    def failed(self, error):
        if self.cancel.is_cancelled():
            return
        self.reading = False
        code = next((c for k, c in ERRORS.items() if error.matches(Gio.io_error_quark(), k)), "failed")
        self.emit(req=self.req, event="error", slot=self.slot, code=code, message=error.message)

    def watch(self):
        if self.monitor:
            return
        try:
            self.monitor = self.folder.monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, self.cancel)
        except GLib.Error:
            return  # not every location can be watched
        self.monitor.connect("changed", lambda *_: self.changed())

    def changed(self):
        if self.reading:
            self.stale = True
        elif not self.timer:
            self.timer = GLib.timeout_add(SETTLE_MS, self.again)

    def now(self):
        """Read again at once (after our own changes), unless a read is already under way."""
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0
        if self.reading:
            self.stale = True
        else:
            self.start(refresh=True)

    def again(self):
        self.timer = 0
        self.start(refresh=True)
        return GLib.SOURCE_REMOVE


class Server:
    def __init__(self, emit):
        self.emit = emit
        self.listings = {}
        self.preview = None
        self.thumbnails = Thumbnails(emit)
        self.git = None
        self.jobs = {}
        self.sidebar = None
        self.props = None

    def show(self, req, uri):
        if self.preview:
            self.preview.stop()
        self.preview = Preview(req, uri, self.emit) if uri else None

    def cancel(self, slot=None):
        for name in [slot] if slot else list(self.listings):
            if name in self.listings:
                self.listings.pop(name).stop()

    def places(self, paths):
        found = []
        for path in paths:
            folder = location(path)
            if folder.query_file_type(Gio.FileQueryInfoFlags.NONE, None) == Gio.FileType.DIRECTORY:
                found.append({"path": path, "uri": folder.get_uri()})
        self.emit(req=None, event="places", places=found)

    JOBS = {"copy", "move", "drop", "link", "extract", "write-text", "fetch", "trash", "restore", "put", "rename", "rename-many", "create", "chmod",
            "untrash", "purge", "empty-trash", "delete"}

    def start_job(self, m):
        kind, ident = m["kind"], m["id"]
        if kind not in self.JOBS or not isinstance(ident, int) or ident in self.jobs:
            raise ValueError("bad job")

        def uri(value):
            if not isinstance(value, str) or not value or "\0" in value:
                raise ValueError("bad uri")
            return value

        if kind not in ("create", "empty-trash", "write-text", "fetch") and not (kind == "untrash" and m.get("all") is True) \
                and not isinstance(m["items"], list):
            raise ValueError("items must be a list")
        spec = {"id": ident, "kind": kind}
        if kind in ("copy", "move", "drop", "link", "extract", "trash", "rename", "untrash", "purge", "delete"):
            if kind == "untrash" and m.get("all") is True:
                spec["all"] = True
            else:
                spec["items"] = [uri(u) for u in m["items"]]
        elif kind == "chmod":
            items = []
            for i in m["items"]:
                entry = {"uri": uri(i["uri"])}
                for key in ("mode", "set", "clear"):
                    if key in i:
                        if not isinstance(i[key], int) or isinstance(i[key], bool):
                            raise ValueError("bad permission bits")
                        entry[key] = i[key]
                if "mode" not in entry and "set" not in entry and "clear" not in entry:
                    raise ValueError("nothing to change")
                items.append(entry)
            spec["items"] = items
            spec["recursive"] = bool(m.get("recursive", False))
        elif kind == "rename-many":
            spec["items"] = [{"uri": uri(i["uri"]), "name": i["name"]} for i in m["items"]]
            if not all(isinstance(i["name"], str) for i in spec["items"]) or not spec["items"]:
                raise ValueError("bad names")
        elif kind in ("restore", "put"):
            keys = ("trash", "to") if kind == "restore" else ("from", "to")
            spec["items"] = [{k: uri(i[k]) for k in keys} for i in m["items"]]
        if kind in ("copy", "move", "drop", "link", "extract", "create", "write-text", "fetch"):
            spec["dest"] = uri(m["dest"])
        if kind == "drop":
            spec["mode"] = m.get("mode", "auto")
            if spec["mode"] not in ("auto", "copy", "move"):
                raise ValueError("bad mode")
        if kind == "extract":
            spec["mode"] = m.get("mode", "folder")
            if spec["mode"] not in ("folder", "here"):
                raise ValueError("bad mode")
        if kind == "write-text":
            if not isinstance(m["name"], str) or not isinstance(m["text"], str):
                raise ValueError("bad text")
            spec["name"], spec["text"] = m["name"], m["text"]
        if kind == "fetch":
            spec["url"] = uri(m["url"])
        if kind in ("rename", "create"):
            if not isinstance(m["name"], str):
                raise ValueError("bad name")
            spec["name"] = m["name"]
        if kind == "create":
            if m["what"] not in ("file", "folder"):
                raise ValueError("bad kind")
            spec["what"] = m["what"]
        if kind == "rename" and len(spec["items"]) != 1:
            raise ValueError("rename takes one item")

        def emit(**message):
            if message.get("event") == "job-done":
                self.jobs.pop(ident, None)
            self.emit(**message)

        spec.setdefault("items", [])
        job = self.jobs[ident] = Job(emit, spec)
        job.start()

    def handle(self, line):
        def path_ok(path):
            return isinstance(path, str) and path and "\0" not in path

        try:
            m = json.loads(line)
            op = m["op"]
            if op == "cancel":
                return self.cancel()
            if op == "places":
                if not isinstance(m["paths"], list) or not all(path_ok(p) for p in m["paths"]):
                    raise ValueError("bad paths")
                return self.places(m["paths"])
            if op == "preview":
                if m["uri"] != "" and not path_ok(m["uri"]):
                    raise ValueError("bad uri")
                return self.show(m["req"], m["uri"])
            if op == "sidebar":
                if self.sidebar:
                    self.sidebar.poll(force=True)
                else:
                    self.sidebar = Sidebar(self.emit)
                return
            if op == "eject":
                if not self.sidebar or not path_ok(m["path"]):
                    raise ValueError("bad path")
                return self.sidebar.eject(m["path"])
            if op == "drop-plan":
                if not isinstance(m["uris"], list) or not all(path_ok(u) for u in m["uris"]) or not path_ok(m["dest"]):
                    raise ValueError("bad uris")
                return self.emit(req=m["req"], event="drop-plan", **drop_plan(m["uris"], m["dest"]))
            if op == "connect":
                if not self.sidebar or not isinstance(m["label"], str):
                    raise ValueError("bad label")
                return self.sidebar.connect(m["label"])
            if op in ("connect-uri", "answer", "stop-connect", "unmount"):
                if not self.sidebar:
                    raise ValueError("no sidebar yet")
                remote = self.sidebar.remote
                if op == "unmount":
                    if not path_ok(m["uri"]):
                        raise ValueError("bad uri")
                    return remote.unmount(m["uri"], m.get("force") is True)
                if not isinstance(m["id"], int) or isinstance(m["id"], bool):
                    raise ValueError("bad id")
                if op == "connect-uri":
                    if not path_ok(m["uri"]) or "://" not in m["uri"]:
                        raise ValueError("bad uri")
                    return remote.connect(m["id"], m["uri"])
                if op == "stop-connect":
                    return remote.stop(m["id"])
                return remote.answer(m["id"], m)
            if op == "mount":
                if not self.sidebar or not isinstance(m["device"], str) or not m["device"].startswith("/dev/"):
                    raise ValueError("bad device")
                return self.sidebar.mount(m["device"])
            if op == "apps":
                if not isinstance(m["mime"], str) or "\0" in m["mime"]:
                    raise ValueError("bad type")
                return self.emit(req=m["req"], event="apps", mime=m["mime"], apps=list_apps(m["mime"], bool(m.get("all", False))))
            if op == "launch":
                uris, terminal = m["uris"], m.get("terminal", ["xterm", "-e"])
                if not isinstance(m["id"], str) or not m["id"].endswith(".desktop") or "/" in m["id"]:
                    raise ValueError("bad app")
                if not isinstance(uris, list) or not all(path_ok(u) for u in uris):
                    raise ValueError("bad uris")
                if not isinstance(terminal, list) or not all(isinstance(t, str) for t in terminal):
                    raise ValueError("bad terminal")
                try:
                    return self.emit(req=m["req"], event="launch", argv=command(m["id"], uris, terminal))
                except ValueError as e:
                    return self.emit(req=m["req"], event="error", code="no-app", message=str(e))
            if op == "props":
                if not isinstance(m["uris"], list) or not all(path_ok(u) for u in m["uris"]):
                    raise ValueError("bad uris")
                if self.props:
                    self.props.stop()
                self.props = Props(m["req"], m["uris"], self.emit)
                return
            if op == "props-stop":
                if self.props:
                    self.props.stop()
                    self.props = None
                return
            if op == "refresh":
                for listing in self.listings.values():
                    listing.now()
                return
            if op == "job":
                return self.start_job(m)
            if op == "resolve":
                job = self.jobs.get(m["id"])
                if job:
                    job.resolve(str(m["how"]), bool(m.get("all", False)))
                return
            if op == "stop-job":
                job = self.jobs.get(m["id"])
                if job:
                    job.stop()
                return
            if op == "git":
                if not path_ok(m["uri"]):
                    raise ValueError("bad uri")
                if self.git:
                    self.git.stop()
                self.git = Git(m["req"], m["uri"], self.emit)
                return
            if op == "thumbs":
                if not isinstance(m["uris"], list) or not all(path_ok(u) for u in m["uris"]):
                    raise ValueError("bad uris")
                return self.thumbnails.request(m["uris"], bool(m.get("reset", False)))
            if op != "list":
                raise ValueError("unknown op")
            req, path, hidden = m["req"], m["path"], bool(m.get("hidden", False))
            slot = m.get("slot", "main")
            if not path_ok(path):
                raise ValueError("bad path")
            if slot not in ("main", "parent"):
                raise ValueError("bad slot")
        except (ValueError, KeyError, TypeError) as e:
            return self.emit(req=None, event="error", code="bad-request", message=str(e))
        self.cancel(slot)
        self.listings[slot] = Listing(req, path, hidden, self.emit, slot)


def main():
    loop = GLib.MainLoop()

    def emit(**message):
        try:
            sys.stdout.write(json.dumps(message, separators=(",", ":")) + "\n")
            sys.stdout.flush()
        except BrokenPipeError:
            loop.quit()

    prune_cache()
    server = Server(emit)
    pending = bytearray()

    def readable(fd, _condition):
        data = os.read(fd, 65536)
        if not data:
            loop.quit()
            return GLib.SOURCE_REMOVE
        pending.extend(data)
        while (end := pending.find(b"\n")) >= 0:
            line = bytes(pending[:end])
            del pending[:end + 1]
            if line.strip():
                server.handle(line)
        return GLib.SOURCE_CONTINUE

    fd = sys.stdin.fileno()
    GLib.io_add_watch(fd, GLib.PRIORITY_DEFAULT, GLib.IOCondition.IN | GLib.IOCondition.HUP, readable)
    loop.run()


if __name__ == "__main__":
    main()
