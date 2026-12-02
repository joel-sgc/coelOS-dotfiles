"""Git status of one folder for the file manager (see coel_files.py).

  {"req": n, "event": "git", "uri": folder, "repo": null}                  not in a repository
  {"req": n, "event": "git", "uri": folder, "repo": {"branch", "ahead", "behind", "changed",
   "root": path, "atRoot": bool, "flake": bool,                            atRoot: this folder is the top; flake: it has a flake.nix
   "marks": {"name": "M" | "A" | "?" | "U"}}}                              names directly in that folder

A folder is marked when anything inside it is. `git status` can run programs a
repository's own config names (core.fsmonitor), so that is switched off here,
and nothing is ever written (no index refresh, no locks).
"""

import os

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

SECONDS = 10
MAX_OUTPUT = 8 * 1024 * 1024
GIT = ["git", "-c", "core.fsmonitor=false", "-c", "core.untrackedCache=false"]
RANK = {"M": 3, "A": 2, "U": 4, "?": 1}  # the most important mark wins for a folder


def mark(x, y):
    if "U" in (x, y) or (x, y) in (("A", "A"), ("D", "D")):
        return "U"
    if x == "A":
        return "A"
    return "M"  # modified, deleted, renamed, copied, type changed


def parse(output, prefix):
    """(branch, ahead, behind, changed, marks) from `status --porcelain=v2 -z --branch`."""
    branch, ahead, behind, changed, marks = "", 0, 0, 0, {}
    fields = output.split(b"\0")
    i = 0
    while i < len(fields):
        line = fields[i]
        i += 1
        if not line:
            continue
        if line.startswith(b"# branch.head "):
            branch = line[14:].decode("utf-8", "replace")
            continue
        if line.startswith(b"# branch.ab "):
            parts = line[12:].split()
            ahead, behind = int(parts[0][1:]), int(parts[1][1:])
            continue
        if line.startswith(b"#"):
            continue
        kind = line[:1]
        if kind == b"1":
            xy, path = line[2:4].decode(), line.split(b" ", 8)[8]
            letter = mark(xy[0], xy[1])
        elif kind == b"2":
            xy, path = line[2:4].decode(), line.split(b" ", 9)[9]
            i += 1  # the original name follows as its own field
            letter = mark(xy[0], xy[1])
        elif kind == b"u":
            path, letter = line.split(b" ", 10)[10], "U"
        elif kind == b"?":
            path, letter = line[2:], "?"
        else:
            continue
        changed += 1
        path = path.decode("utf-8", "surrogateescape")
        if prefix and not path.startswith(prefix):
            continue
        name = path[len(prefix):].split("/", 1)[0]
        if name and RANK[letter] > RANK.get(marks.get(name), 0):
            marks[name] = letter
    return branch, ahead, behind, changed, marks


class Git:
    def __init__(self, req, uri, emit):
        self.req, self.uri, self.emit = req, uri, emit
        self.cancel = Gio.Cancellable()
        self.process = None
        self.timer = 0
        folder = Gio.File.new_for_uri(uri).get_path()
        if not folder:
            return self.answer(None)
        self.folder = folder
        self.run(GIT + ["rev-parse", "--show-toplevel", "--show-prefix"], self.found)

    def stop(self):
        self.cancel.cancel()
        self.end()

    def answer(self, repo):
        if not self.cancel.is_cancelled():
            self.emit(req=self.req, event="git", uri=self.uri, repo=repo)

    def found(self, output, ok):
        lines = output.decode("utf-8", "surrogateescape").split("\n")
        if not ok or len(lines) < 2 or not lines[0]:
            return self.answer(None)  # not a repository, or one git won't trust
        root, prefix = lines[0], lines[1]
        self.run(GIT + ["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=normal"],
                 lambda out, good: self.status(out, good, prefix, root))

    def status(self, output, ok, prefix, root):
        if not ok:
            return self.answer(None)
        branch, ahead, behind, changed, marks = parse(output, prefix)
        self.answer({"branch": branch, "ahead": ahead, "behind": behind, "changed": changed, "marks": marks,
                     "root": root, "atRoot": prefix == "", "flake": os.path.isfile(os.path.join(root, "flake.nix"))})

    def run(self, argv, then):
        if self.cancel.is_cancelled():
            return
        launcher = Gio.SubprocessLauncher.new(Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_SILENCE)
        launcher.set_cwd(self.folder)
        launcher.setenv("GIT_OPTIONAL_LOCKS", "0", True)
        launcher.setenv("GIT_TERMINAL_PROMPT", "0", True)
        try:
            process = launcher.spawnv(argv)
        except GLib.Error:
            return then(b"", False)
        self.process = process
        self.timer = GLib.timeout_add_seconds(SECONDS, self.overdue)
        output = bytearray()
        pipe = process.get_stdout_pipe()

        def read(pipe, result):
            try:
                data = pipe.read_bytes_finish(result).get_data() or b""
            except GLib.Error:
                return
            output.extend(data)
            if data and len(output) < MAX_OUTPUT:
                return pipe.read_bytes_async(65536, GLib.PRIORITY_DEFAULT, self.cancel, read)
            if data:
                process.force_exit()
            process.wait_async(self.cancel, exited)

        def exited(process, result):
            try:
                process.wait_finish(result)
            except GLib.Error:
                return
            if self.process is not process or self.cancel.is_cancelled():
                return
            self.end()
            then(bytes(output), process.get_successful() and len(output) < MAX_OUTPUT)

        pipe.read_bytes_async(65536, GLib.PRIORITY_DEFAULT, self.cancel, read)

    def overdue(self):
        self.timer = 0
        if self.process:
            self.process.force_exit()
        return GLib.SOURCE_REMOVE

    def end(self):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0
        if self.process:
            self.process.force_exit()
            self.process = None
