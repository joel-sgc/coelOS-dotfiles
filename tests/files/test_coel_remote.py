"""coel-files remote places (modules/files/coel_remote.py): servers and phones through gvfs.

The first half needs nothing but PyGObject: fake mounts and fake mount operations. The second runs the
whole helper against a real gvfs and a throwaway sshd on localhost (own D-Bus session, ssh-agent and HOME);
it is skipped when gvfs, sshd, ssh-agent or dbus-daemon are not installed. gvfs's ssh keeps accepted host
keys in the REAL ~/.ssh/known_hosts (ssh finds it through the password database, not $HOME), so that file is
put back as it was."""

import json
import os
import pwd
import queue
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

import coel_devices_path  # noqa: F401  (puts modules/files on sys.path)
import coel_remote
from coel_remote import Remote, address_of, kind_of, label_of, scheme_of

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

HELPER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "files", "coel_files.py")


class Names(unittest.TestCase):
    def test_what_kind_of_place_a_scheme_is(self):
        self.assertEqual([kind_of(s) for s in ("sftp", "smb", "davs", "nfs", "mtp", "afc", "gphoto2", "file", "trash", "recent", "")],
                         ["network", "network", "network", "network", "phone", "phone", "phone", "", "", "", ""])

    def test_the_scheme_of_an_address(self):
        self.assertEqual([scheme_of(u) for u in ("SFTP://h/x", "smb://h", "file:///x", "no scheme")], ["sftp", "smb", "file", ""])

    def test_the_address_shown_has_no_login(self):
        self.assertEqual([address_of(u) for u in ("smb://nas/photos/", "sftp://me@host/home/me", "mtp://Pixel_7_1234/")],
                         ["nas/photos", "host/home/me", "Pixel_7_1234"])


class Labels(unittest.TestCase):
    def test_gvfs_names_are_shortened_to_what_fits_a_sidebar(self):
        self.assertEqual([label_of(n, u) for n, u in (("sftp on jsgc-server", "sftp://jsgc-server/"), ("photos on nas", "smb://nas/photos"),
                                                       ("Pixel 7", "mtp://x/"), ("", "smb://nas/music/"))],
                         ["jsgc-server", "photos on nas", "Pixel 7", "nas/music"])


class FakeOperation:
    def __init__(self):
        self.calls = []

    def __getattr__(self, name):
        return lambda *args: self.calls.append((name,) + args)


class Prompts(unittest.TestCase):
    def setUp(self):
        self.events = []
        self.remote = Remote(lambda **m: self.events.append(m), lambda: None)
        self.op = FakeOperation()
        self.remote.operations[7] = (self.op, Gio.Cancellable())

    def test_a_login_is_asked_with_what_the_server_wants(self):
        flags = Gio.AskPasswordFlags.NEED_PASSWORD | Gio.AskPasswordFlags.NEED_USERNAME | Gio.AskPasswordFlags.SAVING_SUPPORTED
        self.remote.on_password(self.op, "Enter your password", "joel", "", flags, 7)
        (event,) = self.events
        self.assertEqual((event["event"], event["id"], event["kind"], event["message"], event["user"]), ("ask", 7, "password", "Enter your password", "joel"))
        self.assertEqual(event["flags"], {"user": True, "domain": False, "password": True, "anonymous": False, "save": True})

    def test_a_question_carries_its_choices(self):
        self.remote.on_question(self.op, "Trust this host?", ["Yes", "No"], 7)
        self.assertEqual((self.events[0]["kind"], self.events[0]["choices"]), ("question", ["Yes", "No"]))

    def test_the_answer_goes_to_gvfs_as_given(self):
        self.remote.answer(7, {"user": "me", "password": "pw", "domain": "WORK", "anonymous": False, "save": 1})
        names = [c[0] for c in self.op.calls]
        self.assertEqual(names, ["set_username", "set_domain", "set_password", "set_anonymous", "set_password_save", "reply"])
        self.assertEqual(self.op.calls[2], ("set_password", "pw"))
        self.assertEqual(self.op.calls[-1], ("reply", Gio.MountOperationResult.HANDLED))

    def test_a_choice_and_an_abort(self):
        self.remote.answer(7, {"choice": 1})
        self.assertEqual(self.op.calls[0], ("set_choice", 1))
        self.op.calls.clear()
        self.remote.answer(7, {"abort": True})
        self.assertEqual(self.op.calls, [("reply", Gio.MountOperationResult.ABORTED)])

    def test_nonsense_in_an_answer_is_ignored(self):
        self.remote.answer(7, {"user": 5, "password": None, "save": 9, "choice": True, "anonymous": "yes"})
        self.assertEqual([c[0] for c in self.op.calls], ["reply"])

    def test_an_answer_to_nothing_is_nothing(self):
        self.remote.answer(99, {"password": "x"})
        self.assertEqual(self.op.calls, [])

    def test_a_failed_or_stopped_connection_reports_once(self):
        self.remote.finish(7, "sftp://h/", False, "Permission denied")
        self.remote.finish(7, "sftp://h/", False, "again")
        self.assertEqual([(e["event"], e["ok"], e["message"]) for e in self.events], [("mounted", False, "Permission denied")])


class FakeMount:
    def __init__(self, uri, name, eject=False, shadowed=False):
        self.uri, self.name, self.eject, self.shadowed = uri, name, eject, shadowed

    def is_shadowed(self):
        return self.shadowed

    def get_default_location(self):
        return Gio.File.new_for_uri(self.uri)

    def get_root(self):
        return self.get_default_location()

    def get_name(self):
        return self.name

    def can_eject(self):
        return self.eject

    def can_unmount(self):
        return True


class FakeVolume:
    def __init__(self, uri, name, mount=None):
        self.uri, self.name, self.mount = uri, name, mount

    def get_mount(self):
        return self.mount

    def get_activation_root(self):
        return Gio.File.new_for_uri(self.uri) if self.uri else None

    def get_name(self):
        return self.name


class FakeMonitor:
    def __init__(self, mounts, volumes):
        self.mounts, self.volumes = mounts, volumes

    def get_mounts(self):
        return self.mounts

    def get_volumes(self):
        return self.volumes


class Busy(unittest.TestCase):
    """A refused unmount is reported as busy (the window then asks); it is only forced when told to."""

    def setUp(self):
        self.events, self.flags = [], []
        test = self

        class Mount(FakeMount):
            def unmount_with_operation(self, flags, operation, cancel, done, data):
                test.flags.append(flags)
                test.operation, test.done = operation, lambda: done(self, None, data)

            def unmount_with_operation_finish(self, result):
                if test.refuse:
                    raise GLib.Error.new_literal(Gio.io_error_quark(), "GMountOperation aborted", Gio.IOErrorEnum.FAILED_HANDLED)

        self.remote = Remote(lambda **m: self.events.append(m), lambda: None)
        self.uri = "mtp://Phone/"
        self.remote.monitor = FakeMonitor([Mount(self.uri, "Phone")], [])
        self.refuse = True

    def test_in_use_says_so_and_names_what_gvfs_names(self):
        self.remote.unmount(self.uri)
        operation = FakeOperation()
        self.remote.on_busy(operation, "Volume is busy", [os.getpid()], ["Unmount Anyway", "Cancel"], self.uri)
        self.assertEqual(operation.calls, [("reply", Gio.MountOperationResult.ABORTED)])
        self.done()
        (event,) = self.events
        self.assertEqual((event["ok"], event["busy"], event["message"], len(event["apps"])), (False, True, "it is in use", 1))
        self.assertEqual(self.flags, [Gio.MountUnmountFlags.NONE])

    def test_in_use_by_nothing_gvfs_can_name(self):
        self.remote.unmount(self.uri)
        self.remote.on_busy(FakeOperation(), "Volume is busy", [], [], self.uri)
        self.done()
        self.assertEqual((self.events[0]["busy"], self.events[0]["apps"]), (True, []))

    def test_forcing_only_when_asked(self):
        self.refuse = False
        self.remote.unmount(self.uri, True)
        self.done()
        self.assertEqual((self.flags, self.events[0]["ok"], self.events[0]["busy"]), ([Gio.MountUnmountFlags.FORCE], True, False))


class Listing(unittest.TestCase):
    def devices(self, mounts, volumes):
        remote = Remote(lambda **m: None, lambda: None)
        remote.monitor = FakeMonitor(mounts, volumes)
        remote.capacity = lambda uri: ("mounted", 1000, 250)
        return remote.devices()

    def test_servers_and_phones_are_listed_and_the_rest_is_not(self):
        got = self.devices(
            [FakeMount("smb://nas/photos", "photos on nas"), FakeMount("mtp://Pixel_1/", "Pixel 7", eject=True),
             FakeMount("file:///run/media/x", "a stick"), FakeMount("trash:///", "Trash"), FakeMount("archive://x/", "an archive")], [])
        self.assertEqual([(d["kind"], d["label"], d["mounted"], d["removable"]) for d in got],
                         [("network", "photos on nas", True, True), ("phone", "Pixel 7", True, True)])
        self.assertEqual((got[0]["uri"].rstrip("/"), got[0]["remote"], got[0]["total"], got[0]["free"], got[0]["path"]), ("smb://nas/photos", "nas/photos", 1000, 250, ""))

    def test_a_phone_is_listed_once_under_a_readable_name(self):
        """A mounted phone is two mounts: the daemon's (shadowed) and the one standing for it."""
        address = "mtp://Nothing_TUNA-QRD_SN%3AEE1A7454_000483574000317/"
        got = self.devices([FakeMount(address, "mtp", shadowed=True), FakeMount(address, "TUNA QRD SN:EE1A7454")], [])
        self.assertEqual([(d["label"], d["kind"], d["mounted"]) for d in got], [("Nothing phone", "phone", True)])
        self.assertEqual(label_of("Pixel 7", "mtp://Google_Pixel_7_1/"), "Pixel 7")

    def test_a_plugged_in_phone_is_listed_before_it_is_opened(self):
        got = self.devices([], [FakeVolume("mtp://Pixel_1/", "Pixel 7"), FakeVolume("", "a disk"),
                                FakeVolume("mtp://Opened/", "Opened", mount=FakeMount("mtp://Opened/", "Opened"))])
        self.assertEqual([(d["kind"], d["label"], d["mounted"], d["uri"]) for d in got], [("phone", "Pixel 7", False, "mtp://Pixel_1/")])

    def test_without_gvfs_there_is_nothing(self):
        remote = Remote(lambda **m: None, lambda: None)
        self.assertEqual(remote.devices(), [])


# ------------------------------------------------------------------ the real thing

def find_gvfs():
    import glob
    found = sorted(glob.glob("/nix/store/*-gvfs-*/share/dbus-1/services/org.gtk.vfs.Daemon.service"))
    if found:   # (it is a dependency of this suite, so it is in the store; none of its outputs is on PATH)
        return os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(found[-1]))))
    for base in os.environ.get("XDG_DATA_DIRS", "").split(":") + [os.path.join(os.path.dirname(os.path.dirname(p)), "share") for p in os.environ.get("PATH", "").split(":")]:
        if base and os.path.exists(os.path.join(base, "dbus-1", "services", "org.gtk.vfs.Daemon.service")):
            return os.path.dirname(base)
    return ""


class Real(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.gvfs = os.environ.get("COEL_TEST_GVFS") or find_gvfs()
        needs = [shutil.which(t) for t in ("sshd", "ssh-agent", "ssh-add", "ssh-keygen", "dbus-daemon")]
        if not cls.gvfs or not all(needs) or not os.path.exists(os.path.join(cls.gvfs, "lib", "gio", "modules")):
            raise unittest.SkipTest("needs gvfs, sshd, ssh-agent and dbus-daemon")
        sshd = needs[0]
        # sshd wants an absolute path and its own sftp-server
        cls.sftp = next((p for p in (os.path.join(os.path.dirname(os.path.dirname(sshd)), "libexec", "sftp-server"),) if os.path.exists(p)), "")
        if not cls.sftp:
            raise unittest.SkipTest("no sftp-server next to sshd")
        cls.real_home = pwd.getpwuid(os.getuid()).pw_dir
        cls.known_hosts = os.path.join(cls.real_home, ".ssh", "known_hosts")
        cls.backup = Path(cls.known_hosts).read_bytes() if os.path.exists(cls.known_hosts) else None
        cls.procs = []
        cls.tmp = tempfile.mkdtemp(prefix="gvt-", dir="/tmp")
        t = cls.tmp
        for d in ("home/.ssh", "srv/pub/sub", "run", "bus"):
            os.makedirs(os.path.join(t, d), exist_ok=True)
        os.chmod(os.path.join(t, "home/.ssh"), 0o700)
        (Path(t) / "srv/pub/hello.txt").write_text("hello")
        (Path(t) / "srv/pub/sub/inner.txt").write_text("in")
        key = os.path.join(t, "home/.ssh/id_ed25519")
        for name in (key, os.path.join(t, "hostkey")):
            subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", name], check=True)
        shutil.copy(key + ".pub", os.path.join(t, "authorized_keys"))
        cls.port = 20000 + os.getpid() % 20000
        Path(t, "sshd_config").write_text(
            f"Port {cls.port}\nListenAddress 127.0.0.1\nHostKey {t}/hostkey\nAuthorizedKeysFile {t}/authorized_keys\n"
            f"PasswordAuthentication no\nKbdInteractiveAuthentication no\nUsePAM no\nStrictModes no\nPidFile {t}/sshd.pid\n"
            f"Subsystem sftp {cls.sftp}\n")
        cls.procs.append(subprocess.Popen([sshd, "-f", os.path.join(t, "sshd_config"), "-D", "-e"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        agent = subprocess.run(["ssh-agent", "-s"], capture_output=True, text=True, check=True).stdout
        sock = next(line.split("=")[1].split(";")[0] for line in agent.splitlines() if line.startswith("SSH_AUTH_SOCK="))
        pid = int(next(line.split("=")[1].split(";")[0] for line in agent.splitlines() if line.startswith("SSH_AGENT_PID=")))
        cls.agent_pid = pid
        subprocess.run(["ssh-add", "-q", key], check=True, env={**os.environ, "SSH_AUTH_SOCK": sock})
        cls.env = {**os.environ, "SSH_AUTH_SOCK": sock, "HOME": os.path.join(t, "home"), "XDG_RUNTIME_DIR": os.path.join(t, "run"),
                   "XDG_DATA_HOME": os.path.join(t, "home/.local/share"), "XDG_CACHE_HOME": os.path.join(t, "home/.cache"),
                   "XDG_CONFIG_HOME": os.path.join(t, "home/.config"),
                   "XDG_DATA_DIRS": os.path.join(cls.gvfs, "share") + ":" + os.environ.get("XDG_DATA_DIRS", ""),
                   "GIO_EXTRA_MODULES": os.path.join(cls.gvfs, "lib", "gio", "modules")}
        Path(t, "bus.conf").write_text(f"""<busconfig><type>session</type><listen>unix:dir={t}/bus</listen><auth>EXTERNAL</auth><standard_session_servicedirs/>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/><allow user="*"/></policy></busconfig>""")
        bus = subprocess.Popen(["dbus-daemon", "--config-file=" + os.path.join(t, "bus.conf"), "--nofork", "--print-address=1"],
                               stdout=subprocess.PIPE, text=True, env=cls.env, stderr=subprocess.DEVNULL)
        cls.procs.append(bus)
        cls.env["DBUS_SESSION_BUS_ADDRESS"] = bus.stdout.readline().strip()
        time.sleep(1)  # sshd listening

    @classmethod
    def tearDownClass(cls):
        for proc in getattr(cls, "procs", []):
            proc.terminate()
        if getattr(cls, "agent_pid", 0):
            try:
                os.kill(cls.agent_pid, signal.SIGTERM)
            except OSError:
                pass
        subprocess.run(["pkill", "-u", str(os.getuid()), "-x", "gvfsd"], capture_output=True)
        subprocess.run(["pkill", "-u", str(os.getuid()), "-x", "gvfsd-sftp"], capture_output=True)
        if hasattr(cls, "known_hosts"):   # what gvfs's ssh may have added to it
            if cls.backup is None:
                if os.path.exists(cls.known_hosts):
                    os.unlink(cls.known_hosts)
            else:
                Path(cls.known_hosts).write_bytes(cls.backup)
        shutil.rmtree(getattr(cls, "tmp", "/nonexistent"), ignore_errors=True)

    def setUp(self):
        self.helper = subprocess.Popen([sys.executable, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=self.env)
        self.addCleanup(self.stop)
        self.q = queue.Queue()
        threading.Thread(target=lambda: [self.q.put(json.loads(line)) for line in self.helper.stdout], daemon=True).start()
        self.send(op="sidebar")

    def stop(self):
        self.helper.stdin.close()
        try:
            self.helper.wait(5)
        finally:
            self.helper.kill()

    def send(self, **message):
        self.helper.stdin.write((json.dumps(message) + "\n").encode())
        self.helper.stdin.flush()

    def wait(self, want, timeout=40):
        end = time.time() + timeout
        while time.time() < end:
            try:
                m = self.q.get(timeout=0.3)
            except queue.Empty:
                continue
            if want(m):
                return m
        self.fail("timed out")

    def url(self, path=""):
        return f"sftp://127.0.0.1:{self.port}{self.tmp}/srv/pub{path}"

    def connect(self, ident, uri):
        self.send(op="connect-uri", id=ident, uri=uri)
        while True:
            m = self.wait(lambda m: m.get("event") in ("ask", "mounted"))
            if m["event"] == "mounted":
                return m
            self.send(op="answer", id=ident, choice=0)   # a host key to trust

    def test_connect_browse_show_and_unmount(self):
        m = self.connect(1, self.url())
        self.assertEqual((m["ok"], m["message"]), (True, ""))
        self.send(op="list", req=1, path=self.url())
        listing = self.wait(lambda m: m.get("event") in ("listing", "error"))
        self.assertEqual([(e["name"], e["dir"]) for e in listing["entries"]], [("sub", True), ("hello.txt", False)])
        self.send(op="list", req=2, path=self.url("/sub"))
        self.assertEqual([e["name"] for e in self.wait(lambda m: m.get("req") == 2)["entries"]], ["inner.txt"])
        deadline = time.time() + 10
        mine = []
        while not mine and time.time() < deadline:
            self.send(op="sidebar")
            side = self.wait(lambda m: m.get("event") == "sidebar")
            mine = [d for d in side["devices"] if d.get("gvfs") and d["scheme"] == "sftp"]   # (a phone may be plugged in)
        self.assertEqual([(d["kind"], d["mounted"], d["state"], d["scheme"]) for d in mine], [("network", True, "mounted", "sftp")])
        self.send(op="unmount", uri=m["root"])
        gone = self.wait(lambda m: m.get("event") == "eject")
        self.assertEqual((gone["ok"], gone["message"]), (True, ""))

    def test_a_server_that_is_not_there_says_so(self):
        self.send(op="connect-uri", id=2, uri="sftp://127.0.0.1:9/nothing")
        m = self.wait(lambda m: m.get("event") == "mounted")
        self.assertFalse(m["ok"])
        self.assertTrue(m["message"])

    def test_an_unmounted_place_cannot_be_listed(self):
        self.send(op="list", req=1, path="sftp://127.0.0.1:1/x")
        self.assertEqual(self.wait(lambda m: m.get("req") == 1)["code"], "not-mounted")

    def test_bad_requests_are_refused(self):
        for bad in ({"op": "connect-uri", "id": "x", "uri": "sftp://h/"}, {"op": "connect-uri", "id": 1, "uri": "no scheme"},
                    {"op": "connect-uri", "id": 1, "uri": 5}, {"op": "unmount", "uri": 5}, {"op": "answer", "id": True}):
            self.send(**bad)
            self.assertEqual(self.wait(lambda m: m.get("event") == "error")["code"], "bad-request", bad)

    def test_unmounting_what_is_not_mounted(self):
        self.send(op="unmount", uri="sftp://nowhere/")
        self.assertFalse(self.wait(lambda m: m.get("event") == "eject")["ok"])


if __name__ == "__main__":
    unittest.main()
