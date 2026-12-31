"""What hosts/coelos/apps/bitwarden.nix counts on from the packaged Bitwarden app, checked on the real app in a throwaway
home, on a private D-Bus and a virtual X display. Worth a run after `nix flake update`.

Not covered: the unlock itself, which needs an account, a finger and the polkit agent.

Run (needs the app, Xvfb, xwininfo, dbus-daemon and dbus-fast):
  python3 tests/run.py bitwarden
"""

import asyncio
import json
import os
import re
import shutil
import signal
import subprocess
import tempfile
import time
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

from dbus_fast.aio import MessageBus
from dbus_fast.constants import PropertyAccess
from dbus_fast.service import ServiceInterface, dbus_property, method

APP = shutil.which("bitwarden")
EXTENSION = "{446900e4-71c2-419f-a6a7-df9c091e268b}"  # home/zen-browser.nix


class Watcher(ServiceInterface):
    """The panel's half of the system tray."""

    def __init__(self):
        super().__init__("org.kde.StatusNotifierWatcher")
        self.items = []

    @method()
    def RegisterStatusNotifierItem(self, service: "s"):
        self.items.append(service)

    @method()
    def RegisterStatusNotifierHost(self, service: "s"):
        pass

    @dbus_property(access=PropertyAccess.READ)
    def RegisteredStatusNotifierItems(self) -> "as":
        return self.items

    @dbus_property(access=PropertyAccess.READ)
    def IsStatusNotifierHostRegistered(self) -> "b":
        return True

    @dbus_property(access=PropertyAccess.READ)
    def ProtocolVersion(self) -> "i":
        return 0


async def until(condition, seconds):
    end = time.monotonic() + seconds
    while not condition() and time.monotonic() < end:
        await asyncio.sleep(0.2)
    return condition()


@unittest.skipUnless(APP, "bitwarden is not installed")
class BitwardenDesktop(unittest.TestCase):
    """One run of the app; the tests look at what was seen during it."""

    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp(prefix="coel-bitwarden-test-")
        cls.addClassCleanup(shutil.rmtree, cls.tmp, ignore_errors=True)
        cls.home = Path(cls.tmp, "home")
        (cls.home / ".mozilla").mkdir(parents=True)

        conf = Path(cls.tmp, "bus.conf")
        conf.write_text(f"""<busconfig><type>session</type><listen>unix:path={cls.tmp}/bus</listen><auth>EXTERNAL</auth>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>""")
        cls.bus = cls.start(["dbus-daemon", f"--config-file={conf}", "--nofork", "--print-address=1"]).stdout.readline().strip()
        display = cls.start(["Xvfb", "-displayfd", "1", "-screen", "0", "1280x800x24", "-nolisten", "tcp"]).stdout.readline().strip()

        cls.env = {
            "HOME": str(cls.home),
            # Not the real name: the app looks the home folder up by it and
            # would open sockets in the real one's browser folders.
            "USER": "no-such-user",
            "PATH": os.environ["PATH"],
            "DISPLAY": ":" + display,
            "XDG_RUNTIME_DIR": cls.tmp,
            "DBUS_SESSION_BUS_ADDRESS": cls.bus,
            "DBUS_SYSTEM_BUS_ADDRESS": cls.bus,
            **{k: os.environ[k] for k in ("FONTCONFIG_FILE",) if k in os.environ},
        }
        asyncio.run(cls.scenario())

    @classmethod
    def start(cls, command, **options):
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                   start_new_session=True, **options)

        def stop():
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait()
            process.stdout.close()

        cls.addClassCleanup(stop)
        return process

    @classmethod
    async def scenario(cls):
        # The panel first: the unit waits for it, since the app gets no icon otherwise.
        panel, tray = await cls.panel()
        # --no-sandbox: Chromium's own sandbox can't start inside Nix's.
        log = open(Path(cls.tmp, "app.log"), "w")
        cls.addClassCleanup(log.close)
        app = subprocess.Popen([APP, "--autostart", "--no-sandbox"], env=cls.env, stdout=log, stderr=log, start_new_session=True)
        cls.addClassCleanup(app.wait)
        cls.addClassCleanup(lambda: app.poll() is None and os.killpg(app.pid, signal.SIGKILL))

        # Opened last, after the window and the tray icon.
        cls.bridge = await until((cls.home / ".cache/com.bitwarden.desktop/s.bw").exists, 45)
        cls.icons = tray.items
        cls.windows_at_start = cls.windows()

        panel.disconnect()
        panel, tray = await cls.panel()
        await until(lambda: tray.items, 10)
        cls.icons_after_restart = tray.items
        panel.disconnect()

        subprocess.run([APP, "--no-sandbox"], env=cls.env, stdout=log, stderr=log, timeout=30)
        await until(cls.windows, 10)
        cls.windows_after_second_launch = cls.windows()

    @classmethod
    async def panel(cls):
        """A panel starts; the icons it gets end up in the watcher's items."""
        bus = await MessageBus(bus_address=cls.bus).connect()
        watcher = Watcher()
        bus.export("/StatusNotifierWatcher", watcher)
        await bus.request_name("org.kde.StatusNotifierWatcher")
        return bus, watcher

    @classmethod
    def windows(cls):
        """Titles of the windows on the screen."""
        def xwininfo(*args):
            return subprocess.run(["xwininfo", *args], env=cls.env, capture_output=True, text=True).stdout

        named = re.findall(r'^\s+(0x[0-9a-f]+) "(.+?)":', xwininfo("-root", "-tree"), re.M)
        return [title for window, title in named if "IsViewable" in xwininfo("-id", window)]

    def test_package_ships_the_polkit_policy(self):
        policy = Path(os.path.realpath(APP)).parent.parent / "share/polkit-1/actions/com.bitwarden.Bitwarden.policy"
        self.assertEqual([a.get("id") for a in ET.parse(policy).iter("action")], ["com.bitwarden.Bitwarden.unlock"])

    def test_zen_can_reach_the_app(self):
        self.assertTrue(self.bridge, "the app never opened its socket")
        manifest = json.loads((self.home / ".mozilla/native-messaging-hosts/com.8bit.bitwarden.json").read_text())
        self.assertEqual(manifest["allowed_extensions"], [EXTENSION])
        self.assertTrue(os.access(manifest["path"], os.X_OK), manifest["path"])

    def test_starts_hidden(self):
        self.assertEqual(self.windows_at_start, [])

    def test_opening_it_again_shows_the_window(self):
        self.assertTrue(self.windows_after_second_launch)

    def test_tray_icon(self):
        self.assertTrue(self.icons)

    def test_tray_icon_after_a_panel_restart(self):
        self.assertTrue(self.icons_after_restart)

    def test_own_autostart_entry_has_the_name_our_unit_overrides(self):
        # bitwarden.desktop -> app-bitwarden@autostart.service
        self.assertEqual([p.name for p in (self.home / ".config/autostart").iterdir()], ["bitwarden.desktop"])


if __name__ == "__main__":
    unittest.main()
