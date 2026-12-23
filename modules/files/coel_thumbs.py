"""Thumbnails for the grid, kept where every app keeps them (see coel_files.py).

The freedesktop layout: $XDG_CACHE_HOME/thumbnails/large/<md5 of the URI>.png,
at most 256 px, carrying the file's URI and modification time, so a changed file
gets a new one. Images, video frames and first PDF pages; local files only.
"""

import hashlib
import os

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, Gio, GLib  # noqa: E402

SIZE = 256
AT_ONCE = 2
TOOL_SECONDS = 15
BIGGEST_IMAGE = 200 * 1000 * 1000  # bytes; larger ones keep their icon


def thumbnail_root():
    return os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "thumbnails")


def thumbnail_path(uri):
    return os.path.join(thumbnail_root(), "large", hashlib.md5(uri.encode()).hexdigest() + ".png")


def current(path, mtime):
    try:
        found = GdkPixbuf.Pixbuf.new_from_file(path)
    except GLib.Error:
        return False
    return found.get_option("tEXt::Thumb::MTime") == str(mtime)


class Thumbnails:
    """A queue, newest request first: what was just scrolled to matters most."""

    def __init__(self, emit):
        self.emit = emit
        self.queue = []
        self.running = 0
        self.failed = set()  # (uri, mtime), so a broken file is tried once

    def request(self, uris, reset=False):
        if reset:
            self.queue = []
        for uri in reversed(uris):  # the first asked for is done first
            if uri in self.queue:
                self.queue.remove(uri)
            self.queue.append(uri)
        self.pump()

    def pump(self):
        while self.queue and self.running < AT_ONCE:
            uri = self.queue.pop()
            self.running += 1
            Job(self, uri).start()

    def finished(self, uri, path):
        self.running -= 1
        self.emit(req=None, event="thumb", uri=uri, thumb=Gio.File.new_for_path(path).get_uri() if path else "")
        # From the main loop, so a run of cached ones can't recurse.
        GLib.idle_add(lambda: self.pump() or GLib.SOURCE_REMOVE)


class Job:
    def __init__(self, owner, uri):
        self.owner, self.uri = owner, uri
        self.file = Gio.File.new_for_uri(uri)
        self.temporary = None

    def start(self):
        self.file.query_info_async(
            "standard::type,standard::size,standard::fast-content-type,time::modified",
            Gio.FileQueryInfoFlags.NONE, GLib.PRIORITY_LOW, None, self.known)

    def done(self, path=""):
        if self.temporary:
            try:
                os.unlink(self.temporary)
            except OSError:
                pass
        if not path and hasattr(self, "mtime"):
            self.owner.failed.add((self.uri, self.mtime))
        self.owner.finished(self.uri, path)

    def known(self, file, result):
        try:
            info = file.query_info_finish(result)
        except GLib.Error:
            return self.done()
        path = file.get_path()
        # Only ordinary files: reading a pipe would hang. Never thumbnail thumbnails.
        if info.get_file_type() != Gio.FileType.REGULAR or not path or path.startswith(thumbnail_root() + os.sep):
            return self.done()
        self.mtime = info.get_attribute_uint64("time::modified")
        self.out = thumbnail_path(self.uri)
        if (self.uri, self.mtime) in self.owner.failed:
            return self.done()
        if os.path.exists(self.out) and current(self.out, self.mtime):
            return self.done(self.out)
        try:
            os.makedirs(os.path.dirname(self.out), mode=0o700, exist_ok=True)
        except OSError:
            return self.done()
        mime = info.get_attribute_string("standard::fast-content-type") or ""
        self.path = path
        self.temporary = f"{self.out[:-4]}.{os.getpid()}.png"
        if mime.startswith("image/") and info.get_size() <= BIGGEST_IMAGE:
            file.read_async(GLib.PRIORITY_LOW, None, self.opened)
        elif mime.startswith("video/"):
            self.run(["ffmpegthumbnailer", "-i", path, "-o", self.temporary, "-s", str(SIZE), "-t", "10%"])
        elif mime == "application/pdf":
            self.run(["pdftoppm", "-f", "1", "-l", "1", "-png", "-singlefile", "-scale-to", str(SIZE), path,
                      self.temporary[:-4]])
        else:
            self.done()

    def fallback(self):
        """Formats gdk-pixbuf has no loader for (WebP, HEIC, AVIF, JPEG XL, RAW...): ImageMagick."""
        self.run(["magick", self.path + "[0]", "-auto-orient", "-thumbnail", f"{SIZE}x{SIZE}", "png:" + self.temporary])

    def opened(self, file, result):
        try:
            stream = file.read_finish(result)
        except GLib.Error:
            return self.fallback()
        GdkPixbuf.Pixbuf.new_from_stream_at_scale_async(stream, SIZE, SIZE, True, None, self.scaled)

    def scaled(self, _source, result):
        try:
            picture = GdkPixbuf.Pixbuf.new_from_stream_finish(result)
        except GLib.Error:
            return self.fallback()
        self.save(picture.apply_embedded_orientation() or picture)

    def run(self, argv):
        try:
            process = Gio.Subprocess.new(argv, Gio.SubprocessFlags.STDOUT_SILENCE | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error:
            return self.done()
        timer = [0]

        def overdue():
            timer[0] = 0
            process.force_exit()
            return GLib.SOURCE_REMOVE

        def exited(process, result):
            if timer[0]:
                GLib.source_remove(timer[0])
            try:
                process.wait_finish(result)
                if not process.get_successful():
                    return self.done()
                picture = GdkPixbuf.Pixbuf.new_from_file(self.temporary)
            except GLib.Error:
                return self.done()
            self.save(picture)

        timer[0] = GLib.timeout_add_seconds(TOOL_SECONDS, overdue)
        process.wait_async(None, exited)

    def save(self, picture):
        try:
            picture.savev(self.temporary, "png", ["tEXt::Thumb::URI", "tEXt::Thumb::MTime"],
                          [self.uri, str(self.mtime)])
            os.chmod(self.temporary, 0o600)
            os.replace(self.temporary, self.out)
        except (GLib.Error, OSError):
            return self.done()
        self.temporary = None
        self.done(self.out)
