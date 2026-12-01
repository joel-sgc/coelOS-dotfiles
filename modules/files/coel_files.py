"""coel-files helper: the file manager's side of GIO, as JSON lines.

stdin, one object per line:
  {"op": "list", "req": 1, "path": "~/Downloads", "hidden": false}   path or URI
  {"op": "places", "paths": ["~", "~/Downloads"]}                    which are folders?
  {"op": "preview", "req": 1, "uri": ...}                            see coel_preview.py
  {"op": "thumbs", "uris": [...], "reset": false}                    see coel_thumbs.py
  {"op": "git", "req": 1, "uri": ...}                                see coel_git.py
  {"op": "cancel"}

"list" takes an optional "slot" ("main", or "parent" for the columns view); each
slot reads and watches one folder, with its own "req" numbering.

stdout:
  {"req": 1, "event": "listing", "slot": "main", "uri": ..., "free": bytes | null, "refresh": false,
   "entries": [...]}                                                  folders first, by name
  {"req": null, "event": "places", "places": [{"path": ..., "uri": ...}]}   those that are
  {"req": 1, "event": "preview", "uri": ..., "type": "text" | "folder" | "image" | "pdf"
   | "video" | "archive" | "none", ...}          preview "req"s are numbered on their own
  {"req": 1, "event": "error", "code": "not-found" | "denied" | "not-folder" | "failed", "message": ...}
  {"req": null, "event": "error", "code": "bad-request", ...}

An entry's "uri" identifies it (any filename survives that); "name" is for
display only. A newer "list" cancels the one in progress, which then says
nothing; likewise a newer "preview". Thumbnails come one per uri, as made:
  {"req": null, "event": "thumb", "uri": ..., "thumb": uri of the PNG, or ""} A listed folder is watched: when it changes, its listing is sent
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
from coel_git import Git  # noqa: E402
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
))
BATCH = 500
SETTLE_MS = 600  # a folder that keeps changing is re-read this often at most

ERRORS = {
    Gio.IOErrorEnum.NOT_FOUND: "not-found",
    Gio.IOErrorEnum.PERMISSION_DENIED: "denied",
    Gio.IOErrorEnum.NOT_DIRECTORY: "not-folder",
}


def location(path):
    return Gio.File.new_for_commandline_arg(os.path.expanduser(path))


def entry(folder, info):
    # A link to a folder reports as a folder: links are followed.
    return {
        "name": info.get_display_name(),
        "uri": folder.get_child(info.get_name()).get_uri(),
        "dir": info.get_file_type() == Gio.FileType.DIRECTORY,
        "hidden": info.get_attribute_boolean("standard::is-hidden"),
        "link": info.get_attribute_boolean("standard::is-symlink"),
        "size": info.get_size(),
        "mtime": info.get_attribute_uint64("time::modified"),
        "type": info.get_attribute_string("standard::fast-content-type") or "",
    }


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
        self.start(refresh=False)

    def stop(self):
        self.cancel.cancel()
        if self.monitor:
            self.monitor.cancel()
            self.monitor = None
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0

    def start(self, refresh):
        self.refresh, self.reading, self.stale = refresh, True, False
        self.entries = []
        self.folder.enumerate_children_async(
            ATTRIBUTES, Gio.FileQueryInfoFlags.NONE, GLib.PRIORITY_DEFAULT, self.cancel, self.opened)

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
        self.reading = False
        self.emit(req=self.req, event="listing", slot=self.slot, uri=self.folder.get_uri(), free=free,
                  refresh=self.refresh, entries=self.entries)
        self.entries = []
        if self.stale:
            self.changed()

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
