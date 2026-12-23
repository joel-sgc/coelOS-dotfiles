"""What the file manager's preview pane shows for one item (see coel_files.py).

Everything is asynchronous, bounded in what it reads and how long a tool may
run, and only ordinary files and folders are ever opened (reading a pipe or a
device would hang). Tools from PATH: pdftoppm, pdfinfo, ffmpegthumbnailer,
ffprobe, bsdtar. Pictures of PDF pages and video frames are cached in
$XDG_CACHE_HOME/coel-files.
"""

import hashlib
import json
import os
import time

import gi

gi.require_version("Gio", "2.0")
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf, Gio, GLib  # noqa: E402

TEXT_BYTES = 64 * 1024
TEXT_LINES = 200
LINE_CHARS = 400
FOLDER_ITEMS = 100
FOLDER_COUNT = 2000
ARCHIVE_ITEMS = 100
TOOL_BYTES = 256 * 1024
TOOL_SECONDS = 15
PICTURE = 800  # longest side of a cached page or frame
CACHE_DAYS = 30

ARCHIVES = (".zip", ".tar", ".tar.gz", ".tgz", ".tar.xz", ".txz", ".tar.bz2", ".tar.zst", ".7z", ".rar", ".iso", ".jar")
NO_PREVIEW = (".stl", ".3mf", ".obj", ".step", ".stp")  # 3D: an icon for now
PLAIN = {"text": 0}


def cache_dir():
    return os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "coel-files")


def prune_cache():
    limit = time.time() - CACHE_DAYS * 86400
    try:
        with os.scandir(cache_dir()) as entries:
            for e in entries:
                if e.is_file(follow_symlinks=False) and e.stat().st_mtime < limit:
                    os.unlink(e.path)
    except OSError:
        pass


def as_text(data, truncated):
    """The first lines, if these bytes are text; otherwise None."""
    if b"\0" in data:
        return None
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as e:
        if not (truncated and e.start >= len(data) - 3):  # cut inside a character
            return None
        text = data[:e.start].decode("utf-8")
    controls = sum(1 for c in text if c < " " and c not in "\t\n\r\f\x1b")
    if controls > len(text) // 100:
        return None
    lines = text.replace("\r\n", "\n").expandtabs(4).split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    more = truncated or len(lines) > TEXT_LINES
    return {"lines": [line[:LINE_CHARS] for line in lines[:TEXT_LINES]], "more": more}


def exif_orientation(data):
    """A JPEG's EXIF orientation (1 to 8), from the start of the file; 1 when it says nothing. Read
    here because gdk-pixbuf only reports it after decoding the whole picture."""
    if data[:2] != b"\xff\xd8":
        return 1
    at = 2
    while at + 4 <= len(data) and data[at] == 0xFF:
        marker, length = data[at + 1], int.from_bytes(data[at + 2:at + 4], "big")
        if marker == 0xDA or length < 2:   # the picture itself begins
            break
        if marker == 0xE1 and data[at + 4:at + 10] == b"Exif\0\0":
            tiff = data[at + 10:at + 2 + length]
            order = {b"II": "little", b"MM": "big"}.get(tiff[:2])
            if not order:
                break
            first = int.from_bytes(tiff[4:8], order)
            for n in range(int.from_bytes(tiff[first:first + 2], order)):
                entry = tiff[first + 2 + 12 * n:first + 14 + 12 * n]
                if len(entry) == 12 and int.from_bytes(entry[:2], order) == 0x0112:
                    value = int.from_bytes(entry[8:10], order)
                    return value if 1 <= value <= 8 else 1
            break
        at += 2 + length
    return 1


class Preview:
    """One preview being made. Answers once through emit, unless stopped."""

    def __init__(self, req, uri, emit):
        self.req, self.emit = req, emit
        self.file = Gio.File.new_for_uri(uri)
        self.uri = uri
        self.cancel = Gio.Cancellable()
        self.process = None
        self.timer = 0
        self.temporary = None
        self.file.query_info_async(
            "standard::type,standard::size,standard::fast-content-type,time::modified",
            Gio.FileQueryInfoFlags.NONE, GLib.PRIORITY_DEFAULT, self.cancel, self.known)

    def stop(self):
        self.cancel.cancel()
        self.end_tool()

    def answer(self, kind, **fields):
        if not self.cancel.is_cancelled():
            self.emit(req=self.req, event="preview", uri=self.uri, type=kind, **fields)

    # ----- which kind -----

    def known(self, file, result):
        try:
            info = file.query_info_finish(result)
        except GLib.Error as e:
            return self.answer("none", message=e.message)
        kind = info.get_file_type()
        if kind == Gio.FileType.DIRECTORY:
            return self.folder()
        if kind != Gio.FileType.REGULAR:
            return self.answer("none")
        self.size = info.get_size()
        self.mtime = info.get_attribute_uint64("time::modified")
        mime = info.get_attribute_string("standard::fast-content-type") or ""
        name = (file.get_basename() or "").lower()
        path = file.get_path()
        if name.endswith(NO_PREVIEW):
            return self.answer("none")
        if mime.startswith("image/"):
            return self.image(path)
        if path and mime == "application/pdf":
            return self.pdf(path)
        if path and name.endswith(ARCHIVES):
            return self.archive(path)
        # Text is decided by content: ".ts" is both TypeScript and a video.
        self.mime, self.path = mime, path
        file.read_async(GLib.PRIORITY_DEFAULT, self.cancel, self.opened)

    # ----- text -----

    def opened(self, file, result):
        try:
            stream = file.read_finish(result)
        except GLib.Error as e:
            return self.answer("none", message=e.message)
        stream.read_bytes_async(TEXT_BYTES, GLib.PRIORITY_DEFAULT, self.cancel, self.head)

    def head(self, stream, result):
        try:
            data = stream.read_bytes_finish(result).get_data() or b""
        except GLib.Error as e:
            return self.answer("none", message=e.message)
        stream.close_async(GLib.PRIORITY_DEFAULT, None, None)
        if self.path and self.mime.startswith("video/") and b"\0" in data:
            return self.video(self.path)
        text = as_text(data, self.size > len(data))
        if text:
            return self.answer("text", **text)
        self.answer("none")

    # ----- folder -----

    def folder(self):
        self.items = []
        self.count = 0
        self.file.enumerate_children_async(
            "standard::display-name,standard::type,standard::size,standard::is-hidden",
            Gio.FileQueryInfoFlags.NONE, GLib.PRIORITY_DEFAULT, self.cancel, self.folder_opened)

    def folder_opened(self, folder, result):
        try:
            children = folder.enumerate_children_finish(result)
        except GLib.Error as e:
            return self.answer("none", message=e.message)
        children.next_files_async(500, GLib.PRIORITY_DEFAULT, self.cancel, self.folder_read)

    def folder_read(self, children, result):
        try:
            infos = children.next_files_finish(result)
        except GLib.Error as e:
            return self.answer("none", message=e.message)
        for info in infos:
            if not info.get_attribute_boolean("standard::is-hidden"):
                self.count += 1
                self.items.append({"name": info.get_display_name(), "size": info.get_size(),
                                   "dir": info.get_file_type() == Gio.FileType.DIRECTORY})
        if infos and self.count < FOLDER_COUNT:
            return children.next_files_async(500, GLib.PRIORITY_DEFAULT, self.cancel, self.folder_read)
        children.close_async(GLib.PRIORITY_DEFAULT, None, None)
        self.items.sort(key=lambda i: (not i["dir"], i["name"].casefold()))
        self.answer("folder", items=self.items[:FOLDER_ITEMS], count=self.count, more=bool(infos))

    # ----- pictures -----

    def image(self, path):
        # The window loads the picture itself; this only measures it.
        if not path:
            return self.answer("image", picture=self.uri, width=0, height=0)
        GdkPixbuf.Pixbuf.get_file_info_async(path, self.cancel, self.measured)

    def measured(self, _source, result):
        try:
            found = GdkPixbuf.Pixbuf.get_file_info_finish(result)
        except GLib.Error:
            found = None
        # (format, width, height) or a tuple starting with None
        self.dimensions = (found[1], found[2]) if found and found[0] else (0, 0)
        if not self.dimensions[0]:
            return self.converted()
        # Those are the stored pixels; a camera's photo may be meant to be seen turned. The tag that
        # says so is near the start: read it without waiting (the file may be on a phone).
        self.file.read_async(GLib.PRIORITY_DEFAULT, self.cancel, self.head_opened)

    def converted(self):
        """No gdk-pixbuf loader (WebP, HEIC, AVIF, JPEG XL, RAW...): ImageMagick makes a picture the window can load."""
        path = self.file.get_path()
        if not path:
            return self.sized(1)

        def measured(output, ok, _truncated):
            try:
                width, height = (int(n) for n in output.split()[:2])
            except ValueError:
                return self.sized(1)
            out = self.cached(path)
            made = f"{out[:-4]}.{os.getpid()}.png"
            self.picture(["magick", path + "[0]", "-auto-orient", "-resize", f"{PICTURE}x{PICTURE}>", "png:" + made],
                         made, out, lambda picture: self.answer(
                             "image", picture=picture or self.uri, width=width if picture else 0, height=height if picture else 0))

        self.run(["magick", "identify", "-format", "%w %h", path + "[0]"], measured)

    def head_opened(self, file, result):
        try:
            stream = file.read_finish(result)
        except GLib.Error:
            return self.sized(1)
        stream.read_bytes_async(256 * 1024, GLib.PRIORITY_DEFAULT, self.cancel, self.head_read)

    def head_read(self, stream, result):
        try:
            data = stream.read_bytes_finish(result).get_data() or b""
        except GLib.Error:
            data = b""
        stream.close_async(GLib.PRIORITY_DEFAULT, None, None)
        self.sized(exif_orientation(data))

    def sized(self, orientation):
        width, height = self.dimensions
        if orientation in (5, 6, 7, 8):   # a quarter turn: seen the other way round
            width, height = height, width
        self.answer("image", picture=self.uri, width=width, height=height)

    def cached(self, path):
        key = f"{self.uri}\0{self.mtime}\0{self.size}".encode()
        return os.path.join(cache_dir(), hashlib.sha256(key).hexdigest() + ".png")

    def picture(self, argv, made, out, then):
        """Make `out` with a tool that writes `made`, unless it is there already."""
        if os.path.exists(out):
            return then(Gio.File.new_for_path(out).get_uri())
        try:
            os.makedirs(cache_dir(), mode=0o700, exist_ok=True)
        except OSError:
            return then("")
        self.temporary = made

        def finished(_output, ok, _truncated):
            self.temporary = None
            try:
                if ok and os.path.getsize(made) > 0:
                    os.replace(made, out)
                    return then(Gio.File.new_for_path(out).get_uri())
                os.unlink(made)
            except OSError:
                pass
            then("")

        self.run(argv, finished)

    def pdf(self, path):
        def info(output, _ok, _truncated):
            fields = dict(line.split(":", 1) for line in output.decode("utf-8", "replace").splitlines() if ":" in line)
            pages = fields.get("Pages", "").strip()
            title = fields.get("Title", "").strip()[:LINE_CHARS]
            out = self.cached(path)
            stem = f"{out[:-4]}.{os.getpid()}"
            self.picture(["pdftoppm", "-f", "1", "-l", "1", "-png", "-singlefile", "-scale-to", str(PICTURE), path, stem],
                         stem + ".png", out, lambda picture: self.answer(
                             "pdf", picture=picture, pages=int(pages) if pages.isdigit() else 0, title=title))

        self.run(["pdfinfo", "-enc", "UTF-8", path], info)

    def video(self, path):
        def probed(output, _ok, _truncated):
            try:
                found = json.loads(output)
                stream = (found.get("streams") or [{}])[0]
                seconds = float(found.get("format", {}).get("duration") or 0)
            except (ValueError, AttributeError, TypeError):
                stream, seconds = {}, 0
            out = self.cached(path)
            made = f"{out[:-4]}.{os.getpid()}.png"
            self.picture(["ffmpegthumbnailer", "-i", path, "-o", made, "-s", str(PICTURE), "-t", "10%"], made, out,
                         lambda picture: self.answer(
                             "video", picture=picture, seconds=seconds, width=stream.get("width", 0),
                             height=stream.get("height", 0), codec=stream.get("codec_name", "")))

        self.run(["ffprobe", "-v", "error", "-protocol_whitelist", "file", "-select_streams", "v:0",
                  "-show_entries", "stream=width,height,codec_name:format=duration", "-of", "json", path], probed)

    def archive(self, path):
        def listed(output, ok, truncated):
            names = output.decode("utf-8", "replace").split("\n")
            if names and (truncated or names[-1] == ""):
                names.pop()  # an unfinished or empty last line
            if not names and not ok:
                return self.answer("none", message="this archive can't be read")
            self.answer("archive", items=[n[:LINE_CHARS] for n in names[:ARCHIVE_ITEMS]], count=len(names),
                        more=truncated or not ok)

        self.run(["bsdtar", "-tf", path], listed)

    # ----- running a tool -----

    def run(self, argv, then):
        """then(output, succeeded, output_was_cut_off), after at most TOOL_SECONDS."""
        if self.cancel.is_cancelled():
            return
        try:
            process = Gio.Subprocess.new(argv, Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE)
        except GLib.Error:
            return then(b"", False, False)
        self.process = process
        self.timer = GLib.timeout_add_seconds(TOOL_SECONDS, self.overdue)
        output = bytearray()
        pipe = process.get_stdout_pipe()

        def exited(process, result, cut):
            try:
                process.wait_finish(result)
            except GLib.Error:
                return
            if self.process is not process or self.cancel.is_cancelled():
                return
            self.end_tool()
            then(bytes(output), process.get_successful(), cut)

        def read(pipe, result):
            try:
                data = pipe.read_bytes_finish(result).get_data() or b""
            except GLib.Error:
                return
            output.extend(data)
            cut = len(output) >= TOOL_BYTES
            if data and not cut:
                return pipe.read_bytes_async(16384, GLib.PRIORITY_DEFAULT, self.cancel, read)
            if cut:
                process.force_exit()
            process.wait_async(self.cancel, exited, cut)

        pipe.read_bytes_async(16384, GLib.PRIORITY_DEFAULT, self.cancel, read)

    def overdue(self):
        self.timer = 0
        if self.process:
            self.process.force_exit()
        return GLib.SOURCE_REMOVE

    def end_tool(self):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0
        if self.process:
            self.process.force_exit()  # harmless once it has exited
            self.process = None
        if self.temporary and self.cancel.is_cancelled():
            try:
                os.unlink(self.temporary)
            except OSError:
                pass
            self.temporary = None
