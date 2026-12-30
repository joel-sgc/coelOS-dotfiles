"""modules/phone-link/coel-phone.sh: the verbs the phone's forced command answers, against fake sysfs, /proc and tools."""

import atexit
import base64
import os
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "phone-link", "coel-phone.sh")


def write(path, text, mode=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)
    if mode:
        os.chmod(path, mode)


class Fake:
    """A throwaway machine: battery files, /proc files, and stand-ins for loginctl, nmcli, wl-paste and paplay."""

    def __init__(self, battery=("64", "Charging"), ssid="LUC", locked=False, clipboard="hello coel"):
        d = tempfile.mkdtemp()
        atexit.register(shutil.rmtree, d, True)
        self.dir = d
        self.log = os.path.join(d, "log")
        if battery:
            write(os.path.join(d, "sys", "BAT1", "capacity"), battery[0] + "\n")
            write(os.path.join(d, "sys", "BAT1", "status"), battery[1] + "\n")
        os.makedirs(os.path.join(d, "sys"), exist_ok=True)
        write(os.path.join(d, "proc", "stat"), "cpu  100 0 100 800 0 0 0 0 0 0\n")
        write(os.path.join(d, "proc", "uptime"), "3600.55 7000.00\n")
        x = stat.S_IRWXU
        write(os.path.join(d, "bin", "loginctl"),
              '#!/bin/sh\ncase "$*" in\n *Display*) echo 3 ;;\n *LockedHint*) echo %s ;;\n *) echo "loginctl $*" >> "%s" ;;\nesac\n' % ("yes" if locked else "no", self.log), x)
        write(os.path.join(d, "bin", "nmcli"), '#!/bin/sh\necho "no:Other"\necho "yes:%s"\n' % ssid if ssid else "#!/bin/sh\nexit 0\n", x)
        write(os.path.join(d, "bin", "wl-paste"), '#!/bin/sh\nprintf %%s "%s"\n' % clipboard if clipboard is not None else "#!/bin/sh\nexit 1\n", x)
        write(os.path.join(d, "bin", "paplay"), '#!/bin/sh\necho "paplay $1" >> "%s"\n' % self.log, x)
        # the real tools the script needs, and nothing else on PATH (as in the forced command: no bash there)
        for tool in ("id", "cat", "cut", "sleep", "sed", "head", "tr", "setsid", "base64"):
            real = shutil.which(tool)
            if real:
                os.symlink(real, os.path.join(d, "bin", tool))
        os.makedirs(os.path.join(d, "run"), exist_ok=True)
        write(os.path.join(d, "run", "wayland-1"), "")
        write(os.path.join(d, "run", "wayland-1.lock"), "")

    def run(self, verb):
        d = self.dir
        env = {"HOME": d, "PATH": os.path.join(d, "bin"), "SSH_ORIGINAL_COMMAND": verb,
               "COEL_PHONE_SYSFS": os.path.join(d, "sys"), "COEL_PHONE_PROC": os.path.join(d, "proc"), "COEL_PHONE_SAMPLE": "0",
               "COEL_PHONE_SOUND": "/fake/ring.oga", "XDG_RUNTIME_DIR": os.path.join(d, "run")}
        return subprocess.run([shutil.which("bash"), SCRIPT], capture_output=True, text=True, env=env, timeout=20)

    def logged(self):
        for _ in range(40):
            if os.path.exists(self.log):
                with open(self.log) as f:
                    text = f.read()
                if text:
                    return text
            time.sleep(0.05)
        return ""


class CoelPhoneTest(unittest.TestCase):
    def test_status_is_one_line_of_six_fields(self):
        r = Fake().run("status")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "64|1|0|LUC|0|3600")

    def test_a_battery_that_is_not_charging(self):
        self.assertEqual(Fake(battery=("20", "Discharging")).run("status").stdout.strip().split("|")[:2], ["20", "0"])

    def test_a_full_battery_on_the_charger_counts_as_charging(self):
        self.assertEqual(Fake(battery=("100", "Full")).run("status").stdout.strip().split("|")[:2], ["100", "1"])

    def test_a_machine_without_a_battery_leaves_it_empty(self):
        self.assertEqual(Fake(battery=None).run("status").stdout.strip().split("|")[:2], ["", "0"])

    def test_no_wifi_leaves_the_network_empty(self):
        self.assertEqual(Fake(ssid=None).run("status").stdout.strip().split("|")[3], "")

    def test_a_network_name_cannot_break_the_fields(self):
        self.assertEqual(len(Fake(ssid="a|b").run("status").stdout.strip().split("|")), 6)

    def test_locked_shows_when_the_session_says_so(self):
        self.assertEqual(Fake(locked=True).run("status").stdout.strip().split("|")[4], "1")

    def test_lock_locks_the_session(self):
        fake = Fake()
        r = fake.run("lock")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("loginctl lock-session 3", fake.logged())

    def test_ring_plays_the_sound(self):
        fake = Fake()
        self.assertEqual(fake.run("ring").returncode, 0)
        self.assertIn("paplay /fake/ring.oga", fake.logged())

    def test_clip_gives_the_clipboard_as_base64(self):
        r = Fake(clipboard="hello coel\nline two").run("clip")
        self.assertEqual(base64.b64decode(r.stdout.strip()).decode(), "hello coel\nline two")

    def test_an_empty_clipboard_is_an_empty_line(self):
        self.assertEqual(Fake(clipboard=None).run("clip").stdout.strip(), "")

    def test_anything_else_is_refused(self):
        for verb in ("sh", "rm -rf /", "status; id", ""):
            r = Fake().run(verb) if verb else Fake().run(" ")
            self.assertEqual(r.returncode, 2, verb)
            self.assertIn("unknown request", r.stderr)


if __name__ == "__main__":
    unittest.main()
