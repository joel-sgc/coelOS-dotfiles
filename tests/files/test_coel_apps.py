"""coel-files: which apps open a file and what to run (modules/files/coel_apps.py), with made-up desktop entries."""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from test_coel_files import HELPER, HelperCase

ENTRIES = {
    "viewer.desktop": "[Desktop Entry]\nType=Application\nName=Viewer\nExec=env viewer %F\nMimeType=application/x-coel-test;\n",
    "editor.desktop": "[Desktop Entry]\nType=Application\nName=Editor\nExec=env editor --open %f\nMimeType=application/x-coel-test;text/plain;\nTerminal=true\n",
    "zebra.desktop": "[Desktop Entry]\nType=Application\nName=Zebra\nExec=env zebra %u\nMimeType=application/x-coel-test;\n",
    "hidden.desktop": "[Desktop Entry]\nType=Application\nName=Hidden\nExec=env hidden %f\nMimeType=application/x-coel-test;\nNoDisplay=true\n",
    "other.desktop": "[Desktop Entry]\nType=Application\nName=Other\nExec=env other\nMimeType=image/png;\n",
}


class Apps(HelperCase):
    def setUp(self):
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        data = Path(self.home.name) / "share"
        (data / "applications").mkdir(parents=True)
        for name, text in ENTRIES.items():
            (data / "applications" / name).write_text(text)
        # which apps claim which type: what `update-desktop-database` writes, and GIO reads
        (data / "applications" / "mimeinfo.cache").write_text(
            "[MIME Cache]\napplication/x-coel-test=editor.desktop;viewer.desktop;zebra.desktop;hidden.desktop;\n"
            "text/plain=editor.desktop;\nimage/png=other.desktop;\n")
        config = Path(self.home.name) / "config"
        config.mkdir()
        (config / "mimeapps.list").write_text("[Default Applications]\napplication/x-coel-test=zebra.desktop;\n")
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = Path(tmp.name)
        self.proc = subprocess.Popen([sys.executable, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     env={**os.environ, "GIO_USE_VFS": "local", "HOME": str(self.dir),
                                          "XDG_DATA_DIRS": str(data), "XDG_DATA_HOME": str(self.dir / ".data"),
                                          "XDG_CONFIG_HOME": str(config), "XDG_CACHE_HOME": str(self.dir / ".cache")})
        self.addCleanup(self.stop)
        self.buffer = b""

    def apps(self, mime, everything=False):
        self.send({"op": "apps", "req": 1, "mime": mime, "all": everything})
        r = self.reply()
        self.assertEqual((r["event"], r["mime"]), ("apps", mime))
        return r["apps"]

    def test_the_default_comes_first_then_the_rest_by_name(self):
        self.assertEqual([(a["name"], a["default"]) for a in self.apps("application/x-coel-test")],
                         [("Zebra", True), ("Editor", False), ("Viewer", False)])

    def test_what_is_hidden_is_not_offered(self):
        self.assertNotIn("hidden.desktop", [a["id"] for a in self.apps("application/x-coel-test")])
        self.assertNotIn("hidden.desktop", [a["id"] for a in self.apps("application/x-coel-test", True)])

    def test_a_terminal_app_says_so(self):
        found = {a["id"]: a for a in self.apps("application/x-coel-test")}
        self.assertEqual((found["editor.desktop"]["terminal"], found["viewer.desktop"]["terminal"]), (True, False))

    def test_every_app_when_asked(self):
        ids = [a["id"] for a in self.apps("application/x-coel-test", True)]
        self.assertTrue({"other.desktop", "viewer.desktop", "zebra.desktop", "editor.desktop"} <= set(ids))

    def test_a_type_nothing_handles(self):
        self.assertEqual(self.apps("application/x-nobody-handles-this"), [])

    def launch(self, app, *names, terminal=None):
        self.send({"op": "launch", "req": 2, "id": app, "uris": [(self.dir / n).as_uri() for n in names],
                   **({"terminal": terminal} if terminal else {})})
        return self.reply()

    def test_an_ordinary_app_goes_through_gio_launch(self):
        r = self.launch("viewer.desktop", "a b.txt", "c.txt")
        self.assertEqual((r["event"], r["argv"][:2]), ("launch", ["gio", "launch"]))
        self.assertTrue(r["argv"][2].endswith("/applications/viewer.desktop"))
        self.assertEqual(r["argv"][3:], [(self.dir / "a b.txt").as_uri(), (self.dir / "c.txt").as_uri()])

    def test_a_terminal_app_runs_in_the_terminal_with_its_placeholders_filled(self):
        r = self.launch("editor.desktop", "a b.txt", terminal=["ghostty", "-e"])
        self.assertEqual(r["argv"], ["ghostty", "-e", "env", "editor", "--open", str(self.dir / "a b.txt")])

    def test_an_app_that_is_not_installed(self):
        r = self.launch("nope.desktop", "a")
        self.assertEqual((r["event"], r["code"]), ("error", "no-app"))

    def test_nothing_odd_gets_through(self):
        for bad in ({"id": "../x.desktop", "uris": []}, {"id": "x", "uris": []}, {"id": "a.desktop", "uris": "x"},
                    {"id": "a.desktop", "uris": [], "terminal": [5]}, {"id": 5, "uris": []}):
            self.send({"op": "launch", "req": 3, **bad})
            self.assertEqual(self.reply()["code"], "bad-request", bad)
        self.send({"op": "apps", "req": 3, "mime": 5})
        self.assertEqual(self.reply()["code"], "bad-request")


if __name__ == "__main__":
    unittest.main()
