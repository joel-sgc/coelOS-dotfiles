"""Properties of one or more items for the file manager (see coel_files.py).

  {"req": n, "event": "props", "items": [{...}]}              what stat says, at once
  {"req": n, "event": "props-size", "uri": uri | null, ...}   a folder's size, counted in the background

An item: uri, name, kind ("file" | "dir" | "link" | "other"), local, size (apparent bytes),
mode (permission bits), mtime, atime, ctime, birth (or null), owner, group, mine (is it
yours to change), target (for a link), mime, where (its folder). A "props-size" event
carries bytes, files, dirs, unreadable and done; `uri` is null for the total of all items.

Counting never follows links, counts a hard-linked file once, and stays on one filesystem.
"""

import grp
import os
import pwd
import stat
import threading
import time

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

REPORT_EVERY = 0.2  # seconds between size reports


def owner_name(uid):
    try:
        return pwd.getpwuid(uid).pw_name
    except KeyError:
        return str(uid)


def group_name(gid):
    try:
        return grp.getgrgid(gid).gr_name
    except KeyError:
        return str(gid)


def describe(uri):
    file = Gio.File.new_for_uri(uri)
    path = file.get_path()
    name = file.get_basename() or uri
    if not path:
        return {"uri": uri, "name": name, "kind": "other", "local": False}
    st = os.lstat(path)
    kind = "dir" if stat.S_ISDIR(st.st_mode) else "link" if stat.S_ISLNK(st.st_mode) else \
        "file" if stat.S_ISREG(st.st_mode) else "other"
    birth, mime, display = None, "", name
    try:
        info = file.query_info("time::created,standard::content-type,standard::display-name",
                               Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, None)
        display = info.get_display_name()
        birth = info.get_attribute_uint64("time::created") or None
        mime = info.get_attribute_string("standard::content-type") or ""
    except GLib.Error:
        pass
    parent = file.get_parent()
    return {
        "uri": uri, "name": display,
        "kind": kind, "local": True, "size": st.st_size, "mode": stat.S_IMODE(st.st_mode),
        "mtime": int(st.st_mtime), "atime": int(st.st_atime), "ctime": int(st.st_ctime), "birth": birth,
        "owner": owner_name(st.st_uid), "group": group_name(st.st_gid), "mine": st.st_uid == os.geteuid(),
        "target": os.readlink(path) if kind == "link" else "", "mime": mime,
        "where": parent.get_uri() if parent else "",
    }


class Walk:
    """What is inside a folder: apparent bytes, files, folders, and how many things couldn't be read."""

    def __init__(self, stop, report):
        self.stop, self.report = stop, report
        self.bytes = self.files = self.dirs = self.unreadable = 0
        self.seen = set()
        self.last = 0.0

    def tick(self, force=False):
        now = time.monotonic()
        if force or now - self.last >= REPORT_EVERY:
            self.last = now
            self.report(self.bytes, self.files, self.dirs, self.unreadable)

    def add(self, path, device):
        stack = [path]
        while stack:
            if self.stop.is_set():
                return
            folder = stack.pop()
            try:
                entries = list(os.scandir(folder))
            except OSError:
                self.unreadable += 1
                continue
            for entry in entries:
                try:
                    st = entry.stat(follow_symlinks=False)
                except OSError:
                    self.unreadable += 1
                    continue
                if stat.S_ISDIR(st.st_mode):
                    if st.st_dev != device:
                        continue  # another filesystem: not counted
                    self.dirs += 1
                    stack.append(entry.path)
                else:
                    if stat.S_ISREG(st.st_mode) and st.st_nlink > 1:
                        key = (st.st_dev, st.st_ino)
                        if key in self.seen:
                            continue
                        self.seen.add(key)
                    self.files += 1
                    self.bytes += st.st_size
            self.tick()


class Props:
    def __init__(self, req, uris, emit):
        self.req, self.emit = req, emit
        self.stop_flag = threading.Event()
        threading.Thread(target=self.main, args=(list(uris),), daemon=True).start()

    def stop(self):
        self.stop_flag.set()

    def send(self, **message):
        if not self.stop_flag.is_set():
            GLib.idle_add(lambda: self.emit(req=self.req, **message) or GLib.SOURCE_REMOVE)

    def main(self, uris):
        items = []
        for uri in uris:
            try:
                items.append(describe(uri))
            except (OSError, GLib.Error) as e:
                items.append({"uri": uri, "name": uri.rsplit("/", 1)[-1], "kind": "other", "local": False,
                              "message": getattr(e, "message", str(e))})
        self.send(event="props", items=items)
        folders = [i for i in items if i["kind"] == "dir"]
        if not folders:
            return
        total = [0, 0, 0, 0]
        for item in folders:
            path = Gio.File.new_for_uri(item["uri"]).get_path()
            try:
                device = os.lstat(path).st_dev
            except OSError:
                continue
            walk = Walk(self.stop_flag, lambda b, f, d, u, uri=item["uri"]: self.send(
                event="props-size", uri=uri, bytes=b, files=f, dirs=d, unreadable=u, done=False))
            walk.add(path, device)
            if self.stop_flag.is_set():
                return
            self.send(event="props-size", uri=item["uri"], bytes=walk.bytes, files=walk.files, dirs=walk.dirs,
                      unreadable=walk.unreadable, done=True)
            for n, v in enumerate((walk.bytes, walk.files, walk.dirs, walk.unreadable)):
                total[n] += v
        if len(items) > 1:
            own = sum(i["size"] for i in items if i["kind"] != "dir" and "size" in i)
            self.send(event="props-size", uri=None, bytes=total[0] + own, files=total[1] + len(
                [i for i in items if i["kind"] != "dir"]), dirs=total[2] + len(folders), unreadable=total[3], done=True)
