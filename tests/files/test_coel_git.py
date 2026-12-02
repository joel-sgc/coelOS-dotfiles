"""coel-files git status (modules/files/coel_git.py), on throwaway repositories."""

import os
import subprocess
import unittest

from test_coel_files import HelperCase

GIT_ENV = {"GIT_AUTHOR_NAME": "t", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "t", "GIT_COMMITTER_EMAIL": "t@t",
           "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"}


class Status(HelperCase):
    def git(self, *args, cwd=None):
        subprocess.run(["git", *args], cwd=cwd or self.dir, check=True, env={**os.environ, **GIT_ENV},
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def repo(self):
        self.git("init", "-q", "-b", "main")
        (self.dir / "kept.txt").write_text("1")
        (self.dir / "sub").mkdir()
        (self.dir / "sub" / "deep.txt").write_text("1")
        self.git("add", ".")
        self.git("commit", "-qm", "first")

    def status(self, folder=None, req=1):
        self.send({"op": "git", "req": req, "uri": (folder or self.dir).as_uri()})
        r = self.reply(timeout=30)
        self.assertEqual((r["event"], r["req"]), ("git", req))
        return r["repo"]

    def test_not_a_repository(self):
        self.assertIsNone(self.status())

    def test_a_clean_repository(self):
        self.repo()
        r = self.status()
        self.assertEqual((r["branch"], r["ahead"], r["behind"], r["changed"], r["marks"]), ("main", 0, 0, 0, {}))

    def test_where_the_top_is_and_whether_it_is_a_flake(self):
        self.repo()
        top = self.status()
        self.assertEqual((os.path.realpath(top["root"]), top["atRoot"], top["flake"]), (os.path.realpath(self.dir), True, False))
        (self.dir / "flake.nix").write_text("{}")
        self.assertTrue(self.status()["flake"])
        inner = self.status(self.dir / "sub")
        self.assertEqual((inner["atRoot"], inner["flake"]), (False, True))

    def test_what_changed_and_what_is_new(self):
        self.repo()
        (self.dir / "kept.txt").write_text("2")                  # modified
        (self.dir / "new.txt").write_text("x")                   # untracked
        (self.dir / "staged.txt").write_text("x")
        self.git("add", "staged.txt")                            # added
        (self.dir / "sub" / "deep.txt").write_text("2")          # inside a folder
        (self.dir / "fresh").mkdir()
        (self.dir / "fresh" / "a").write_text("x")               # an untracked folder
        r = self.status()
        self.assertEqual(r["marks"], {"kept.txt": "M", "new.txt": "?", "staged.txt": "A", "sub": "M", "fresh": "?"})
        self.assertEqual(r["changed"], 5)

    def test_a_subfolder_sees_only_itself(self):
        self.repo()
        (self.dir / "kept.txt").write_text("2")
        (self.dir / "sub" / "deep.txt").write_text("2")
        (self.dir / "sub" / "inner").mkdir()
        (self.dir / "sub" / "inner" / "x").write_text("x")
        r = self.status(self.dir / "sub")
        self.assertEqual(r["marks"], {"deep.txt": "M", "inner": "?"})
        self.assertEqual(r["changed"], 3)  # the whole repository's

    def test_a_folder_with_both_shows_the_more_important_mark(self):
        self.repo()
        (self.dir / "sub" / "deep.txt").write_text("2")
        (self.dir / "sub" / "new").write_text("x")
        self.assertEqual(self.status()["marks"], {"sub": "M"})

    def test_a_rename_and_a_deletion(self):
        self.repo()
        self.git("mv", "kept.txt", "moved.txt")
        os.unlink(self.dir / "sub" / "deep.txt")
        r = self.status()
        self.assertEqual(r["marks"], {"moved.txt": "M", "sub": "M"})
        self.assertEqual(r["changed"], 2)

    def test_awkward_names(self):
        self.repo()
        for name in ("a b", "ü", "new\nline"):
            (self.dir / name).write_text("x")
        self.assertEqual(set(self.status()["marks"]), {"a b", "ü", "new\nline"})

    def test_ahead_of_its_upstream(self):
        self.repo()
        origin = self.dir.parent / (self.dir.name + "-origin")
        self.git("init", "-q", "--bare", str(origin))
        self.addCleanup(subprocess.run, ["rm", "-rf", str(origin)])
        self.git("remote", "add", "origin", str(origin))
        self.git("push", "-qu", "origin", "main")
        (self.dir / "kept.txt").write_text("2")
        self.git("commit", "-qam", "second")
        r = self.status()
        self.assertEqual((r["ahead"], r["behind"], r["changed"]), (1, 0, 0))

    def test_a_repository_cannot_run_its_own_program(self):
        self.repo()
        marker = self.dir / "ran"
        self.git("config", "core.fsmonitor", f"touch {marker}; echo")
        self.status()
        self.assertFalse(marker.exists())

    def test_nothing_is_written(self):
        self.repo()
        (self.dir / "kept.txt").write_text("2")
        before = os.stat(self.dir / ".git" / "index").st_mtime_ns
        self.status()
        self.assertEqual(os.stat(self.dir / ".git" / "index").st_mtime_ns, before)
        self.assertFalse((self.dir / ".git" / "index.lock").exists())

    def test_not_a_local_folder(self):
        self.send({"op": "git", "req": 1, "uri": "sftp://host/x"})
        self.assertIsNone(self.reply()["repo"])


if __name__ == "__main__":
    unittest.main()
