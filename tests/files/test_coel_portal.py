"""coel's file chooser portal backend (modules/files/coel_portal.py), on a private D-Bus session
with a fake picker window: it reads the request from COEL_FILES_PICK and does what the test's
behavior.json says (answer, exit, wait)."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
PORTAL = os.path.join(HERE, "..", "..", "modules", "files", "coel_portal.py")
NAME, OBJECT = "org.freedesktop.impl.portal.desktop.coel", "/org/freedesktop/portal/desktop"
FAKE = '''
import json, os, sys, time
d = os.environ["COEL_FAKE_DIR"]
request = json.loads(os.environ["COEL_FILES_PICK"])
json.dump({"request": request, "argv": sys.argv[1:]}, open(d + "/seen.json", "w"))
b = json.load(open(d + "/behavior.json"))
if "sleep" in b:
    time.sleep(b["sleep"])
if "answer" in b:
    json.dump(b["answer"], open(request["result"], "w"))
elif "raw" in b:
    open(request["result"], "w").write(b["raw"])
sys.exit(b.get("exit", 0))
'''


class Portal(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not shutil.which("dbus-daemon"):
            raise unittest.SkipTest("no dbus-daemon")
        cls.tmp = tempfile.mkdtemp(prefix="coel-portal-test-")
        cls.fake_dir = os.path.join(cls.tmp, "fake")
        os.mkdir(cls.fake_dir)
        cls.fake = os.path.join(cls.tmp, "fake-picker")
        Path(cls.fake).write_text(FAKE)
        config = os.path.join(cls.tmp, "bus.conf")
        Path(config).write_text(f"""<busconfig><type>session</type><listen>unix:dir={cls.tmp}</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/><allow user="*"/></policy></busconfig>""")
        cls.bus = subprocess.Popen(["dbus-daemon", "--config-file=" + config, "--nofork", "--print-address=1"], stdout=subprocess.PIPE, text=True)
        cls.address = cls.bus.stdout.readline().strip()
        env = {**os.environ, "DBUS_SESSION_BUS_ADDRESS": cls.address, "COEL_PICKER_CMD": sys.executable + " " + cls.fake, "COEL_FAKE_DIR": cls.fake_dir,
               "XDG_RUNTIME_DIR": cls.tmp, "COEL_PORTAL_IDLE": "0"}
        cls.service = subprocess.Popen([sys.executable, PORTAL], env=env)
        cls.client = Gio.DBusConnection.new_for_address_sync(
            cls.address, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
        for _ in range(100):  # until it owns its name
            owned = cls.client.call_sync("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner",
                                         GLib.Variant("(s)", (NAME,)), None, Gio.DBusCallFlags.NONE, 2000, None).unpack()[0]
            if owned:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError("the portal never started")

    @classmethod
    def tearDownClass(cls):
        cls.service.terminate()
        cls.service.wait(5)
        cls.bus.terminate()
        cls.bus.wait(5)
        shutil.rmtree(cls.tmp, ignore_errors=True)

    counter = 0

    def behave(self, **behavior):
        Path(self.fake_dir, "behavior.json").write_text(json.dumps(behavior))
        for stale in ("seen.json",):
            try:
                os.unlink(os.path.join(self.fake_dir, stale))
            except FileNotFoundError:
                pass

    def handle(self):
        Portal.counter += 1
        return f"/org/freedesktop/portal/desktop/request/test/t{Portal.counter}"

    def call(self, method, options=None, title="A title", handle=None):
        reply = self.client.call_sync(
            NAME, OBJECT, "org.freedesktop.impl.portal.FileChooser", method,
            GLib.Variant("(osssa{sv})", (handle or self.handle(), "org.example.App", "x11:1", title, options or {})),
            GLib.VariantType("(ua{sv})"), Gio.DBusCallFlags.NONE, 20000, None)
        code, results = reply.unpack()
        return code, results

    def seen(self):
        return json.loads(Path(self.fake_dir, "seen.json").read_text())

    def path_bytes(self, path):
        return GLib.Variant("ay", list(os.fsencode(path) + b"\0"))

    # ---- what the window is asked ----

    def test_open_one_file_with_filters(self):
        self.behave(answer={"uris": ["file:///tmp/a.png"], "filter": 1})
        filters = GLib.Variant("a(sa(us))", [("Text", [(0, "*.txt")]), ("Images", [(1, "image/png"), (0, "*.jpg")])])
        code, results = self.call("OpenFile", {
            "filters": filters, "current_filter": GLib.Variant("(sa(us))", ("Images", [(1, "image/png"), (0, "*.jpg")])),
            "accept_label": GLib.Variant("s", "_Attach"), "current_folder": self.path_bytes("/tmp")}, title="Attach a picture")
        self.assertEqual(code, 0)
        self.assertEqual(results["uris"], ["file:///tmp/a.png"])
        self.assertEqual(results["current_filter"], ("Images", [(1, "image/png"), (0, "*.jpg")]))
        self.assertEqual(results["choices"], [])
        seen = self.seen()
        req = seen["request"]
        self.assertEqual((req["mode"], req["title"], req["accept"], req["multiple"], req["filter"], req["folder"]),
                         ("open", "Attach a picture", "Attach", False, 1, "/tmp"))
        self.assertEqual(req["filters"], [{"name": "Text", "rules": [["glob", "*.txt"]]},
                                          {"name": "Images", "rules": [["mime", "image/png"], ["glob", "*.jpg"]], "also": ["image/apng"]}])
        self.assertEqual(seen["argv"], ["/tmp"])

    def test_several_files_and_folders(self):
        self.behave(answer={"uris": ["file:///a", "file:///b%20c"]})
        code, results = self.call("OpenFile", {"multiple": GLib.Variant("b", True)})
        self.assertEqual((code, results["uris"]), (0, ["file:///a", "file:///b%20c"]))
        self.assertTrue(self.seen()["request"]["multiple"])
        self.assertEqual(self.seen()["argv"], [])
        self.behave(answer={"uris": ["file:///home"]})
        self.call("OpenFile", {"directory": GLib.Variant("b", True)})
        self.assertEqual(self.seen()["request"]["mode"], "folder")

    def test_save_one_file(self):
        self.behave(answer={"uris": ["file:///tmp/report.pdf"]})
        code, results = self.call("SaveFile", {"current_name": GLib.Variant("s", "report.pdf"),
                                               "current_folder": self.path_bytes("/tmp")})
        self.assertEqual((code, results["uris"]), (0, ["file:///tmp/report.pdf"]))
        req = self.seen()["request"]
        self.assertEqual((req["mode"], req["name"], req["folder"]), ("save", "report.pdf", "/tmp"))

    def test_save_takes_the_name_and_folder_from_a_current_file(self):
        self.behave(answer={"uris": ["file:///tmp/x"]})
        self.call("SaveFile", {"current_file": self.path_bytes("/home/me/doc.txt")})
        req = self.seen()["request"]
        self.assertEqual((req["name"], req["folder"]), ("doc.txt", "/home/me"))

    def test_save_several(self):
        self.behave(answer={"uris": ["file:///tmp/one.txt", "file:///tmp/two.txt"]})
        files = GLib.Variant("aay", [list(b"/x/one.txt\0"), list(b"/y/two.txt\0"), list(b"/z/..\0")])
        code, results = self.call("SaveFiles", {"files": files, "current_folder": self.path_bytes("/tmp")})
        self.assertEqual(code, 0)
        req = self.seen()["request"]
        self.assertEqual((req["mode"], req["names"], req["folder"]), ("savefiles", ["one.txt", "two.txt"], "/tmp"))

    def test_the_portals_extra_choices_come_back_untouched(self):
        self.behave(answer={"uris": ["file:///tmp/a"]})
        choices = GLib.Variant("a(ssa(ss)s)", [("encoding", "Encoding", [("utf8", "UTF-8"), ("l1", "Latin-1")], "utf8")])
        code, results = self.call("OpenFile", {"choices": choices})
        self.assertEqual(results["choices"], [("encoding", "utf8")])

    # ---- how it ends ----

    def test_closing_the_window_is_cancelling(self):
        self.behave()
        self.assertEqual(self.call("OpenFile"), (1, {}))

    def test_a_crash_is_not_a_cancel(self):
        self.behave(exit=3)
        self.assertEqual(self.call("OpenFile")[0], 2)

    def test_nonsense_answers_are_refused(self):
        for answer in ({"raw": "not json"}, {"answer": {"uris": []}}, {"answer": {"uris": ["http://evil/x"]}},
                       {"answer": {"uris": ["file:///ok", 5]}}, {"answer": {"uris": ["relative/path"]}}, {"answer": ["file:///x"]}):
            self.behave(**answer)
            self.assertEqual(self.call("OpenFile")[0], 2, answer)

    def test_the_portal_can_close_a_request(self):
        self.behave(sleep=30)
        handle = self.handle()
        outcome = {}

        def ask():
            outcome["reply"] = self.call("OpenFile", handle=handle)

        thread = threading.Thread(target=ask)
        thread.start()
        for _ in range(100):
            if os.path.exists(os.path.join(self.fake_dir, "seen.json")):
                break
            time.sleep(0.1)
        time.sleep(0.3)
        self.client.call_sync(NAME, handle, "org.freedesktop.impl.portal.Request", "Close", None, None, Gio.DBusCallFlags.NONE, 5000, None)
        thread.join(15)
        self.assertEqual(outcome["reply"][0], 2)

    def test_the_scratch_folders_are_cleaned_up(self):
        self.behave(answer={"uris": ["file:///tmp/a"]})
        self.call("OpenFile")
        self.behave()
        self.call("OpenFile")
        self.assertEqual([n for n in os.listdir(self.tmp) if n.startswith("coel-pick-")], [])

    def test_two_at_once(self):
        self.behave(sleep=1, answer={"uris": ["file:///tmp/a"]})
        out = []
        threads = [threading.Thread(target=lambda: out.append(self.call("OpenFile"))) for _ in range(2)]
        started = time.time()
        for t in threads:
            t.start()
        for t in threads:
            t.join(20)
        self.assertEqual([c for c, _ in out], [0, 0])
        self.assertLess(time.time() - started, 3.5)

    def test_it_keeps_serving_after_all_that(self):
        self.behave(answer={"uris": ["file:///tmp/a"]})
        self.assertEqual(self.call("OpenFile")[0], 0)


class Options(unittest.TestCase):
    """The pure parts, without a bus."""

    def setUp(self):
        sys.path.insert(0, os.path.join(HERE, "..", "..", "modules", "files"))
        import coel_portal
        self.p = coel_portal

    def test_names_must_be_one_plain_name(self):
        self.assertEqual([self.p.safe_name(n) for n in ("a.txt", "a/b", "", ".", "..", "x\0y", 5)], ["a.txt", "", "", "", "", "", ""])

    def test_paths_come_from_nul_terminated_bytes(self):
        self.assertEqual(self.p.bytes_path(b"/home/me\0"), "/home/me")
        self.assertEqual(self.p.bytes_path([47, 120, 0]), "/x")
        self.assertEqual(self.p.bytes_path(b"relative\0"), "")
        self.assertEqual(self.p.bytes_path("not bytes"), "")

    def test_a_current_filter_that_is_not_listed_joins_the_list(self):
        filters, chosen = self.p.read_filters({"filters": [("A", [(0, "*.a")])], "current_filter": ("B", [(1, "text/*")])})
        self.assertEqual((len(filters), chosen), (2, 1))
        filters, chosen = self.p.read_filters({"filters": [("A", [(0, "*.a")])]})
        self.assertEqual(chosen, 0)
        self.assertEqual(self.p.read_filters({}), ([], -1))

    def test_a_place_gvfs_mounted_is_handed_over_as_its_local_path(self):
        resolve = {"sftp://h/x/a%20b.txt": "/run/user/1000/gvfs/sftp:host=h/x/a b.txt"}.get
        self.assertEqual(self.p.local_uri("sftp://h/x/a%20b.txt", resolve), "file:///run/user/1000/gvfs/sftp:host=h/x/a%20b.txt")
        self.assertEqual(self.p.local_uri("file:///home/me/x", resolve), "file:///home/me/x")
        for bad in ("smb://unmounted/x", "file://relative", "http://evil/x", "sftp://h/\0", ""):
            self.assertEqual(self.p.local_uri(bad, resolve), "", bad)
        self.assertEqual(self.p.local_uri("sftp://h/x", lambda u: (_ for _ in ()).throw(RuntimeError("daemon gone"))), "")

    def test_what_browsers_send_reaches_the_window_as_they_sent_it(self):
        """The fixture's cases (also read by files.test.js, which checks what the window then lists)."""
        cases = json.loads(Path(HERE, "browser_filters.json").read_text())["cases"]
        for case in cases:
            filters = [(name, [tuple(r) for r in rules]) for name, rules in case["options"]["filters"]]
            got = self.p.make_request("OpenFile", "Upload", {"filters": filters}, "/tmp/x")["filters"]
            want = case["request"]
            self.assertEqual([(f["name"], f["rules"]) for f in got], [(f["name"], f["rules"]) for f in want], case["what"])
            for mine, theirs in zip(got, want):
                missing = set(theirs.get("also", [])) - set(mine.get("also", []))
                self.assertEqual(missing, set(), case["what"])

    def test_the_filter_handed_back_is_the_one_sent_without_the_subtypes(self):
        request = self.p.make_request("OpenFile", "", {"filters": [("Text", [(1, "text/plain")])]}, "/x")
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as answer:
            json.dump({"uris": ["file:///a.md"], "filter": 0}, answer)
        self.addCleanup(os.unlink, answer.name)
        code, results = self.p.read_answer(answer.name, request)
        self.assertEqual((code, results["current_filter"].unpack()), (0, ("Text", [(1, "text/plain")])))

    def test_junk_filters_are_dropped(self):
        filters, _ = self.p.read_filters({"filters": [("ok", [(0, "*.x"), (7, "bad")]), "junk", ("n", [("z", "q")])]})
        self.assertEqual(filters, [("ok", [(0, "*.x")])])


if __name__ == "__main__":
    unittest.main()
