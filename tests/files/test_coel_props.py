"""coel-files properties and permissions (modules/files/coel_props.py, the chmod job), on throwaway files."""

import os
import stat
import unittest

from test_coel_ops import Ops


class Properties(Ops):
    def props(self, *names, req=1):
        self.send({"op": "props", "req": req, "uris": self.uri(*names)})
        got = self.reply(timeout=30)
        self.assertEqual((got["event"], got["req"]), ("props", req))
        return got["items"]

    def sizes(self, count=1):
        """The props-size events up to the last 'done' one for each of `count` things."""
        seen, finished = [], 0
        while finished < count:
            r = self.reply(timeout=30)
            self.assertEqual(r["event"], "props-size")
            seen.append(r)
            finished += r["done"]
        return seen

    def test_what_stat_says_about_a_file(self):
        path = self.make("a b.txt", "hello", mtime=1_000_000)
        path.chmod(0o640)
        (item,) = self.props("a b.txt")
        self.assertEqual((item["name"], item["kind"], item["size"], item["mode"], item["mtime"], item["mine"], item["local"]),
                         ("a b.txt", "file", 5, 0o640, 1_000_000, True, True))
        self.assertEqual(item["mime"], "text/plain")
        self.assertTrue(item["owner"] and item["group"])
        self.assertEqual(item["where"], self.dir.as_uri())

    def test_a_link_is_described_not_followed(self):
        self.make("real", "12345")
        os.symlink("real", self.dir / "l")
        (item,) = self.props("l")
        self.assertEqual((item["kind"], item["target"]), ("link", "real"))

    def test_a_missing_thing_is_still_answered(self):
        (item,) = self.props("gone")
        self.assertEqual((item["kind"], item["local"]), ("other", False))
        self.assertTrue(item["message"])

    def test_a_folder_is_counted_in_the_background(self):
        self.make("d/a", "12345")
        self.make("d/sub/b", "123")
        self.make("d/sub/deeper/c", "1")
        (item,) = self.props("d")
        self.assertEqual(item["kind"], "dir")
        last = self.sizes()[-1]
        self.assertEqual((last["bytes"], last["files"], last["dirs"], last["done"], last["unreadable"]), (9, 3, 2, True, 0))

    def test_links_are_not_followed_and_hard_links_count_once(self):
        self.make("outside/big", "x" * 1000)
        self.make("d/own", "1234")
        os.symlink(self.dir / "outside", self.dir / "d" / "link")
        os.link(self.dir / "d" / "own", self.dir / "d" / "twin")
        self.props("d")
        last = self.sizes()[-1]
        self.assertEqual(last["bytes"], 4 + len(str(self.dir / "outside")))  # the file once, the link as just a link
        self.assertEqual(last["files"], 2)

    def test_a_folder_you_cannot_read_is_counted_as_unreadable(self):
        if os.geteuid() == 0:
            self.skipTest("root can read anything")
        self.make("d/ok", "1")
        (self.dir / "d" / "locked").mkdir()
        self.make("d/locked/x", "2")
        (self.dir / "d" / "locked").chmod(0)
        self.addCleanup((self.dir / "d" / "locked").chmod, 0o700)
        self.props("d")
        last = self.sizes()[-1]
        self.assertEqual((last["files"], last["unreadable"]), (1, 1))

    def test_several_items_add_up(self):
        self.make("one.txt", "12345")
        self.make("d/two", "123")
        items = self.props("one.txt", "d")
        self.assertEqual([i["kind"] for i in items], ["file", "dir"])
        events = self.sizes(count=2)
        total = events[-1]
        self.assertIsNone(total["uri"])
        self.assertEqual((total["bytes"], total["files"], total["dirs"]), (8, 2, 1))

    def test_a_newer_request_stops_the_older_count(self):
        for i in range(300):
            self.make(f"big/{i // 50}/{i}", "x")
        self.props("big", req=1)
        self.send({"op": "props", "req": 2, "uris": self.uri("one")})
        self.make("one", "1")
        self.send({"op": "props", "req": 3, "uris": self.uri("one")})
        got = None
        while got is None:
            r = self.reply(timeout=30)
            if r["req"] == 3 and r["event"] == "props":
                got = r
        self.send({"op": "props-stop"})


class Permissions(Ops):
    def chmod(self, items, recursive=False):
        return self.run_job("chmod", items=items, recursive=recursive)

    def mode(self, name):
        return stat.S_IMODE(os.stat(self.dir / name).st_mode)

    def test_set_and_clear_bits(self):
        self.make("a", "x").chmod(0o640)
        done = self.chmod([{"uri": (self.dir / "a").as_uri(), "set": 0o100, "clear": 0o040}])
        self.assertEqual(done["failed"], [])
        self.assertEqual(self.mode("a"), 0o700)  # the owner can now run it, the group can no longer read it
        self.assertEqual(done["results"], [{"uri": (self.dir / "a").as_uri(), "before": 0o640, "after": 0o700}])

    def test_an_exact_mode_is_what_undo_uses(self):
        self.make("a", "x").chmod(0o644)
        done = self.chmod([{"uri": (self.dir / "a").as_uri(), "set": 0o111}])
        self.assertEqual(self.mode("a"), 0o755)
        before = done["results"][0]["before"]
        self.chmod([{"uri": (self.dir / "a").as_uri(), "mode": before}])
        self.assertEqual(self.mode("a"), 0o644)

    def test_a_link_is_left_alone(self):
        self.make("real", "x").chmod(0o600)
        os.symlink("real", self.dir / "l")
        self.chmod([{"uri": (self.dir / "l").as_uri(), "set": 0o077}])
        self.assertEqual(self.mode("real"), 0o600)

    def test_inside_a_folder(self):
        self.make("d/plain.txt", "x").chmod(0o600)
        self.make("d/prog.sh", "x").chmod(0o700)
        self.make("d/sub/deep.txt", "x").chmod(0o600)
        (self.dir / "d").chmod(0o700)
        (self.dir / "d" / "sub").chmod(0o700)
        os.symlink("plain.txt", self.dir / "d" / "link")
        done = self.chmod([{"uri": (self.dir / "d").as_uri(), "set": 0o055}], recursive=True)
        self.assertEqual(done["failed"], [])
        self.assertEqual(self.mode("d"), 0o755)
        self.assertEqual(self.mode("d/sub"), 0o755)
        self.assertEqual(self.mode("d/plain.txt"), 0o644)      # read for others, but it still can't run
        self.assertEqual(self.mode("d/prog.sh"), 0o755)        # it could run, now others can too
        self.assertEqual(self.mode("d/sub/deep.txt"), 0o644)
        self.assertEqual(len(done["results"]), 1)              # only the top item is undoable

    def test_not_recursive_means_only_the_folder_itself(self):
        self.make("d/x", "x").chmod(0o600)
        (self.dir / "d").chmod(0o700)
        self.chmod([{"uri": (self.dir / "d").as_uri(), "set": 0o055}])
        self.assertEqual((self.mode("d"), self.mode("d/x")), (0o755, 0o600))

    def test_bad_requests_are_refused(self):
        for bad in ({"uri": "file:///x"}, {"uri": "file:///x", "mode": "755"}, {"uri": "file:///x", "set": True},
                    {"set": 1}, {"uri": "", "set": 1}):
            self.send({"op": "job", "id": 900, "kind": "chmod", "items": [bad]})
            self.assertEqual(self.reply()["code"], "bad-request", bad)

    def test_something_that_is_not_there(self):
        done = self.chmod([{"uri": (self.dir / "gone").as_uri(), "set": 0o100}])
        self.assertEqual(len(done["failed"]), 1)


if __name__ == "__main__":
    unittest.main()
