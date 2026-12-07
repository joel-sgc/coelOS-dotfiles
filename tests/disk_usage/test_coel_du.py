"""coel-du (modules/disk-usage): reading ncdu's export, what a scan skips, what may
never be deleted, and a whole scan -> browse -> remove run on a throwaway folder."""
import io
import json
import os
import shutil
import sys
import tempfile
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "disk-usage"))
import coel_du as du  # noqa: E402

# /: btrfs with subvolumes, /home on its own LUKS volume, a bind, tmpfs, sshfs.
MOUNTINFO = r"""
1 0 0:30 / / rw - btrfs /dev/mapper/luks-root rw
2 1 0:30 /nix /nix rw - btrfs /dev/mapper/luks-root rw
3 2 0:30 /nix/store /nix/store ro - btrfs /dev/mapper/luks-root ro
4 1 253:1 / /home rw - ext4 /dev/mapper/luks-home rw
5 1 259:1 / /boot rw - vfat /dev/nvme0n1p1 rw
6 1 0:5 / /proc rw - proc proc rw
7 4 0:50 / /home/u/server rw - fuse.sshfs u@host: rw
8 1 0:30 /var/lib/thing /mnt/thing\040copy rw - btrfs /dev/mapper/luks-root rw
9 1 8:1 / /run/media/u/STICK rw - vfat /dev/sda1 rw
"""
TABLE = du.parse_mountinfo(MOUNTINFO.strip())


def disk(source):
    return {"/dev/mapper/luks-root": "nvme0n1", "/dev/mapper/luks-home": "nvme0n1",
            "/dev/nvme0n1p1": "nvme0n1", "/dev/sda1": "sda"}.get(source, source)


def export(*children, name="/s"):
    return du.build([{"name": name, "dev": 1}, *children])


class Mounts(unittest.TestCase):
    def test_octal_escapes_and_longest_mount(self):
        self.assertIn("/mnt/thing copy", [m["target"] for m in TABLE])
        self.assertEqual(du.mount_of("/home/u/x", TABLE)["source"], "/dev/mapper/luks-home")
        self.assertEqual(du.mount_of("/var/log", TABLE)["target"], "/")

    def test_whole_system_covers_this_drive_only(self):
        skip = du.excludes("/", TABLE, du.scan_sources("/", TABLE, disk))
        self.assertEqual(skip, sorted(["/mnt/thing copy", "/proc", "/run/media/u/STICK", "/home/u/server"]))
        # the other filesystems of the same disk, and btrfs subvolumes in place, are scanned
        for kept in ("/nix", "/nix/store", "/home", "/boot"):
            self.assertNotIn(kept, skip)

    def test_a_folder_stays_on_its_filesystem(self):
        self.assertEqual(du.excludes("/home/u", TABLE, du.scan_sources("/home/u", TABLE)), ["/home/u/server"])

    def test_glob_characters_are_escaped(self):
        cmd = du.ncdu_command("/x", ["/x/a[1]*"], "-")
        self.assertIn("/x/a\\[1]\\*", cmd)
        self.assertEqual(cmd[-2:], ["--", "/x"])


class Guards(unittest.TestCase):
    def why(self, path):
        return du.refusal(path, TABLE, ("/home/u",))

    def test_nix_is_never_removable(self):
        for p in ("/nix", "/nix/store", "/nix/store/abc-x", "/nix/var/nix/db"):
            self.assertEqual(self.why(p), "nix", p)

    def test_the_system_is_refused(self):
        for p in ("/", "/var", "/home", "/home/u", "/home/other", "/etc/passwd", "/boot/EFI", "/usr/bin/env",
                  "/var/lib", "/var/log", "/var/lib/nixos/uid-map", "/run/user/1000", "/root"):
            self.assertEqual(self.why(p), "system", p)

    def test_mounts_and_their_parents_are_refused(self):
        self.assertEqual(self.why("/home/u/server"), "mount")
        self.assertEqual(self.why("/run/media/u/STICK"), "system")

    def test_relative_and_dotted_paths_are_refused(self):
        for p in ("x/y", "/home/u/../v/x", "/home/u/x/", "/home/u/./x", "/a/b\0c"):
            self.assertEqual(self.why(p), "bad", repr(p))

    def test_ordinary_things_pass(self):
        for p in ("/home/u/Downloads/a.iso", "/var/lib/docker", "/var/log/journal/abc", "/run/media/u/STICK/old"):
            self.assertEqual(self.why(p), "", p)

    def test_remove_never_follows_a_symlink(self):
        with tempfile.TemporaryDirectory() as d:
            d = os.path.realpath(d)
            os.makedirs(os.path.join(d, "precious"))
            open(os.path.join(d, "precious", "keep"), "w").close()
            os.symlink(os.path.join(d, "precious"), os.path.join(d, "link"))
            with self.assertRaises(OSError):   # a link as an ancestor
                du.remove_path(os.path.join(d, "link", "keep"))
            du.remove_path(os.path.join(d, "link"))
            self.assertTrue(os.path.exists(os.path.join(d, "precious", "keep")))
            self.assertFalse(os.path.lexists(os.path.join(d, "link")))


class Reading(unittest.TestCase):
    def tree(self):
        root = export(
            [{"name": "big"}, {"name": "f", "asize": 100, "dsize": 4096, "ino": 7, "hlnkc": True, "nlink": 2}],
            [{"name": "node_modules"}, {"name": "dep", "asize": 10, "dsize": 100}],
            {"name": "again", "asize": 100, "dsize": 4096, "ino": 7, "hlnkc": True, "nlink": 2},
            {"name": "other-drive", "excluded": "pattern"},
            [{"name": "locked", "read_error": True}],
        )
        du.total(root)
        return du.Tree("/s", root)

    def test_a_hard_link_counts_once(self):
        self.assertEqual(self.tree().root.size, 4196)

    def test_listing_sorts_and_flags(self):
        out = du.listing(self.tree(), "/s")
        self.assertEqual(out["rows"][0]["name"], "big")
        flags = {r["name"]: r["flag"] for r in out["rows"]}
        self.assertEqual(flags["node_modules"], "regen")
        self.assertEqual(flags["other-drive"], "skipped")
        self.assertEqual(flags["locked"], "unreadable")
        names = [r["name"] for r in du.listing(self.tree(), "/s", "name")["rows"]]
        self.assertEqual(names, sorted(names, key=str.lower))
        self.assertIsNone(du.listing(self.tree(), "/s/again"))
        self.assertIsNone(du.listing(self.tree(), "/elsewhere"))

    def test_drop_and_splice_update_the_parents(self):
        t = self.tree()
        self.assertEqual(t.drop("/s/node_modules"), 100)
        self.assertEqual(t.root.size, 4096)
        self.assertIsNone(t.at("/s/node_modules"))
        new = export({"name": "f", "dsize": 10}, name="/s/big")
        du.total(new)
        self.assertTrue(t.splice("/s/big", new))
        self.assertEqual((t.at("/s/big").name, t.root.size), ("big", 10))

    def test_export_round_trip(self):
        t = self.tree()
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "x.json")
            du.save_export(t.root, path)
            self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
            again = du.load_export(path)
        self.assertEqual((again.size, again.asum, again.items), (t.root.size, t.root.asum, t.root.items))

    def test_categories(self):
        self.assertEqual(du.category("/home/u/.local/share/Steam/steamapps"), "games")
        self.assertEqual(du.category("/home/u/Projects/app/node_modules"), "build")
        self.assertEqual(du.category("/nix/store"), "nix")
        self.assertEqual(du.category("/home/u/Documents"), "")
        self.assertFalse(du.regenerates("/home/u/.cache/cliphist"))
        self.assertTrue(du.regenerates("/home/u/.cache/zen"))
        cats = du.by_category(self.tree().root, "/s", {})
        self.assertEqual(cats["build"], 100)
        self.assertEqual(sum(cats.values()), 4196)

    def test_progress_lines(self):
        state = {"files": 0, "size": 0, "path": ""}
        self.assertTrue(du.parse_progress("12014 files / 236.0 MiB", state))
        self.assertFalse(du.parse_progress("  #1: /nix/var/log", state))
        self.assertEqual(state, {"files": 12014, "size": int(236.0 * 1024 ** 2), "path": "/nix/var/log"})


class Rules(unittest.TestCase):
    def test_what_asks_for_a_password(self):
        self.assertFalse(du.needs_elevation("/home/u/x", "/home/u", "u"))
        self.assertFalse(du.needs_elevation("/nix/store", "/home/u", "u"))
        self.assertFalse(du.needs_elevation("/run/media/u/STICK", "/home/u", "u"))
        for p in ("/", "/var", "/home", "/nix", "/home/uu"):
            self.assertTrue(du.needs_elevation(p, "/home/u", "u"), p)

    def test_alert_warns_once_until_it_recovers(self):
        low, ok = {"total": 100, "free": 5}, {"total": 100, "free": 50}
        alert, samples, warned = du.alert_state([[0, 20]], False, "/home", low, 86400)
        self.assertEqual((alert["percent"], alert["down"], warned), (95, 15, True))
        self.assertIsNone(du.alert_state(samples, warned, "/home", low, 90000)[0])
        _, samples, warned = du.alert_state(samples, warned, "/home", ok, 90000)
        self.assertFalse(warned)

    def test_biggest_change(self):
        meta = {"top": {"a": 50, "b": 10}, "prev": {"top": {"a": 20, "b": 30}}}
        self.assertEqual(du.biggest_change(meta), ("a", 30))
        self.assertIsNone(du.biggest_change({"top": {"a": 1}}))

    def test_container_reclaimable(self):
        self.assertEqual(du.container_bytes([{"RawReclaimable": 5}, {"Reclaimable": "1.5GB (40%)"}]), 1500000005)

    def test_build_dirs_need_a_package_json(self):
        with tempfile.TemporaryDirectory() as home:
            for d in ("p/node_modules/x/node_modules", "q/node_modules", ".hidden/r/node_modules"):
                os.makedirs(os.path.join(home, d))
            open(os.path.join(home, "p", "package.json"), "w").close()
            self.assertEqual(du.build_dirs(home), [os.path.join(home, "p", "node_modules")])

    def test_old_downloads(self):
        with tempfile.TemporaryDirectory() as home:
            os.makedirs(os.path.join(home, "Downloads"))
            for name, age in (("old.iso", 200), ("new.iso", 1)):
                p = os.path.join(home, "Downloads", name)
                with open(p, "w") as f:
                    f.write("x")
                os.utime(p, (time.time() - age * 86400,) * 2)
            self.assertEqual([os.path.basename(p) for p, _ in du.old_downloads(home)], ["old.iso"])


@unittest.skipUnless(shutil.which("ncdu"), "ncdu not installed")
class WholeRun(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir, True)
        base = os.path.realpath(self.dir)
        self.home = os.path.join(base, "home", "u")
        os.makedirs(os.path.join(self.home, "stuff", "deep"))
        with open(os.path.join(self.home, "stuff", "deep", "big"), "wb") as f:
            f.write(os.urandom(200000))
        with open(os.path.join(self.home, "small"), "w") as f:
            f.write("hi")
        env = {"HOME": self.home, "XDG_CACHE_HOME": os.path.join(base, "cache"),
               "COEL_DU_MOUNTINFO": os.path.join(base, "mountinfo")}
        with open(env["COEL_DU_MOUNTINFO"], "w") as f:
            f.write("1 0 0:1 / / rw - tmpfs tmpfs rw\n")
        old = {k: os.environ.get(k) for k in env}
        os.environ.update(env)
        self.addCleanup(lambda: [os.environ.pop(k) if v is None else os.environ.__setitem__(k, v)
                                 for k, v in old.items()])
        self.out = io.StringIO()
        self.helper = du.Helper(self.out)

    def events(self, kind):
        return [e for e in map(json.loads, self.out.getvalue().splitlines()) if e["ev"] == kind]

    def wait(self, kind, count=1):
        for _ in range(400):
            if len(self.events(kind)) >= count:
                return self.events(kind)[-1]
            time.sleep(0.025)
        self.fail("no %s event: %s" % (kind, self.out.getvalue()))

    def test_scan_browse_delete_reopen(self):
        stuff = os.path.join(self.home, "stuff")
        self.helper.handle({"op": "scan", "path": self.home})
        opened = self.wait("opened")
        self.assertGreater(opened["size"], 190000)
        self.helper.handle({"op": "list", "path": self.home})
        self.assertEqual([r["name"] for r in self.events("list")[-1]["rows"]], ["stuff", "small"])
        self.helper.handle({"op": "info", "path": stuff})
        self.assertEqual(self.events("info")[-1]["folders"], 1)

        # outside the scan, and the scan's own top, are refused
        self.helper.handle({"op": "remove", "mode": "delete", "paths": [self.home, "/etc/passwd"]})
        refused = self.wait("removed")
        self.assertEqual((refused["paths"], len(refused["errors"])), ([], 2))
        self.assertTrue(os.path.isdir(stuff))

        self.helper.handle({"op": "remove", "mode": "delete", "paths": [stuff]})
        removed = self.wait("removed", 2)
        self.assertEqual(removed["paths"], [stuff])
        self.assertGreater(removed["freed"], 190000)
        self.assertFalse(os.path.exists(stuff))

        # the cached export was updated: opening it needs no rescan
        self.helper.handle({"op": "open", "path": self.home})
        self.helper.handle({"op": "list", "path": self.home})
        self.assertEqual([r["name"] for r in self.events("list")[-1]["rows"]], ["small"])
        self.helper.handle({"op": "targets"})
        home = next(t for t in self.events("targets")[-1]["targets"] if t["id"] == "home")
        self.assertIsNotNone(home["last"])

    def test_rescan_one_folder(self):
        stuff = os.path.join(self.home, "stuff")
        self.helper.handle({"op": "scan", "path": self.home})
        before = self.wait("opened")["size"]
        with open(os.path.join(stuff, "more"), "wb") as f:
            f.write(os.urandom(100000))
        self.helper.handle({"op": "rescan", "path": stuff})
        after = self.wait("opened", 2)
        self.assertEqual(after["root"], self.home)
        self.assertGreater(after["size"], before + 90000)

    def make(self, *names):
        for name in names:
            path = os.path.join(self.home, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w") as f:
                f.write("x" * 100)

    def test_clearing_the_cache_keeps_what_does_not_come_back(self):
        self.make(".cache/zen/blob", ".cache/loose", ".cache/cliphist/db", ".cache/coel/du/home.json", "Documents/mine")
        os.symlink(os.path.join(self.home, "Documents"), os.path.join(self.home, ".cache", "link"))
        freed, error = du.clean("cache")
        self.assertEqual(error, "")
        self.assertGreater(freed, 0)
        self.assertEqual(sorted(os.listdir(os.path.join(self.home, ".cache"))), ["cliphist", "coel"])
        self.assertTrue(os.path.exists(os.path.join(self.home, "Documents", "mine")))

    def test_clearing_build_output_leaves_the_project(self):
        self.make("p/package.json", "p/node_modules/dep/a", "p/src/main")
        self.assertEqual(du.clean("build")[1], "")
        self.assertEqual(sorted(os.listdir(os.path.join(self.home, "p"))), ["package.json", "src"])

    def test_root_delete_applies_the_same_guards(self):
        self.make("junk/a")
        junk = os.path.join(self.home, "junk")
        errors = io.StringIO()
        old, sys.stderr = sys.stderr, errors
        try:
            code = du.root_delete(["/nix/store/x", self.home, junk], [self.home])
        finally:
            sys.stderr = old
        self.assertEqual(code, 1)
        self.assertEqual(errors.getvalue().count("refused"), 2)
        self.assertFalse(os.path.exists(junk))

    def test_complete_and_not_a_folder(self):
        self.helper.handle({"op": "complete", "text": "~/st"})
        self.assertEqual(self.events("complete")[-1]["options"], ["stuff"])
        self.helper.handle({"op": "scan", "path": os.path.join(self.home, "small")})
        self.assertEqual(self.events("scanfail")[-1]["why"], "not a folder")


if __name__ == "__main__":
    unittest.main()
