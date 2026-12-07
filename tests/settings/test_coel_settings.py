"""Tests for home/settings/coel_settings.py:  python3 tests/run.py settings"""
import os
import subprocess
import sys
import tempfile
import tomllib
import unittest

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "home", "settings")   # the code under test
sys.path.insert(0, HERE)
import coel_settings as cs  # noqa: E402

SAMPLE = '''# top comment
[display]
scale = 1.0   # keep me

# monitors below
[monitors.default]
mode = "preferred"

[monitors."desc:A B"]
position = "0x0"

[config.input]
# kb_layout = "us"

[config.input.touchpad]
natural_scroll = true
'''


def edit(fn, text=SAMPLE):
    d = cs.Doc(text)
    fn(d)
    out = d.text()
    tomllib.loads(out)  # must always stay valid TOML
    return out


class DocTests(unittest.TestCase):
    def test_replace_keeps_comment(self):
        out = edit(lambda d: d.set(["display", "scale"], 1.25))
        self.assertIn("scale = 1.25  # keep me", out)
        self.assertEqual(tomllib.loads(out)["display"]["scale"], 1.25)

    def test_other_comments_survive(self):
        out = edit(lambda d: d.set(["display", "scale"], 2))
        self.assertIn("# top comment", out)
        self.assertIn("# monitors below", out)
        self.assertIn('# kb_layout = "us"', out)

    def test_add_key_to_existing_table(self):
        out = edit(lambda d: d.set(["monitors", "default", "scale"], 1.5))
        self.assertEqual(tomllib.loads(out)["monitors"]["default"], {"mode": "preferred", "scale": 1.5})

    def test_add_key_lands_in_right_table(self):
        out = edit(lambda d: d.set(["config", "input", "touchpad", "tap_to_click"], True))
        t = tomllib.loads(out)
        self.assertTrue(t["config"]["input"]["touchpad"]["tap_to_click"])
        self.assertNotIn("tap_to_click", t["config"]["input"])

    def test_new_table_with_quoted_name(self):
        out = edit(lambda d: d.set(["monitors", "desc:X.Y 1", "mode"], "1920x1080@60.000"))
        self.assertEqual(tomllib.loads(out)["monitors"]["desc:X.Y 1"]["mode"], "1920x1080@60.000")

    def test_array_and_string_values(self):
        out = edit(lambda d: d.set(["config", "general", "gaps_out"], [8, 12, 12, 12]))
        self.assertEqual(tomllib.loads(out)["config"]["general"]["gaps_out"], [8, 12, 12, 12])

    def test_unset(self):
        out = edit(lambda d: self.assertTrue(d.unset(["monitors", "default", "mode"])))
        self.assertNotIn("mode", tomllib.loads(out)["monitors"]["default"])

    def test_unset_missing(self):
        self.assertFalse(cs.Doc(SAMPLE).unset(["nope", "x"]))

    def test_root_key(self):
        out = edit(lambda d: d.set(["top"], 1))
        self.assertEqual(tomllib.loads(out)["top"], 1)

    def test_empty_file(self):
        out = edit(lambda d: d.set(["a", "b"], "c"), "")
        self.assertEqual(tomllib.loads(out), {"a": {"b": "c"}})

    def test_replace_value_with_hash_in_string(self):
        out = edit(lambda d: d.set(["a", "k"], "new"), 'a = 1\n[a]\nk = "x # y"  # c\n'.replace("a = 1\n", ""))
        self.assertIn('k = "new"  # c', out)

    def test_split_path(self):
        self.assertEqual(cs.split_path('monitors."desc:A.B C".scale'), ["monitors", "desc:A.B C", "scale"])

    def test_cli_value_inference(self):
        self.assertEqual(cs.parse_cli_value("1.25"), 1.25)
        self.assertEqual(cs.parse_cli_value("true"), True)
        self.assertEqual(cs.parse_cli_value("[1, 2]"), [1, 2])
        self.assertEqual(cs.parse_cli_value("hello"), "hello")
        self.assertEqual(cs.parse_cli_value("1920x1080@60"), "1920x1080@60")


class IdleTests(unittest.TestCase):
    def test_defaults(self):
        secs, w = cs.idle_resolve({})
        self.assertEqual(secs, {"lock": 600, "screen_off": 900, "suspend": 1200})
        self.assertEqual(w, [])

    def test_custom_and_fractional(self):
        secs, _ = cs.idle_resolve({"idle": {"lock_minutes": 2, "screen_off_minutes": 0.5, "suspend_minutes": 0}})
        self.assertEqual(secs, {"lock": 120, "screen_off": 30, "suspend": None})

    def test_false_disables_step(self):
        secs, _ = cs.idle_resolve({"idle": {"suspend_minutes": False}})
        self.assertIsNone(secs["suspend"])

    def test_master_switch(self):
        secs, _ = cs.idle_resolve({"idle": {"enabled": False}})
        self.assertEqual(secs, {"lock": None, "screen_off": None, "suspend": None})

    def test_bad_values_fall_back_to_default_not_to_no_lock(self):
        secs, w = cs.idle_resolve({"idle": {"lock_minutes": "soon", "screen_off_minutes": -5}})
        self.assertEqual(secs["lock"], 600)
        self.assertEqual(secs["screen_off"], 900)
        self.assertEqual(len(w), 2)

    def test_render(self):
        out = cs.render_hypridle({"lock": 120, "screen_off": None, "suspend": 1200}, "LOCK", "SUSP", "ON", "OFF", "UNLOCKED")
        self.assertIn("on_unlock_cmd = UNLOCKED", out)
        self.assertIn("lock_cmd = LOCK", out)
        self.assertIn("before_sleep_cmd = LOCK", out)
        self.assertIn("after_sleep_cmd = ON", out)
        self.assertEqual(out.count("listener {"), 2)
        self.assertIn("timeout = 120\n    on-timeout = LOCK", out)
        self.assertNotIn("OFF", out)
        self.assertIn("timeout = 1200\n    on-timeout = SUSP", out)


class MimeTests(unittest.TestCase):
    def test_a_plain_table_becomes_a_list(self):
        found, warns = cs.mime_resolve({"mime": {"image/png": "imv-dir.desktop", "video/mp4": ["vlc.desktop", "mpv.desktop"]}})
        self.assertEqual((found, warns), ({"image/png": ["imv-dir.desktop"], "video/mp4": ["vlc.desktop", "mpv.desktop"]}, []))

    def test_nothing_that_could_confuse_the_file_gets_through(self):
        bad = {"image/png\n[Added Associations]": "a.desktop", "text/plain": "a.desktop;b.desktop", "text/html": "evil\n.desktop",
               "A/B": "a.desktop", "no-slash": "a.desktop", "text/x-c": 5, "audio/mpeg": [], "video/webm": ["ok.desktop", "../x"]}
        found, warns = cs.mime_resolve({"mime": bad})
        self.assertEqual(found, {})
        self.assertEqual(len(warns), len(bad))

    def test_not_a_table_means_nothing(self):
        self.assertEqual(cs.mime_resolve({"mime": "image/png"}), ({}, []))
        self.assertEqual(cs.mime_resolve({}), ({}, []))

    def test_the_file_other_programs_read(self):
        text = cs.render_mimeapps({"video/mp4": ["vlc.desktop"], "image/png": ["a.desktop", "b.desktop"]})
        self.assertEqual(text.splitlines()[1:], ["[Default Applications]", "image/png=a.desktop;b.desktop;", "video/mp4=vlc.desktop;"])
        self.assertTrue(text.startswith(cs.MIME_HEADER))

    def test_the_file_name_follows_the_desktop(self):
        with tempfile.TemporaryDirectory() as d:
            old = dict(os.environ)
            try:
                os.environ.update(XDG_CONFIG_HOME=d, XDG_CURRENT_DESKTOP="Hyprland")
                self.assertEqual(cs.mimeapps_path(), os.path.join(d, "hyprland-mimeapps.list"))
                os.environ["XDG_CURRENT_DESKTOP"] = "sway:wlroots"
                self.assertEqual(cs.mimeapps_path(), os.path.join(d, "sway-mimeapps.list"))
                del os.environ["XDG_CURRENT_DESKTOP"]
                self.assertEqual(cs.mimeapps_path(), os.path.join(d, "hyprland-mimeapps.list"))
            finally:
                os.environ.clear()
                os.environ.update(old)

    def apply_with(self, toml, existing=None):
        with tempfile.TemporaryDirectory() as d:
            settings, target = os.path.join(d, "settings.toml"), os.path.join(d, "out", "hyprland-mimeapps.list")
            open(settings, "w").write(toml)
            if existing is not None:
                os.makedirs(os.path.dirname(target))
                open(target, "w").write(existing)
            old = dict(os.environ)
            os.environ["COEL_SETTINGS"] = settings
            try:
                cs.apply_mimeapps(target)
            finally:
                os.environ.clear()
                os.environ.update(old)
            return open(target).read() if os.path.exists(target) else None

    def test_saving_writes_the_file(self):
        out = self.apply_with('[mime]\n"image/png" = "vlc.desktop"\n')
        self.assertIn("image/png=vlc.desktop;", out)

    def test_nothing_in_the_table_means_no_file(self):
        self.assertIsNone(self.apply_with("[mime]\n# nothing\n"))

    def test_taking_the_last_entry_away_removes_our_file(self):
        self.assertIsNone(self.apply_with("[display]\nscale = 1\n", existing=cs.render_mimeapps({"a/b": ["c.desktop"]})))

    def test_a_file_that_is_not_ours_is_left_alone(self):
        theirs = "[Default Applications]\ntext/plain=micro.desktop\n"
        self.assertEqual(self.apply_with('[mime]\n"image/png" = "vlc.desktop"\n', existing=theirs), theirs)
        self.assertEqual(self.apply_with("[display]\nscale = 1\n", existing=theirs), theirs)

    def test_an_unreadable_settings_file_keeps_the_last_good_result(self):
        good = cs.render_mimeapps({"image/png": ["vlc.desktop"]})
        self.assertEqual(self.apply_with("[mime\nbroken", existing=good), good)

    def test_set_from_the_command_line_writes_a_quoted_key(self):
        out = edit(lambda d: d.set(["mime", "image/svg+xml"], "imv-dir.desktop"), "[display]\nscale = 1\n")
        self.assertEqual(tomllib.loads(out)["mime"], {"image/svg+xml": "imv-dir.desktop"})
        self.assertEqual(cs.split_path('mime."image/svg+xml"'), ["mime", "image/svg+xml"])


class CliTests(unittest.TestCase):
    def run_cli(self, *args):
        with tempfile.TemporaryDirectory() as d:
            f = os.path.join(d, "settings.toml")
            open(f, "w").write(SAMPLE)
            env = dict(os.environ, COEL_SETTINGS=f)
            r = subprocess.run([sys.executable, os.path.join(HERE, "coel_settings.py"), *args, "--no-apply"],
                               env=env, capture_output=True, text=True)
            return r, open(f).read()

    def test_set_get_roundtrip(self):
        r, text = self.run_cli("set", "display.scale", "1.5")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(tomllib.loads(text)["display"]["scale"], 1.5)

    def test_unset_missing_fails(self):
        r, _ = self.run_cli("unset", "nope.x")
        self.assertEqual(r.returncode, 1)

    def test_monitor_entry_shapes(self):
        base = {"name": "DP-1", "description": "Dell X 1", "width": 1920, "height": 1080,
                "refreshRate": 60.0, "x": 168, "y": -1080, "scale": 1.0, "transform": 0,
                "disabled": False, "mirrorOf": "none"}
        self.assertEqual(cs.monitor_entry(base), {"mode": "1920x1080@60.000", "scale": 1.0, "position": "168x-1080"})
        self.assertEqual(cs.monitor_entry(dict(base, disabled=True)), {"disabled": True})
        self.assertEqual(cs.monitor_entry(dict(base, transform=1))["transform"], 1)
        self.assertEqual(cs.monitor_key(base), "desc:Dell X 1")
        self.assertEqual(cs.monitor_key(dict(base, description="")), "DP-1")


class LayerTests(unittest.TestCase):
    """The shared file with a host file layered over it."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.shared = os.path.join(tmp.name, "settings.toml")
        self.host = os.path.join(tmp.name, "host.toml")
        with open(self.shared, "w") as f:
            f.write(SAMPLE)
        with open(self.host, "w") as f:
            f.write('[monitors."desc:A B"]\nscale = 2\n\n[idle]\nlock_minutes = 1\n')
        self.env = dict(os.environ, COEL_SETTINGS=self.shared, COEL_HOST_SETTINGS=self.host)

    def cli(self, *args, script="home/settings/coel_settings.py"):
        path = os.path.join(HERE, "..", "..", script)
        return subprocess.run([sys.executable, path, *args], env=self.env, capture_output=True, text=True)

    def read(self, path):
        with open(path, "rb") as f:
            return tomllib.load(f)

    def test_reads_merge_key_by_key(self):
        self.assertEqual(self.cli("get", 'monitors."desc:A B".scale').stdout.strip(), "2")
        self.assertEqual(self.cli("get", 'monitors."desc:A B".position').stdout.strip(), '"0x0"')

    def test_monitors_and_display_are_written_to_the_host(self):
        before = self.read(self.shared)
        for key in ("monitors.default.scale", "display.scale"):
            self.assertEqual(self.cli("set", key, "1.5", "--no-apply").returncode, 0)
        self.assertEqual(self.read(self.shared), before)
        self.assertEqual(self.read(self.host)["display"]["scale"], 1.5)

    def test_other_keys_go_where_they_are_defined(self):
        self.cli("set", "idle.lock_minutes", "3", "--no-apply")
        self.cli("set", "config.input.kb_layout", "de", "--no-apply")
        self.assertEqual(self.read(self.host)["idle"]["lock_minutes"], 3)
        self.assertEqual(self.read(self.shared)["config"]["input"]["kb_layout"], "de")

    def test_unset_removes_the_winning_value(self):
        self.assertEqual(self.cli("unset", 'monitors."desc:A B".scale', "--no-apply").returncode, 0)
        self.assertNotIn("scale", self.read(self.host)["monitors"]["desc:A B"])

    def test_broken_host_file_leaves_the_shared_one_working(self):
        with open(self.host, "w") as f:
            f.write("nonsense =\n")
        self.assertEqual(self.cli("get", "display.scale").stdout.strip(), "1.0")
        self.assertEqual(self.cli("validate").returncode, 1)

    def test_shell_table_reader_merges_too(self):
        r = self.cli("idle", script="home/quickshell/scripts/settings-table.py")
        self.assertEqual(r.stdout.strip(), '{"lock_minutes": 1}')


if __name__ == "__main__":
    unittest.main()
