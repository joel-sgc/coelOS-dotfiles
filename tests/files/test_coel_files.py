"""coel-files helper (modules/files): listing real throwaway folders over its stdin/stdout protocol."""

import json
import os
import select
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
HELPER = os.path.join(HERE, "..", "..", "modules", "files", "coel_files.py")


class HelperCase(unittest.TestCase):
    """A running helper and a throwaway folder (which is also its HOME)."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.proc = subprocess.Popen([sys.executable, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     env={**os.environ, "GIO_USE_VFS": "local", "HOME": str(self.dir),
                                          "XDG_CACHE_HOME": str(self.dir / ".cache"),
                                          "XDG_DATA_HOME": str(self.dir / ".data")})
        self.addCleanup(self.stop)
        self.buffer = b""

    def stop(self):
        if not self.proc.stdin.closed:
            self.proc.stdin.close()
        try:
            self.proc.wait(5)
        finally:
            self.proc.kill()
            self.proc.stdout.close()

    def send(self, *messages):
        data = "".join(m if isinstance(m, str) else json.dumps(m) + "\n" for m in messages)
        self.proc.stdin.write(data.encode())
        self.proc.stdin.flush()

    def reply(self, timeout=10):
        while b"\n" not in self.buffer:
            if not select.select([self.proc.stdout], [], [], timeout)[0]:
                self.fail("no reply")
            data = os.read(self.proc.stdout.fileno(), 1 << 20)
            if not data:
                self.fail("helper exited")
            self.buffer += data
        line, self.buffer = self.buffer.split(b"\n", 1)
        return json.loads(line)

    def list(self, path=None, req=1, **more):
        self.send({"op": "list", "req": req, "path": str(path or self.dir), **more})
        return self.reply()

    def names(self, **more):
        return [e["name"] for e in self.list(**more)["entries"]]



class Listings(HelperCase):
    def test_folders_first_then_by_name_ignoring_case_and_dots(self):
        for name in ("b.txt", "A.txt", ".c"):
            (self.dir / name).write_text("x")
        for name in ("zed", ".apps"):
            (self.dir / name).mkdir()
        self.assertEqual(self.names(hidden=True), [".apps", "zed", "A.txt", "b.txt", ".c"])

    def test_hidden_files_only_when_asked(self):
        (self.dir / ".secret").write_text("x")
        (self.dir / "seen").write_text("x")
        self.assertEqual(self.names(), ["seen"])
        self.assertEqual(self.names(hidden=True), [".secret", "seen"])

    def test_what_an_entry_says(self):
        (self.dir / "a.png").write_bytes(b"12345")
        os.utime(self.dir / "a.png", (1_700_000_000, 1_700_000_000))
        e = self.list()["entries"][0]
        self.assertEqual((e["name"], e["dir"], e["link"], e["size"], e["mtime"]),
                         ("a.png", False, False, 5, 1_700_000_000))
        self.assertEqual((e["type"], e["exec"]), ("image/png", False))
        self.assertEqual(e["uri"], (self.dir / "a.png").as_uri())

    def test_which_files_can_be_run(self):
        for name, mode in (("tool.sh", 0o755), ("data.txt", 0o644), ("mine.run", 0o700), ("group-only", 0o010)):
            (self.dir / name).write_text("x")
            (self.dir / name).chmod(mode)
        (self.dir / "folder").mkdir()
        got = {e["name"]: e["exec"] for e in self.list()["entries"]}
        self.assertEqual(got, {"tool.sh": True, "data.txt": False, "mine.run": True, "group-only": True, "folder": False})

    def test_links_say_so_and_a_broken_one_is_still_listed(self):
        (self.dir / "real").mkdir()
        os.symlink("real", self.dir / "to-folder")
        os.symlink("/nowhere/at/all", self.dir / "broken")
        entries = {e["name"]: e for e in self.list()["entries"]}
        self.assertTrue(entries["to-folder"]["dir"] and entries["to-folder"]["link"])
        self.assertTrue(entries["broken"]["link"])
        self.assertFalse(entries["broken"]["dir"])

    def test_awkward_names_keep_a_usable_uri(self):
        for raw in (b"new\nline", b"100% #1?", b"not-utf8-\xff"):
            os.close(os.open(os.fsencode(self.dir) + b"/" + raw, os.O_CREAT | os.O_WRONLY))
        entries = self.list()["entries"]
        self.assertEqual(len(entries), 3)
        for e in entries:
            e["name"].encode()  # display names are always valid text
            from urllib.parse import unquote_to_bytes, urlsplit
            self.assertTrue(os.path.exists(unquote_to_bytes(urlsplit(e["uri"]).path)), e)

    def test_a_uri_and_a_home_relative_path(self):
        (self.dir / "x").write_text("x")
        self.assertEqual([e["name"] for e in self.list(self.dir.as_uri())["entries"]], ["x"])
        self.assertEqual([e["name"] for e in self.list("~")["entries"]], ["x"])

    def test_a_big_folder_arrives_whole(self):
        for i in range(1700):
            (self.dir / f"f{i:05}").touch()
        names = self.names()
        self.assertEqual(len(names), 1700)
        self.assertEqual(names, sorted(names))

    def test_why_it_failed(self):
        (self.dir / "file").write_text("x")
        self.assertEqual(self.list(self.dir / "missing")["code"], "not-found")
        self.assertEqual(self.list(self.dir / "file")["code"], "not-folder")

    @unittest.skipIf(os.geteuid() == 0, "root can read anything")
    def test_a_folder_you_may_not_read(self):
        locked = self.dir / "locked"
        locked.mkdir(mode=0)
        self.addCleanup(locked.chmod, 0o700)
        self.assertEqual(self.list(locked)["code"], "denied")

    def test_a_newer_request_replaces_the_older(self):
        big = self.dir / "big"
        big.mkdir()
        for i in range(3000):
            (big / str(i)).touch()
        self.send({"op": "list", "req": 1, "path": str(big)}, {"op": "list", "req": 2, "path": str(self.dir)})
        self.assertEqual(self.reply()["req"], 2)
        self.assertEqual(self.list(req=3)["req"], 3)  # nothing late from request 1 in between

    def test_nonsense_is_refused_and_it_carries_on(self):
        for bad in ("not json\n", "[]\n", {"op": "delete", "req": 1, "path": "/"}, {"op": "list", "path": "/"},
                    {"op": "list", "req": 1, "path": "a\u0000b"}, {"op": "list", "req": 1, "path": 5}):
            self.send(bad)
            self.assertEqual(self.reply()["code"], "bad-request", bad)
        self.assertEqual(self.list()["event"], "listing")

    def test_a_change_in_the_folder_sends_it_again(self):
        self.assertFalse(self.list(req=7)["refresh"])
        (self.dir / "new").write_text("x")
        again = self.reply()
        self.assertEqual((again["req"], again["refresh"], [e["name"] for e in again["entries"]]), (7, True, ["new"]))
        (self.dir / "new").unlink()
        self.assertEqual(self.reply()["entries"], [])

    def test_only_the_current_folder_is_watched(self):
        old, new = self.dir / "old", self.dir / "new"
        old.mkdir()
        new.mkdir()
        self.list(old, req=1)
        self.list(new, req=2)
        (old / "x").touch()
        (new / "y").touch()
        self.assertEqual(self.reply()["req"], 2)

    def test_the_watched_folder_going_away(self):
        gone = self.dir / "gone"
        gone.mkdir()
        self.list(gone)
        gone.rmdir()
        self.assertEqual(self.reply()["code"], "not-found")

    def test_free_space(self):
        self.assertGreater(self.list()["free"], 0)

    def test_which_places_exist(self):
        (self.dir / "Downloads").mkdir()
        (self.dir / "file").touch()
        self.send({"op": "places", "paths": ["~", "~/Downloads", "~/file", "~/Nope"]})
        places = self.reply()["places"]
        self.assertEqual([p["path"] for p in places], ["~", "~/Downloads"])
        self.assertEqual(places[1]["uri"], (self.dir / "Downloads").as_uri())

    def test_the_parent_slot_is_read_and_watched_beside_the_main_one(self):
        sub = self.dir / "sub"
        sub.mkdir()
        self.assertEqual(self.list(self.dir, req=1, slot="parent")["slot"], "parent")
        self.assertEqual(self.list(sub, req=1)["slot"], "main")
        (self.dir / "later").touch()
        again = self.reply()
        self.assertEqual((again["slot"], again["refresh"]), ("parent", True))
        (sub / "inner").touch()
        while (again := self.reply())["slot"] != "main":  # the cache folder may stir the parent again
            pass
        self.assertEqual([e["name"] for e in again["entries"]], ["inner"])

    def test_an_unknown_slot(self):
        self.send({"op": "list", "req": 1, "path": "/", "slot": "other"})
        self.assertEqual(self.reply()["code"], "bad-request")

    def test_it_ends_when_stdin_closes(self):
        self.proc.stdin.close()
        self.assertEqual(self.proc.wait(5), 0)



class SlowLinks(HelperCase):
    """A link into a mount that has stopped answering must not hold the folder up. The helper
    is made to answer links late (COEL_FILES_LINK_DELAY_MS) the way a stuck sshfs would."""

    def setUp(self):
        os.environ["COEL_FILES_LINK_DELAY_MS"] = "2500"
        self.addCleanup(os.environ.pop, "COEL_FILES_LINK_DELAY_MS", None)
        super().setUp()

    def test_the_folder_comes_without_waiting_and_the_link_is_filled_in_later(self):
        (self.dir / "real").mkdir()
        (self.dir / "file.txt").write_text("x")
        os.symlink("real", self.dir / "to-folder")
        os.symlink("file.txt", self.dir / "to-file")
        started = time.time()
        first = self.list()
        self.assertLess(time.time() - started, 1.5)           # not held up the 2.5 s
        rows = {e["name"]: e for e in first["entries"]}
        self.assertEqual((rows["file.txt"]["dir"], rows["real"]["dir"]), (False, True))
        self.assertTrue(rows["to-folder"]["link"])
        self.assertFalse(rows["to-folder"]["dir"])             # not known yet: shown as a plain link
        late = self.reply(timeout=8)                           # then it says again, as a refresh
        self.assertEqual((late["event"], late["refresh"]), ("listing", True))
        rows = {e["name"]: e for e in late["entries"]}
        self.assertTrue(rows["to-folder"]["dir"])
        self.assertEqual(late["entries"][0]["name"] in ("real", "to-folder"), True)   # folders first again
        self.assertEqual((rows["to-file"]["dir"], rows["to-file"]["size"]), (False, 1))

    def test_a_listing_without_links_is_not_delayed_or_repeated(self):
        (self.dir / "a.txt").write_text("x")
        self.assertEqual(len(self.list()["entries"]), 1)
        self.send({"op": "list", "req": 2, "path": str(self.dir)})
        self.assertEqual(self.reply()["req"], 2)
        self.send({"op": "cancel"})


class LinksOnce(HelperCase):
    def test_what_a_link_leads_to_is_remembered_so_a_second_listing_is_right_at_once(self):
        (self.dir / "real").mkdir()
        os.symlink("real", self.dir / "to-folder")
        self.list()
        again = {e["name"]: e for e in self.list(req=2)["entries"]}
        self.assertTrue(again["to-folder"]["dir"])

    def test_a_link_that_is_repointed_is_noticed(self):
        (self.dir / "real").mkdir()
        (self.dir / "plain.txt").write_text("x")
        os.symlink("real", self.dir / "moving")
        self.assertTrue({e["name"]: e for e in self.list()["entries"]}["moving"]["dir"])
        os.unlink(self.dir / "moving")
        os.symlink("plain.txt", self.dir / "moving")
        self.list(req=2)                                       # (still remembered as a folder here...)
        late = self.reply(timeout=5)                           # ...then corrected
        self.assertEqual(late["event"], "listing")
        self.assertFalse({e["name"]: e for e in late["entries"]}["moving"]["dir"])


if __name__ == "__main__":
    unittest.main()
