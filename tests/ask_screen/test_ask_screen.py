"""scripts/coel-ask-screen.sh against stand-in grim, claude, wl-copy, hyprctl and quickshell."""
import os
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts", "coel-ask-screen.sh")

STUBS = {
    "grim": '[[ -n "${GRIM_FAIL:-}" ]] && exit 1; echo "grim $*" >>"$LOG"; : >"${@: -1}"',
    "claude": '[[ -n "${CLAUDE_FAIL:-}" ]] && exit 1; [[ -n "${CLAUDE_HANG:-}" ]] && { echo $$ >"$CLAUDE_HANG"; exec sleep 30; }; printf "B\\nsecond line\\n"',
    "wl-copy": 'cat >"$LOG.clip"',
    "hyprctl": 'echo "640, 480"',
    # Drops `ipc -p PATH call assistant`, logs the rest one call per line.
    # For `regionLC` (every region pick, not just low-contrast ones -- see
    # Panel.qml), also answers like the picker: $PICK into the named file.
    "quickshell": 'shift 5; printf "bar %s" "$*" | tr "\\n" "|" >>"$LOG"; echo >>"$LOG"; '
                  '[[ $1 == regionLC && -z "${PICK_HANG:-}" ]] && printf %s "${PICK-10,20 300x200}" >"$3"; true',
}


class AskScreen(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = tmp.name
        self.log = os.path.join(self.dir, "log")
        for name, body in STUBS.items():
            path = os.path.join(self.dir, name)
            with open(path, "w") as f:
                f.write(f"#!{shutil.which('bash')}\n{body}\n")
            os.chmod(path, 0o755)
        self.env = dict(os.environ, PATH=self.dir + os.pathsep + os.environ["PATH"], LOG=self.log,
                        XDG_RUNTIME_DIR=self.dir, COEL_ASK_PROXY="")

    def command(self, *args):
        return ["bash", "-euo", "pipefail", SCRIPT, *args]

    def run_script(self, *args, **env):
        subprocess.run(self.command(*args), env=dict(self.env, **env), check=True, timeout=20)
        if not os.path.exists(self.log):
            return []
        with open(self.log) as f:
            return [line.rstrip() for line in f.read().splitlines()]

    def test_full_screen(self):
        log = self.run_script()
        self.assertEqual(log[0], "bar working")
        self.assertNotIn("-g", log[1])
        self.assertEqual(log[2:], ["bar done -- B"])
        with open(self.log + ".clip") as f:
            self.assertEqual(f.read(), "B\nsecond line\n")

    def failing_run(self, **env):
        done = subprocess.run(self.command(), env=dict(self.env, **env), timeout=20)
        with open(self.log) as f:
            return done.returncode, f.read()

    def test_screenshot_failure_is_reported(self):
        code, log = self.failing_run(GRIM_FAIL="1")
        self.assertEqual(code, 1)
        self.assertIn("bar fail screenshot failed", log)

    def test_claude_failure_is_reported_and_leaves_nothing_behind(self):
        code, log = self.failing_run(CLAUDE_FAIL="1")
        self.assertEqual(code, 1)
        self.assertIn("bar fail claude failed", log)
        self.assertFalse(os.path.exists(self.log + ".clip"))
        for name in ("pid", "screen.png"):
            self.assertFalse(os.path.exists(os.path.join(self.dir, "coel-ask-screen", name)), name)

    def test_unreachable_proxy_still_answers(self):
        log = self.run_script(COEL_ASK_PROXY="http://127.0.0.1:1")
        self.assertEqual(log[-1], "bar done -- B")

    def test_region(self):
        log = self.run_script("region")
        self.assertTrue(log[0].startswith("bar regionLC -- "), log)
        self.assertEqual(log[1], "bar working")
        self.assertIn("grim -g 10,20 300x200 ", log[2])
        self.assertEqual(log[3:], ["bar done -- B"])

    def test_color_reaches_picker_and_tooltip(self):
        log = self.run_script("region", "tooltip", "color=green")
        self.assertTrue(log[0].endswith("/selection green"), log)
        self.assertEqual(log[-1], "bar tooltip -- B|second line 640 480 green")

    def test_low_contrast_only_shows_the_tooltip(self):
        # color=low_contrast mutes every other bar status (working/region/done/
        # fail) via bar()'s own guard -- only the tooltip still reaches the bar.
        # The regionLC picker call itself isn't through bar(), so it still shows.
        log = self.run_script("region", "tooltip", "color=low_contrast")
        self.assertTrue(log[0].startswith("bar regionLC -- "), log)
        self.assertIn("grim -g 10,20 300x200 ", log[1])
        self.assertEqual(log[2:], ["bar tooltip -- B|second line 640 480 low_contrast"])

    def test_low_contrast_mutes_the_failure_status(self):
        done = subprocess.run(self.command("color=low_contrast"), env=dict(self.env, CLAUDE_FAIL="1"), timeout=20)
        self.assertEqual(done.returncode, 1)
        with open(self.log) as f:
            self.assertNotIn("bar fail", f.read())

    def test_region_cancelled_does_nothing(self):
        log = self.run_script("region", PICK="")
        self.assertEqual(log[1:], ["bar clear"])

    def test_second_press_while_picking_cancels(self):
        first = subprocess.Popen(self.command("region"), env=dict(self.env, PICK_HANG="1"))
        self.addCleanup(first.kill)
        deadline = time.time() + 10
        while not os.path.exists(self.log):
            self.assertLess(time.time(), deadline, "picker never opened")
            time.sleep(0.05)
        log = self.run_script("region")
        first.wait(timeout=10)
        self.assertEqual(log[1:], ["bar clear"])

    def test_tooltip_gets_whole_answer_and_pointer(self):
        log = self.run_script("tooltip")
        self.assertEqual(log[2:], ["bar done -- B", "bar tooltip -- B|second line 640 480 purple"])

    def test_second_press_cancels_without_reporting_failure(self):
        started = os.path.join(self.dir, "claude.pid")
        first = subprocess.Popen(self.command(), env=dict(self.env, CLAUDE_HANG=started))
        self.addCleanup(first.kill)
        deadline = time.time() + 10
        while not (os.path.exists(started) and os.path.getsize(started)):
            self.assertLess(time.time(), deadline, "claude never started")
            time.sleep(0.05)
        log = self.run_script()
        first.wait(timeout=10)
        self.assertEqual(first.returncode, -signal.SIGTERM)
        self.assertEqual(log[-1], "bar clear")
        self.assertFalse([line for line in log if line.startswith(("bar fail", "bar done"))], log)
        with open(started) as f:
            claude = int(f.read())
        time.sleep(0.2)
        self.assertRaises(ProcessLookupError, os.kill, claude, 0)


if __name__ == "__main__":
    unittest.main()
