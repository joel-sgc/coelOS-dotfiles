"""Dragging files around coel Files, for real: the actual window on a headless Wayland compositor (Sway),
a virtual mouse that moves a few pixels at a time as a hand does, and then what is on disk.

(An X11 test that jumped the pointer in big steps once passed while no file could be dragged at all: the
selection box has a smaller drag threshold than a file, and won every real drag.)

Needs sway, quickshell, wtype, PyGObject, pywayland and the wlr protocol files; skipped without them."""

import glob
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
WIDTH, HEIGHT = 1200, 800

# The list view at that size: rows are 30 px, the first centred on y 99; x 295 is on a name.
NAME_X, ROW0, ROW = 295, 99, 30
BLANK_X = 800
UP_BUTTON = (105, 23)


def find_xml(pattern, env):
    found = sorted(glob.glob(env, recursive=True)) if env else []
    return (found or sorted(glob.glob(pattern)) or [""])[-1]


def protocols(into):
    """Python bindings for the virtual pointer protocol, generated into `into`."""
    from pywayland.scanner import Protocol

    wayland = find_xml("/nix/store/*wayland-scanner*/share/wayland/wayland.xml", os.environ.get("COEL_TEST_WAYLAND_XML"))
    pointer = find_xml("/nix/store/*wlr-protocols*/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml",
                       os.environ.get("COEL_TEST_POINTER_XML"))
    if not wayland or not pointer:
        raise unittest.SkipTest("no wayland protocol files")
    parsed = [Protocol.parse_file(wayland), Protocol.parse_file(pointer)]
    imports = {i.name: p.name for p in parsed for i in p.interface}
    package = Path(into) / "coel_proto"
    package.mkdir()
    (package / "__init__.py").write_text("")
    for protocol in parsed:
        protocol.output(str(package), imports)


class Mouse:
    def __init__(self):
        from pywayland.client import Display
        from coel_proto.wayland import WlSeat
        from coel_proto.wlr_virtual_pointer_unstable_v1 import ZwlrVirtualPointerManagerV1

        self.display = Display()
        self.display.connect()
        found = {}
        registry = self.display.get_registry()

        def on_global(reg, name, interface, version):
            if interface == "zwlr_virtual_pointer_manager_v1":
                found["manager"] = reg.bind(name, ZwlrVirtualPointerManagerV1, 1)
            elif interface == "wl_seat":
                found["seat"] = reg.bind(name, WlSeat, 1)

        registry.dispatcher["global"] = on_global
        self.display.roundtrip()
        self.pointer = found["manager"].create_virtual_pointer(found["seat"])
        self.display.roundtrip()
        self.at = (0, 0)

    def send(self):
        self.pointer.frame()
        self.display.roundtrip()
        time.sleep(0.1)

    def now(self):
        return int(time.monotonic() * 1000) & 0xFFFFFFFF

    def move(self, x, y):
        self.pointer.motion_absolute(self.now(), x, y, WIDTH, HEIGHT)
        self.at = (x, y)
        self.send()

    def glide(self, x, y, steps=8):
        x0, y0 = self.at
        for i in range(1, steps + 1):
            self.move(x0 + (x - x0) * i // steps, y0 + (y - y0) * i // steps)

    def button(self, pressed):
        self.pointer.button(self.now(), 0x110, 1 if pressed else 0)
        self.send()

    def double_click(self, x, y):
        self.move(x, y)
        for _ in range(2):
            self.button(True)
            self.button(False)

    def drag(self, start, end):
        self.move(*start)
        time.sleep(0.3)
        self.button(True)
        time.sleep(0.2)
        self.glide(*end)
        time.sleep(0.3)
        self.button(False)


def row(n):
    return ROW0 + ROW * n


class Dragging(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        missing = [t for t in ("sway", "quickshell", "wtype") if not shutil.which(t)]
        if missing:
            raise unittest.SkipTest("needs " + ", ".join(missing))
        try:
            import pywayland  # noqa: F401
            import gi  # noqa: F401
        except ImportError as e:
            raise unittest.SkipTest(str(e))
        cls.tmp = tempfile.mkdtemp(prefix="coel-drag-", dir="/tmp")  # short: socket paths are limited
        cls.addClassCleanup(shutil.rmtree, cls.tmp, True)
        protocols(cls.tmp)
        sys.path.insert(0, cls.tmp)
        runtime = os.path.join(cls.tmp, "run")
        os.mkdir(runtime, 0o700)
        config = os.path.join(cls.tmp, "sway.conf")
        Path(config).write_text(f"output HEADLESS-1 resolution {WIDTH}x{HEIGHT} position 0 0\n"
                                "default_border none\ndefault_floating_border none\n")
        env = {k: v for k, v in os.environ.items() if k not in ("WAYLAND_DISPLAY", "DISPLAY", "SWAYSOCK", "HYPRLAND_INSTANCE_SIGNATURE")}
        env.update(XDG_RUNTIME_DIR=runtime, WLR_BACKENDS="headless", WLR_LIBINPUT_NO_DEVICES="1", WLR_RENDERER="pixman")
        cls.log = open(os.path.join(cls.tmp, "sway.log"), "w")
        cls.addClassCleanup(cls.log.close)
        sway = subprocess.Popen(["sway", "-c", config], env=env, stdout=cls.log, stderr=subprocess.STDOUT)
        cls.addClassCleanup(cls.stop, sway)
        sockets = []
        for _ in range(100):
            sockets = [s for s in glob.glob(os.path.join(runtime, "wayland-*")) if not s.endswith(".lock")]
            if sockets:
                break
            time.sleep(0.1)
        if not sockets:
            raise unittest.SkipTest("the headless compositor didn't start")
        cls.env = {**env, "WAYLAND_DISPLAY": os.path.basename(sockets[0]), "QT_QPA_PLATFORM": "wayland",
                   "QT_QUICK_BACKEND": "software"}   # no GPU needed (the build sandbox has none)
        saved = {k: os.environ.get(k) for k in ("XDG_RUNTIME_DIR", "WAYLAND_DISPLAY")}
        os.environ.update(XDG_RUNTIME_DIR=runtime, WAYLAND_DISPLAY=cls.env["WAYLAND_DISPLAY"])
        try:
            cls.mouse = Mouse()
        finally:
            for key, value in saved.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value
        cls.helper = os.path.join(cls.tmp, "helper")
        Path(cls.helper).write_text(f"#!/bin/sh\nexec {sys.executable} {REPO}/modules/files/coel_files.py\n")
        os.chmod(cls.helper, 0o755)

    @staticmethod
    def stop(process):
        process.terminate()
        try:
            process.wait(5)
        except subprocess.TimeoutExpired:
            process.kill()

    def setUp(self):
        home = Path(tempfile.mkdtemp(dir=self.tmp))
        self.work = home / "work"
        (self.work / "folder").mkdir(parents=True)
        (self.work / "other").mkdir()
        for name in "abcd":
            (self.work / f"{name}.txt").write_text(name)
        # rows: 0 folder, 1 other, 2 a.txt, 3 b.txt, 4 c.txt, 5 d.txt
        env = {**self.env, "HOME": str(home), "COEL_FILES_DIR": str(self.work), "COEL_FILES_HELPER": self.helper,
               **{f"XDG_{n}_HOME": str(home / n.lower()) for n in ("STATE", "CONFIG", "CACHE", "DATA")}}
        self.qs_log = home / "qs.log"
        with open(self.qs_log, "w") as log:
            window = subprocess.Popen(["quickshell", "-p", str(REPO / "home/quickshell/files-shell.qml")], env=env, stdout=log, stderr=subprocess.STDOUT)
        self.addCleanup(self.stop, window)
        self.mouse.move(600, 600)
        for _ in range(150):
            if "Configuration Loaded" in self.qs_log.read_text():
                break
            time.sleep(0.1)
        time.sleep(6)  # listed and drawn (headroom under heavy parallel load)

    def names(self, folder=""):
        return sorted(os.listdir(self.work / folder))

    def becomes(self, folder, expected):
        deadline = time.time() + 12
        while time.time() < deadline and self.names(folder) != sorted(expected):
            time.sleep(0.1)
        self.assertEqual(self.names(folder), sorted(expected), self.qs_log.read_text()[-1500:])

    def test_a_file_dragged_by_its_name_goes_into_the_folder(self):
        self.mouse.drag((NAME_X, row(2)), (NAME_X, row(0)))
        self.becomes("folder", ["a.txt"])
        self.becomes("", ["b.txt", "c.txt", "d.txt", "folder", "other"])

    def test_one_drag_after_another_and_a_folder_too(self):
        self.mouse.drag((NAME_X, row(2)), (NAME_X, row(0)))      # a.txt -> folder
        self.becomes("folder", ["a.txt"])
        time.sleep(1)
        self.mouse.drag((NAME_X, row(1)), (NAME_X, row(0)))      # other -> folder
        self.becomes("folder", ["a.txt", "other"])

    def test_a_box_from_empty_space_selects_and_the_selection_drags_together(self):
        self.mouse.drag((BLANK_X, 450), (BLANK_X - 60, row(3)))  # up over b, c, d
        time.sleep(0.5)
        self.assertEqual(self.names("folder"), [])               # a box moves nothing
        self.mouse.drag((NAME_X, row(4)), (NAME_X, row(0)))
        self.becomes("folder", ["b.txt", "c.txt", "d.txt"])

    def test_ctrl_held_copies(self):
        held = subprocess.Popen(["wtype", "-M", "ctrl", "-s", "4000", "-m", "ctrl"], env=self.env)
        self.addCleanup(held.wait)
        time.sleep(0.4)
        self.mouse.drag((NAME_X, row(2)), (NAME_X, row(0)))
        self.becomes("folder", ["a.txt"])
        self.assertIn("a.txt", self.names())

    def test_holding_over_a_folder_opens_it_and_the_drop_lands_inside(self):
        (self.work / "folder" / "inside.txt").write_text("x")
        time.sleep(1)
        self.mouse.move(NAME_X, row(3))
        self.mouse.button(True)
        self.mouse.glide(NAME_X, row(0))
        time.sleep(1.7)                                          # it opens
        self.mouse.glide(600, 450)
        time.sleep(0.4)
        self.mouse.button(False)
        self.becomes("folder", ["b.txt", "inside.txt"])

    def test_dropping_on_the_up_button_moves_it_up_a_level(self):
        (self.work / "folder" / "deep.txt").write_text("x")
        time.sleep(1)
        self.mouse.double_click(NAME_X, row(0))                  # into "folder"
        time.sleep(1.5)
        self.mouse.drag((NAME_X, row(0)), UP_BUTTON)
        self.becomes("folder", [])
        self.assertIn("deep.txt", self.names())

    def test_a_folder_dropped_on_itself_or_back_where_it_was_does_nothing(self):
        before = self.names()
        self.mouse.drag((NAME_X, row(0)), (NAME_X + 90, row(0)))
        time.sleep(0.5)
        self.mouse.drag((NAME_X, row(2)), (500, 450))
        time.sleep(1.5)
        self.assertEqual((self.names(), self.names("folder")), (before, []))


if __name__ == "__main__":
    unittest.main()
