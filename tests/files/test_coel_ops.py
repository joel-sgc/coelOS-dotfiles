"""coel-files operations (modules/files/coel_ops.py): copy, move, trash, rename, create, on throwaway folders."""

import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from urllib.parse import unquote

from test_coel_files import HelperCase


class Ops(HelperCase):
    jobs = 0

    def run_job(self, kind, answers=(), **spec):
        """Run one job to its end. Returns the job-done event, with the conflicts and progress seen."""
        Ops.jobs += 1
        ident = Ops.jobs
        self.send({"op": "job", "id": ident, "kind": kind, **spec})
        answers, conflicts, progress = list(answers), [], []
        while True:
            r = self.reply(timeout=60)
            if r["event"] == "job":
                progress.append(r)
            elif r["event"] == "conflict":
                conflicts.append(r)
                how = answers.pop(0)
                self.send({"op": "resolve", "id": ident, "how": how[0], "all": how[1] if len(how) > 1 else False})
            elif r["event"] == "job-done":
                r["conflicts"], r["progress"] = conflicts, progress
                return r

    def uri(self, *names):
        return [(self.dir / n).as_uri() for n in names]

    def make(self, name, text="x", mtime=None):
        path = self.dir / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        if mtime:
            os.utime(path, (mtime, mtime))
        return path

    def copy(self, items, dest, **more):
        return self.run_job("copy", items=self.uri(*items), dest=(self.dir / dest).as_uri(), **more)

    def move(self, items, dest, **more):
        return self.run_job("move", items=self.uri(*items), dest=(self.dir / dest).as_uri(), **more)


class Copy(Ops):
    def test_a_file_keeps_its_content_time_and_mode(self):
        src = self.make("a.txt", "hello", mtime=1_000_000)
        src.chmod(0o640)
        (self.dir / "to").mkdir()
        done = self.copy(["a.txt"], "to")
        self.assertEqual(done["failed"], [])
        made = self.dir / "to" / "a.txt"
        self.assertEqual((made.read_text(), int(made.stat().st_mtime), stat.S_IMODE(made.stat().st_mode)), ("hello", 1_000_000, 0o640))
        self.assertTrue(src.exists())
        self.assertEqual(done["results"], [{"from": src.as_uri(), "to": made.as_uri(), "moved": False}])

    def test_a_folder_with_everything_in_it(self):
        self.make("d/one.txt", "1")
        self.make("d/sub/two.txt", "2")
        (self.dir / "d" / "empty").mkdir()
        (self.dir / "to").mkdir()
        self.assertEqual(self.copy(["d"], "to")["failed"], [])
        self.assertEqual(sorted(p.relative_to(self.dir / "to").as_posix() for p in (self.dir / "to").rglob("*")),
                         ["d", "d/empty", "d/one.txt", "d/sub", "d/sub/two.txt"])
        self.assertEqual((self.dir / "to/d/sub/two.txt").read_text(), "2")

    def test_links_are_copied_as_links_not_followed(self):
        outside = Path(tempfile.mkdtemp(dir=self.dir.parent))
        self.addCleanup(subprocess.run, ["rm", "-rf", str(outside)])
        (outside / "secret").write_text("s")
        self.make("d/ok", "ok")
        os.symlink(outside, self.dir / "d" / "link")
        os.symlink("nowhere", self.dir / "d" / "broken")
        (self.dir / "to").mkdir()
        self.assertEqual(self.copy(["d"], "to")["failed"], [])
        self.assertEqual(os.readlink(self.dir / "to/d/link"), str(outside))
        self.assertTrue(os.path.islink(self.dir / "to/d/link") and os.path.islink(self.dir / "to/d/broken"))

    def test_a_pipe_is_not_copied_and_the_rest_carries_on(self):
        os.mkfifo(self.dir / "pipe")
        self.make("fine.txt")
        (self.dir / "to").mkdir()
        done = self.copy(["pipe", "fine.txt"], "to")
        self.assertEqual([f["name"] for f in done["failed"]], ["pipe"])
        self.assertTrue((self.dir / "to/fine.txt").exists() and not (self.dir / "to/pipe").exists())

    def test_into_the_same_folder_makes_a_numbered_copy(self):
        self.make("a.tar.gz", "1")
        self.make("b", "2")
        done = self.copy(["a.tar.gz", "b"], ".")
        self.assertEqual(done["failed"], [])
        self.assertTrue((self.dir / "a.tar (2).gz").exists() and (self.dir / "b (2)").exists())
        self.assertEqual(self.copy(["b"], ".")["failed"], [])
        self.assertTrue((self.dir / "b (3)").exists())

    def test_a_folder_cannot_go_into_itself(self):
        self.make("d/x")
        (self.dir / "d" / "inner").mkdir()
        for dest in ("d", "d/inner"):
            done = self.copy(["d"], dest)
            self.assertEqual([f["message"] for f in done["failed"]], ["a folder can't go into itself"], dest)
        self.assertEqual(sorted(os.listdir(self.dir / "d")), ["inner", "x"])

    def test_progress_while_it_copies(self):
        (self.dir / "big").write_bytes(os.urandom(20_000_000))
        (self.dir / "to").mkdir()
        self.proc.stdin.close()  # a helper that reports every step
        self.proc.wait(5)
        self.proc = subprocess.Popen([os.sys.executable, os.path.join(os.path.dirname(__file__), "..", "..", "modules", "files", "coel_files.py")],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                     env={**os.environ, "COEL_FILES_REPORT_EVERY": "0", "HOME": str(self.dir),
                                          "XDG_CACHE_HOME": str(self.dir / ".cache"), "XDG_DATA_HOME": str(self.dir / ".data")})
        self.buffer = b""
        done = self.copy(["big"], "to")
        inside = [p["done"] for p in done["progress"] if 0 < p["done"] < 20_000_000]
        self.assertGreater(len(inside), 3, "no progress while the file was being copied")
        self.assertEqual(inside, sorted(inside))
        self.proc.stdin.close()
        self.assertEqual(self.proc.stderr.read(), b"", "the helper complained")

    def test_cancelling_mid_copy_leaves_nothing_behind(self):
        (self.dir / "big").write_bytes(b"\0" * 150_000_000)
        (self.dir / "to").mkdir()
        self.proc.stdin.close()
        self.proc.wait(5)
        self.proc = subprocess.Popen([os.sys.executable, os.path.join(os.path.dirname(__file__), "..", "..", "modules", "files", "coel_files.py")],
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     env={**os.environ, "COEL_FILES_REPORT_EVERY": "0", "HOME": str(self.dir),
                                          "XDG_CACHE_HOME": str(self.dir / ".cache"), "XDG_DATA_HOME": str(self.dir / ".data")})
        self.buffer = b""
        Ops.jobs += 1
        ident = Ops.jobs
        self.send({"op": "job", "id": ident, "kind": "copy", "items": self.uri("big"), "dest": (self.dir / "to").as_uri()})
        while True:
            r = self.reply(timeout=30)
            if r["event"] == "job" and 0 < r["done"] < 150_000_000:
                self.send({"op": "stop-job", "id": ident})
                break
        while r["event"] != "job-done":
            r = self.reply(timeout=30)
        self.assertTrue(r["cancelled"])
        self.assertEqual(os.listdir(self.dir / "to"), [])

    def test_a_copy_is_never_visible_half_written(self):
        self.make("a.txt", "new")
        self.make("to/a.txt", "old")
        self.copy(["a.txt"], "to", answers=[("replace",)])
        self.assertEqual(sorted(os.listdir(self.dir / "to")), ["a.txt"])  # no .part left over

    def test_progress_ends_at_the_total(self):
        (self.dir / "big").write_bytes(os.urandom(3_000_000))
        (self.dir / "to").mkdir()
        done = self.copy(["big"], "to")
        last = done["progress"][-1]
        self.assertEqual((last["done"], last["total"]), (3_000_000, 3_000_000))
        self.assertEqual([p["done"] for p in done["progress"]], sorted(p["done"] for p in done["progress"]))


class Conflicts(Ops):
    def setUp(self):
        super().setUp()
        self.make("a.txt", "new", mtime=2_000_000)
        self.make("to/a.txt", "old", mtime=1_000_000)

    def test_it_asks_and_shows_both_sides(self):
        done = self.copy(["a.txt"], "to", answers=[("skip",)])
        c = done["conflicts"][0]
        self.assertEqual((c["name"], c["src"]["mtime"], c["dst"]["mtime"], c["src"]["size"]), ("a.txt", 2_000_000, 1_000_000, 3))
        self.assertEqual((self.dir / "to/a.txt").read_text(), "old")
        self.assertEqual(done["results"], [])

    def test_replace(self):
        done = self.copy(["a.txt"], "to", answers=[("replace",)])
        self.assertEqual((self.dir / "to/a.txt").read_text(), "new")
        self.assertEqual(len(done["results"]), 1)

    def test_keep_both(self):
        done = self.copy(["a.txt"], "to", answers=[("keep",)])
        self.assertEqual((self.dir / "to/a.txt").read_text(), "old")
        self.assertEqual((self.dir / "to/a (2).txt").read_text(), "new")
        self.assertEqual(unquote(done["results"][0]["to"]), unquote((self.dir / "to/a (2).txt").as_uri()))

    def test_the_same_answer_for_the_rest_asks_only_once(self):
        self.make("b.txt", "new b")
        self.make("to/b.txt", "old b")
        done = self.copy(["a.txt", "b.txt"], "to", answers=[("replace", True)])
        self.assertEqual(len(done["conflicts"]), 1)
        self.assertEqual([(self.dir / "to/a.txt").read_text(), (self.dir / "to/b.txt").read_text()], ["new", "new b"])

    def test_a_replaced_link_is_replaced_not_written_through(self):
        target = self.make("elsewhere", "keep me")
        (self.dir / "to/a.txt").unlink()
        os.symlink(target, self.dir / "to/a.txt")
        self.copy(["a.txt"], "to", answers=[("replace",)])
        self.assertEqual(target.read_text(), "keep me")
        self.assertFalse(os.path.islink(self.dir / "to/a.txt"))
        self.assertEqual((self.dir / "to/a.txt").read_text(), "new")

    def test_folders_merge_and_their_files_are_asked_about(self):
        self.make("d/same.txt", "mine")
        self.make("d/only-here.txt", "1")
        self.make("to/d/same.txt", "theirs")
        self.make("to/d/only-there.txt", "2")
        done = self.copy(["d"], "to", answers=[("skip",)])
        self.assertEqual(len(done["conflicts"]), 1)
        self.assertEqual(sorted(os.listdir(self.dir / "to/d")), ["only-here.txt", "only-there.txt", "same.txt"])
        self.assertEqual((self.dir / "to/d/same.txt").read_text(), "theirs")

    def test_a_folder_and_a_file_never_replace_each_other(self):
        (self.dir / "x").mkdir()
        self.make("to/x", "a file")
        done = self.copy(["x"], "to", answers=[("replace",)])
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual((self.dir / "to/x").read_text(), "a file")

    def test_stopping_while_it_waits_changes_nothing(self):
        Ops.jobs += 1
        ident = Ops.jobs
        self.send({"op": "job", "id": ident, "kind": "copy", "items": self.uri("a.txt"), "dest": (self.dir / "to").as_uri()})
        while self.reply()["event"] != "conflict":
            pass
        self.send({"op": "stop-job", "id": ident})
        done = self.reply()
        self.assertEqual((done["event"], done["cancelled"]), ("job-done", True))
        self.assertEqual((self.dir / "to/a.txt").read_text(), "old")


class Move(Ops):
    def test_a_file_and_a_folder_move(self):
        self.make("a.txt", "a")
        self.make("d/x", "x")
        (self.dir / "to").mkdir()
        done = self.move(["a.txt", "d"], "to")
        self.assertEqual(done["failed"], [])
        self.assertEqual(sorted(os.listdir(self.dir / "to")), ["a.txt", "d"])
        self.assertFalse((self.dir / "a.txt").exists() or (self.dir / "d").exists())

    def test_into_where_it_already_is_does_nothing(self):
        self.make("a.txt")
        done = self.move(["a.txt"], ".")
        self.assertEqual((done["results"], done["failed"]), ([], []))
        self.assertTrue((self.dir / "a.txt").exists())

    def test_a_skipped_move_leaves_both(self):
        self.make("a.txt", "new")
        self.make("to/a.txt", "old")
        self.move(["a.txt"], "to", answers=[("skip",)])
        self.assertEqual(((self.dir / "a.txt").read_text(), (self.dir / "to/a.txt").read_text()), ("new", "old"))

    def test_merging_moves_leaves_no_empty_husk(self):
        self.make("d/x", "x")
        self.make("to/d/y", "y")
        self.move(["d"], "to")
        self.assertEqual(sorted(os.listdir(self.dir / "to/d")), ["x", "y"])
        self.assertFalse((self.dir / "d").exists())

    def test_a_folder_cannot_move_into_itself(self):
        (self.dir / "d" / "inner").mkdir(parents=True)
        self.assertEqual(len(self.move(["d"], "d/inner")["failed"]), 1)
        self.assertTrue((self.dir / "d/inner").is_dir())

    def test_to_another_filesystem_copies_then_removes(self):
        other = Path(tempfile.mkdtemp(dir="/dev/shm")) if os.path.isdir("/dev/shm") else None
        if not other or os.stat(other).st_dev == os.stat(self.dir).st_dev:
            self.skipTest("no second filesystem here")
        self.addCleanup(subprocess.run, ["rm", "-rf", str(other)])
        self.make("a.txt", "across")
        self.make("d/sub/x", "deep")
        done = self.run_job("move", items=self.uri("a.txt", "d"), dest=other.as_uri())
        self.assertEqual(done["failed"], [])
        self.assertEqual(((other / "a.txt").read_text(), (other / "d/sub/x").read_text()), ("across", "deep"))
        self.assertFalse((self.dir / "a.txt").exists() or (self.dir / "d").exists())


class Trash(Ops):
    def trash_dir(self):
        return self.dir / ".data" / "Trash"

    def test_it_goes_where_every_app_looks(self):
        self.make("a.txt", "bye")
        done = self.run_job("trash", items=self.uri("a.txt"))
        self.assertEqual(done["failed"], [])
        self.assertFalse((self.dir / "a.txt").exists())
        trashed = self.trash_dir() / "files" / "a.txt"
        self.assertEqual(trashed.read_text(), "bye")
        self.assertEqual(done["results"], [{"from": (self.dir / "a.txt").as_uri(), "trash": trashed.as_uri()}])
        info = (self.trash_dir() / "info" / "a.txt.trashinfo").read_text().splitlines()
        self.assertEqual((info[0], info[1]), ("[Trash Info]", "Path=" + str(self.dir / "a.txt")))
        self.assertRegex(info[2], r"^DeletionDate=\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$")

    def test_names_that_clash_in_the_trash(self):
        for text in ("one", "two"):
            self.make("a.txt", text)
            self.run_job("trash", items=self.uri("a.txt"))
        self.assertEqual(sorted(os.listdir(self.trash_dir() / "files")), ["a.txt", "a.txt.2"])
        self.assertEqual((self.trash_dir() / "files/a.txt.2").read_text(), "two")

    def test_a_folder_and_a_link(self):
        self.make("d/x")
        os.symlink("d/x", self.dir / "l")
        done = self.run_job("trash", items=self.uri("d", "l"))
        self.assertEqual(done["failed"], [])
        self.assertTrue((self.trash_dir() / "files/d/x").exists() and os.path.islink(self.trash_dir() / "files/l"))

    def test_odd_names(self):
        for name in ("100% #1?", "new\nline"):
            self.make(name)
        self.assertEqual(self.run_job("trash", items=self.uri("100% #1?", "new\nline"))["failed"], [])
        text = (self.trash_dir() / "info" / "100% #1?.trashinfo").read_text()
        self.assertIn("Path=" + str(self.dir).replace(" ", "%20") + "/100%25%20%231%3F", text)

    def test_what_is_already_in_the_trash_is_not_trashed_again(self):
        self.make("a.txt")
        self.run_job("trash", items=self.uri("a.txt"))
        done = self.run_job("trash", items=[(self.trash_dir() / "files/a.txt").as_uri()])
        self.assertEqual([f["message"] for f in done["failed"]], ["that is already in the Trash"])

    def test_undo_puts_it_back_and_tidies_up(self):
        self.make("a.txt", "back")
        trashed = self.run_job("trash", items=self.uri("a.txt"))["results"][0]
        done = self.run_job("restore", items=[{"trash": trashed["trash"], "to": trashed["from"]}])
        self.assertEqual(done["failed"], [])
        self.assertEqual((self.dir / "a.txt").read_text(), "back")
        self.assertEqual(os.listdir(self.trash_dir() / "files") + os.listdir(self.trash_dir() / "info"), [])

    def test_undo_never_replaces_what_is_there_now(self):
        self.make("a.txt", "first")
        trashed = self.run_job("trash", items=self.uri("a.txt"))["results"][0]
        self.make("a.txt", "second")
        done = self.run_job("restore", items=[{"trash": trashed["trash"], "to": trashed["from"]}])
        self.assertEqual([f["message"] for f in done["failed"]], ["something is already there"])
        self.assertEqual((self.dir / "a.txt").read_text(), "second")
        self.assertTrue((self.trash_dir() / "files/a.txt").exists())


class Names(Ops):
    def test_rename(self):
        self.make("a.txt", "a")
        done = self.run_job("rename", items=self.uri("a.txt"), name="b c.txt")
        self.assertEqual(done["results"], [{"from": (self.dir / "a.txt").as_uri(), "to": (self.dir / "b c.txt").as_uri()}])
        self.assertEqual((self.dir / "b c.txt").read_text(), "a")
        self.assertFalse((self.dir / "a.txt").exists())

    def test_a_name_that_is_not_a_name(self):
        self.make("a.txt")
        for bad in ("", ".", "..", "x/y", "../a", "/etc/passwd", "a\0b", "é" * 200):
            done = self.run_job("rename", items=self.uri("a.txt"), name=bad)
            self.assertEqual((len(done["failed"]), done["results"]), (1, []), repr(bad))
        self.assertEqual([n for n in os.listdir(self.dir) if not n.startswith(".")], ["a.txt"])

    def test_rename_never_replaces(self):
        self.make("a.txt", "a")
        self.make("b.txt", "b")
        done = self.run_job("rename", items=self.uri("a.txt"), name="b.txt")
        self.assertEqual([f["message"] for f in done["failed"]], ["a file with that name already exists"])
        self.assertEqual((self.dir / "b.txt").read_text(), "b")

    def many(self, pairs):
        return self.run_job("rename-many", items=[{"uri": (self.dir / old).as_uri(), "name": new} for old, new in pairs])

    def test_several_renames_at_once(self):
        for n in ("a.txt", "b.txt", "c.txt"):
            self.make(n, n)
        done = self.many([("a.txt", "one.txt"), ("b.txt", "two.txt")])
        self.assertEqual(done["failed"], [])
        self.assertEqual(sorted(os.listdir(self.dir)), ["c.txt", "one.txt", "two.txt"])
        self.assertEqual(done["results"][0], {"from": (self.dir / "a.txt").as_uri(), "to": (self.dir / "one.txt").as_uri()})
        self.assertEqual((self.dir / "two.txt").read_text(), "b.txt")

    def test_two_items_can_swap_names(self):
        self.make("a", "was a")
        self.make("b", "was b")
        self.assertEqual(self.many([("a", "b"), ("b", "a")])["failed"], [])
        self.assertEqual(((self.dir / "a").read_text(), (self.dir / "b").read_text()), ("was b", "was a"))
        self.assertEqual(sorted(os.listdir(self.dir)), ["a", "b"])  # no temporary name left over

    def test_a_chain_of_names_moves_along(self):
        for n in ("a", "b", "c"):
            self.make(n, n)
        self.assertEqual(self.many([("a", "b"), ("b", "c"), ("c", "d")])["failed"], [])
        self.assertEqual({n: (self.dir / n).read_text() for n in os.listdir(self.dir)}, {"b": "a", "c": "b", "d": "c"})

    def test_a_name_that_is_taken_by_something_else_stops_everything(self):
        self.make("a", "a")
        self.make("b", "b")
        self.make("taken", "other")
        done = self.many([("a", "fine"), ("b", "taken")])
        self.assertEqual([f["message"] for f in done["failed"]], ["a file with that name already exists"])
        self.assertEqual(sorted(os.listdir(self.dir)), ["a", "b", "taken"])   # not even the fine one happened

    def test_two_items_cannot_get_one_name(self):
        self.make("a")
        self.make("b")
        done = self.many([("a", "same"), ("b", "same")])
        self.assertEqual([f["message"] for f in done["failed"]], ["two items would get the same name"])
        self.assertEqual(sorted(os.listdir(self.dir)), ["a", "b"])

    def test_a_bad_name_stops_everything(self):
        self.make("a")
        self.make("b")
        done = self.many([("a", "good"), ("b", "../escape")])
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual(sorted(os.listdir(self.dir)), ["a", "b"])

    def test_an_unchanged_name_is_left_alone(self):
        self.make("a")
        self.make("b")
        done = self.many([("a", "a"), ("b", "bee")])
        self.assertEqual((done["failed"], [r["to"] for r in done["results"]]), ([], [(self.dir / "bee").as_uri()]))

    def test_a_dangling_link_and_a_folder_rename_like_anything_else(self):
        os.symlink("nowhere", self.dir / "link")
        (self.dir / "dir").mkdir()
        self.assertEqual(self.many([("link", "link2"), ("dir", "dir2")])["failed"], [])
        self.assertTrue(os.path.islink(self.dir / "link2") and (self.dir / "dir2").is_dir())

    def test_undoing_it_with_the_same_job(self):
        self.make("a", "a")
        self.make("b", "b")
        first = self.many([("a", "b"), ("b", "a")])["results"]
        back = self.run_job("rename-many", items=[{"uri": r["to"], "name": os.path.basename(r["from"])} for r in first])
        self.assertEqual(back["failed"], [])
        self.assertEqual(((self.dir / "a").read_text(), (self.dir / "b").read_text()), ("a", "b"))

    def test_bad_requests(self):
        for bad in ({"items": []}, {"items": [{"uri": "file:///x", "name": 5}]}, {"items": [{"uri": "file:///x"}]}, {"items": "x"}):
            self.send({"op": "job", "id": 901, "kind": "rename-many", **bad})
            self.assertEqual(self.reply()["code"], "bad-request", bad)

    def test_put_undoes_a_move_or_a_rename_exactly(self):
        self.make("a.txt", "a")
        (self.dir / "to").mkdir()
        moved = self.move(["a.txt"], "to")["results"][0]
        done = self.run_job("put", items=[{"from": moved["to"], "to": moved["from"]}])
        self.assertEqual(done["failed"], [])
        self.assertEqual((self.dir / "a.txt").read_text(), "a")
        self.make("to/b.txt", "b")  # taken
        again = self.run_job("put", items=[{"from": (self.dir / "a.txt").as_uri(), "to": (self.dir / "to/b.txt").as_uri()}])
        self.assertEqual(len(again["failed"]), 1)
        self.assertEqual((self.dir / "to/b.txt").read_text(), "b")

    def test_create_a_file_and_a_folder(self):
        for what, name in (("file", "new.txt"), ("folder", "new folder")):
            done = self.run_job("create", dest=self.dir.as_uri(), name=name, what=what)
            self.assertEqual((done["failed"], done["results"]), ([], [{"to": (self.dir / name).as_uri()}]))
        self.assertTrue((self.dir / "new.txt").is_file() and (self.dir / "new folder").is_dir())

    def test_create_never_replaces_and_takes_one_component(self):
        self.make("a.txt", "keep")
        self.assertEqual(len(self.run_job("create", dest=self.dir.as_uri(), name="a.txt", what="file")["failed"]), 1)
        self.assertEqual((self.dir / "a.txt").read_text(), "keep")
        for bad in ("x/y", "..", ""):
            self.assertEqual(len(self.run_job("create", dest=self.dir.as_uri(), name=bad, what="folder")["failed"]), 1, bad)

    @unittest.skipIf(os.geteuid() == 0, "root can read anything")
    def test_one_failure_does_not_stop_the_others(self):
        self.make("locked.txt")
        (self.dir / "locked.txt").chmod(0)
        self.make("fine.txt")
        (self.dir / "to").mkdir()
        done = self.copy(["locked.txt", "fine.txt"], "to")
        self.assertEqual([f["name"] for f in done["failed"]], ["locked.txt"])
        self.assertTrue((self.dir / "to/fine.txt").exists())
        self.assertFalse((self.dir / "to/locked.txt").exists())

    def test_bad_jobs_are_refused(self):
        for bad in ({"op": "job", "id": 99, "kind": "shred", "items": []},
                    {"op": "job", "id": 99, "kind": "copy", "items": "x", "dest": "y"},
                    {"op": "job", "id": 99, "kind": "copy", "items": [5], "dest": "file:///"},
                    {"op": "job", "id": 99, "kind": "rename", "items": ["file:///a", "file:///b"], "name": "x"},
                    {"op": "job", "id": 99, "kind": "create", "dest": "file:///", "name": "x", "what": "socket"},
                    {"op": "job", "id": "one", "kind": "trash", "items": []}):
            self.send(bad)
            self.assertEqual(self.reply()["code"], "bad-request", bad)



class Drops(Ops):
    def drop(self, items, dest, mode="auto", **more):
        return self.run_job("drop", items=self.uri(*items), dest=(self.dir / dest).as_uri(), mode=mode, **more)

    def test_auto_moves_on_one_filesystem(self):
        self.make("a.txt", "a")
        (self.dir / "to").mkdir()
        done = self.drop(["a.txt"], "to")
        self.assertEqual((done["failed"], (self.dir / "to/a.txt").read_text(), (self.dir / "a.txt").exists()), ([], "a", False))

    def test_auto_copies_across_filesystems(self):
        other = Path(tempfile.mkdtemp(dir="/dev/shm")) if os.path.isdir("/dev/shm") else None
        if not other or os.stat(other).st_dev == os.stat(self.dir).st_dev:
            self.skipTest("no second filesystem here")
        self.addCleanup(subprocess.run, ["rm", "-rf", str(other)])
        self.make("a.txt", "across")
        done = self.run_job("drop", items=self.uri("a.txt"), dest=other.as_uri(), mode="auto")
        self.assertEqual((done["failed"], (other / "a.txt").read_text(), (self.dir / "a.txt").read_text()), ([], "across", "across"))

    def test_the_mode_can_be_forced(self):
        self.make("a.txt", "a")
        self.make("b.txt", "b")
        (self.dir / "to").mkdir()
        self.drop(["a.txt"], "to", mode="copy")
        self.drop(["b.txt"], "to", mode="move")
        self.assertEqual((sorted(os.listdir(self.dir / "to")), (self.dir / "a.txt").exists(), (self.dir / "b.txt").exists()),
                         (["a.txt", "b.txt"], True, False))

    def test_a_clash_asks_like_any_copy(self):
        self.make("a.txt", "new")
        self.make("to/a.txt", "old")
        done = self.drop(["a.txt"], "to", answers=[("keep",)])
        self.assertEqual(len(done["conflicts"]), 1)
        self.assertEqual((self.dir / "to/a (2).txt").read_text(), "new")

    def test_into_the_folder_they_are_in_a_move_is_nothing_and_a_copy_makes_a_numbered_one(self):
        self.make("a.txt")
        self.assertEqual(self.drop(["a.txt"], ".", mode="move")["results"], [])
        self.drop(["a.txt"], ".", mode="copy")
        self.assertTrue((self.dir / "a (2).txt").exists())

    def test_a_folder_cannot_be_dropped_into_itself(self):
        (self.dir / "d" / "inner").mkdir(parents=True)
        self.assertEqual(len(self.drop(["d"], "d/inner")["failed"]), 1)

    def test_bad_modes_are_refused(self):
        self.send({"op": "job", "id": 902, "kind": "drop", "items": [], "dest": "file:///", "mode": "delete"})
        self.assertEqual(self.reply()["code"], "bad-request")

    def test_what_a_drop_would_do(self):
        self.make("a.txt")
        (self.dir / "to").mkdir()
        self.send({"op": "drop-plan", "req": 5, "uris": self.uri("a.txt"), "dest": (self.dir / "to").as_uri()})
        plan = self.reply()
        self.assertEqual((plan["event"], plan["req"], plan["count"], plan["same_device"], plan["same_folder"], plan["writable"], plan["local"]),
                         ("drop-plan", 5, 1, True, False, True, True))
        self.send({"op": "drop-plan", "req": 6, "uris": self.uri("a.txt"), "dest": self.dir.as_uri()})
        self.assertTrue(self.reply()["same_folder"])
        self.send({"op": "drop-plan", "req": 7, "uris": ["sftp://host/a"], "dest": self.dir.as_uri()})
        self.assertFalse(self.reply()["local"])


class Links(Ops):
    def test_a_link_is_made_and_nothing_is_replaced(self):
        self.make("a.txt", "a")
        (self.dir / "to").mkdir()
        self.make("to/a.txt", "already here")
        done = self.run_job("link", items=self.uri("a.txt"), dest=(self.dir / "to").as_uri())
        self.assertEqual(done["failed"], [])
        self.assertEqual((self.dir / "to/a.txt").read_text(), "already here")
        self.assertEqual(os.readlink(self.dir / "to/a (2).txt"), str(self.dir / "a.txt"))

    def test_a_link_in_the_same_folder_is_named_as_one(self):
        self.make("a.txt")
        self.run_job("link", items=self.uri("a.txt"), dest=self.dir.as_uri())
        self.assertTrue(os.path.islink(self.dir / "a.txt (link)"))


class Text(Ops):
    def write(self, text, name="dropped text.txt"):
        return self.run_job("write-text", dest=self.dir.as_uri(), name=name, text=text)

    def test_dropped_text_becomes_a_file(self):
        done = self.write("héllo\nthere")
        self.assertEqual((done["failed"], (self.dir / "dropped text.txt").read_text()), ([], "héllo\nthere"))
        self.assertEqual(done["results"], [{"to": (self.dir / "dropped text.txt").as_uri().replace(" ", "%20")}])

    def test_an_existing_file_is_never_touched(self):
        self.make("dropped text.txt", "mine")
        self.write("new")
        self.assertEqual(((self.dir / "dropped text.txt").read_text(), (self.dir / "dropped text (2).txt").read_text()), ("mine", "new"))

    def test_too_much_text_and_bad_names(self):
        self.assertEqual(len(self.write("x" * 1_000_001)["failed"]), 1)
        self.assertEqual(len(self.write("x", name="../x")["failed"]), 1)
        self.assertEqual(os.listdir(self.dir)[:0] + [n for n in os.listdir(self.dir) if not n.startswith(".")], [])


class Web(Ops):
    """A dropped link: fetched from a throwaway web server on this computer."""

    def setUp(self):
        super().setUp()
        import http.server
        import threading
        test = self
        self.requests = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                test.requests.append(self.path)
                if self.path.startswith("/slow"):
                    import time
                    self.send_response(200)
                    self.send_header("Content-Length", "100000")
                    self.end_headers()
                    self.wfile.write(b"x" * 10)
                    self.wfile.flush()
                    time.sleep(20)
                    return
                if self.path.startswith("/missing"):
                    self.send_response(404)
                    self.end_headers()
                    return
                if self.path.startswith("/away"):
                    self.send_response(302)
                    self.send_header("Location", "file:///etc/passwd")
                    self.end_headers()
                    return
                body = b"IMAGEDATA"
                self.send_response(200)
                self.send_header("Content-Type", "image/png" if "noext" in self.path else "application/octet-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.addCleanup(self.server.shutdown)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"

    def fetch(self, path):
        return self.run_job("fetch", dest=self.dir.as_uri(), url=self.base + path)

    def test_a_link_is_saved_under_its_own_name(self):
        done = self.fetch("/pics/cat%20photo.png?size=large#top")
        self.assertEqual(done["failed"], [])
        self.assertEqual((self.dir / "cat photo.png").read_bytes(), b"IMAGEDATA")
        self.assertEqual([n for n in os.listdir(self.dir) if n.startswith(".coel")], [])

    def test_the_kind_of_thing_gives_a_missing_extension(self):
        self.fetch("/pics/noext")
        self.assertEqual((self.dir / "noext.png").read_bytes(), b"IMAGEDATA")

    def test_a_name_that_is_taken_is_not_replaced(self):
        self.make("a.png", "mine")
        self.fetch("/a.png")
        self.assertEqual(((self.dir / "a.png").read_text(), (self.dir / "a (2).png").read_bytes()), ("mine", b"IMAGEDATA"))

    def test_a_missing_page_saves_nothing(self):
        done = self.fetch("/missing.png")
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual(os.listdir(self.dir), [] if not (self.dir / ".data").exists() else [n for n in os.listdir(self.dir) if not n.startswith(".")])

    def test_a_redirect_to_a_file_is_refused(self):
        done = self.fetch("/away")
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual([n for n in os.listdir(self.dir) if not n.startswith(".")], [])

    def test_only_web_links(self):
        for bad in ("file:///etc/passwd", "ftp://x/y", "sftp://x/y", "javascript:alert(1)", "http://a b/c"):
            done = self.run_job("fetch", dest=self.dir.as_uri(), url=bad)
            self.assertEqual(len(done["failed"]), 1, bad)
        self.assertEqual([n for n in os.listdir(self.dir) if not n.startswith(".")], [])

    def test_stopping_one_leaves_nothing_behind(self):
        Ops.jobs += 1
        ident = Ops.jobs
        self.send({"op": "job", "id": ident, "kind": "fetch", "dest": self.dir.as_uri(), "url": self.base + "/slow.bin"})
        while self.reply()["event"] != "job":
            pass
        import time
        time.sleep(0.8)
        self.send({"op": "stop-job", "id": ident})
        done = self.reply(timeout=15)
        while done["event"] != "job-done":
            done = self.reply(timeout=15)
        self.assertTrue(done["cancelled"])
        self.assertEqual([n for n in os.listdir(self.dir) if not n.startswith(".")], [])
        self.assertEqual([n for n in os.listdir(self.dir) if n.startswith(".coel")], [])



class Extract(Ops):
    """Archives are made here with Python's own zip and tar, and unpacked by the helper's bsdtar."""

    def zip(self, name, files):
        import zipfile
        with zipfile.ZipFile(self.dir / name, "w") as z:
            for n, text in files.items():
                z.writestr(n, text)

    def tar(self, name, members, mode="w:gz"):
        import io
        import tarfile
        with tarfile.open(self.dir / name, mode) as t:
            for n, text in members.items():
                info = tarfile.TarInfo(n)
                data = text.encode()
                info.size = len(data)
                t.addfile(info, io.BytesIO(data))

    def extract(self, name, mode="folder", **more):
        return self.run_job("extract", items=self.uri(name), dest=self.dir.as_uri(), mode=mode, **more)

    def test_a_zip_goes_into_a_folder_named_after_it(self):
        self.zip("pics.zip", {"a.txt": "A", "deep/b.txt": "B"})
        done = self.extract("pics.zip")
        self.assertEqual(done["failed"], [])
        self.assertEqual(((self.dir / "pics/a.txt").read_text(), (self.dir / "pics/deep/b.txt").read_text()), ("A", "B"))
        self.assertEqual(done["results"], [{"from": (self.dir / "pics.zip").as_uri(), "to": (self.dir / "pics").as_uri()}])
        self.assertEqual([n for n in os.listdir(self.dir) if n.startswith(".coel")], [])

    def test_tar_gz_loses_both_endings_and_a_taken_name_gets_a_number(self):
        self.tar("src.tar.gz", {"x.txt": "X"})
        (self.dir / "src").mkdir()
        self.extract("src.tar.gz")
        self.assertEqual((self.dir / "src (2)/x.txt").read_text(), "X")
        self.assertEqual(os.listdir(self.dir / "src"), [])

    def test_here_puts_the_contents_beside_the_archive_and_asks_about_clashes(self):
        self.zip("a.zip", {"one.txt": "new", "two.txt": "2"})
        self.make("one.txt", "old")
        done = self.extract("a.zip", mode="here", answers=[("keep",)])
        self.assertEqual(len(done["conflicts"]), 1)
        self.assertEqual(((self.dir / "one.txt").read_text(), (self.dir / "one (2).txt").read_text(), (self.dir / "two.txt").read_text()),
                         ("old", "new", "2"))
        self.assertEqual(sorted(unquote(r["to"]) for r in done["results"]), sorted(unquote(u) for u in self.uri("one (2).txt", "two.txt")))

    def test_paths_that_climb_out_are_not_followed(self):
        self.tar("evil.tar", {"../escaped.txt": "no", "fine.txt": "ok"}, mode="w")
        self.extract("evil.tar")
        self.assertFalse((self.dir.parent / "escaped.txt").exists())
        self.assertFalse((self.dir / "escaped.txt").exists())

    def test_something_that_is_not_an_archive_fails_and_leaves_nothing(self):
        self.make("fake.zip", "this is not a zip")
        done = self.extract("fake.zip")
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual(sorted(os.listdir(self.dir)), ["fake.zip"])

    def test_several_archives_and_a_bad_mode(self):
        self.zip("a.zip", {"1": "1"})
        self.zip("b.zip", {"2": "2"})
        done = self.run_job("extract", items=self.uri("a.zip", "b.zip"), dest=self.dir.as_uri())
        self.assertEqual((done["failed"], (self.dir / "a/1").exists(), (self.dir / "b/2").exists()), ([], True, True))
        self.send({"op": "job", "id": 903, "kind": "extract", "items": [], "dest": "file:///", "mode": "everywhere"})
        self.assertEqual(self.reply()["code"], "bad-request")



class PhonesAndServers(unittest.TestCase):
    """What is not a local disk (coel_ops decides by the URI), checked without a phone."""

    def setUp(self):
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "files"))
        import coel_ops
        from gi.repository import Gio
        self.ops, self.Gio = coel_ops, Gio

    def file(self, uri):
        return self.Gio.File.new_for_uri(uri)

    def test_the_gvfs_folder_is_not_an_ordinary_disk(self):
        runtime = tempfile.mkdtemp()
        self.addCleanup(os.rmdir, runtime)
        old = os.environ.get("XDG_RUNTIME_DIR")
        os.environ["XDG_RUNTIME_DIR"] = runtime
        self.addCleanup(lambda: os.environ.__setitem__("XDG_RUNTIME_DIR", old) if old else os.environ.pop("XDG_RUNTIME_DIR"))
        self.assertEqual(self.ops.local_path(self.file("file:///home/me/x")), "/home/me/x")
        for uri in (f"file://{runtime}/gvfs/mtp:host=Phone/x", f"file://{runtime}/gvfs", "mtp://Phone/x", "sftp://host/x"):
            self.assertIsNone(self.ops.local_path(self.file(uri)), uri)
        self.assertEqual(self.ops.local_path(self.file(f"file://{runtime}/gvfs-not")), f"{runtime}/gvfs-not")

    def test_one_phone_or_server_is_one_place(self):
        same = lambda a, b: self.ops.same_mount(self.file(a), self.file(b))
        self.assertTrue(same("mtp://Phone/a/x", "mtp://Phone/b"))
        self.assertFalse(same("mtp://Phone/x", "mtp://Other/x"))
        self.assertFalse(same("file:///a", "file:///b"))
        self.assertTrue(self.ops.keeps_names(self.file("mtp://P/a"), self.file("mtp://P/b")))
        self.assertFalse(self.ops.keeps_names(self.file("sftp://h/a"), self.file("sftp://h/b")))
        self.assertFalse(self.ops.keeps_names(self.file("file:///a"), self.file("mtp://P/b")))

    def test_a_phones_ghost_path_does_not_count_as_there(self):
        """gvfs answers for a path a file was moved away from; only the folder's listing is believed."""
        class Info:
            def __init__(self, name):
                self.name = name

            def get_name(self):
                return self.name

        class Folder:
            def enumerate_children(self, *a):
                return [Info("kept.txt")]

        class Ghost:
            def __init__(self, name):
                self.name = name

            def get_uri_scheme(self):
                return "mtp"

            def get_parent(self):
                return Folder()

            def get_basename(self):
                return self.name

            def query_info(self, *a):
                return Info(self.name)   # what gvfs claims

        self.assertTrue(self.ops.exists(Ghost("kept.txt")))
        self.assertFalse(self.ops.exists(Ghost("moved-away.txt")))


class DeleteIsOnlyForPlacesWithoutATrash(Ops):
    def test_a_local_file_is_refused_and_left_alone(self):
        self.make("keep.txt", "x")
        (self.dir / "folder").mkdir()
        done = self.run_job("delete", items=self.uri("keep.txt", "folder"))
        self.assertEqual((len(done["failed"]), done["results"]), (2, []))
        self.assertTrue((self.dir / "keep.txt").exists() and (self.dir / "folder").exists())
        self.assertIn("Trash", done["failed"][0]["message"])


if __name__ == "__main__":
    unittest.main()
