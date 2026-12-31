"""modules/bitwarden-unlock against the real thing: the installed Zen and Bitwarden extension, in a throwaway profile and
home. The extension's own code asks for a made-up key, so this shows whether the installed version still speaks our
protocol. Run it when the extension updated and unlocking broke, or after bumping bwphone. Polkit and the TPM are stand-ins.

Needs the network: the extension only uses this protocol once Bitwarden's server told it to (biometrics-sdk-ipc).

  python3 tests/run.py bitwarden-unlock-zen
"""

import base64
import glob
import json
import os
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

ID = "{446900e4-71c2-419f-a6a7-df9c091e268b}"
USER = "6e5f3b2a-0c1d-4e8f-9a7b-112233445566"
KEY = base64.b64encode(bytes(range(64))).decode()
REPO = Path(__file__).resolve().parents[2]
ZEN = shutil.which("zen")
XPI = glob.glob(os.path.expanduser(f"~/.config/zen/*/extensions/{glob.escape(ID)}.xpi"))


class Marionette:
    """Firefox's remote control protocol, the few commands needed."""

    def __init__(self, port):
        end = time.monotonic() + 40
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", port), 60)
                self.recv()
                break
            except (OSError, EOFError):
                if time.monotonic() > end:
                    raise
                time.sleep(0.3)
        self.n = 0
        self("WebDriver:NewSession")
        self("WebDriver:SetTimeouts", script=40000)

    def recv(self):
        size = b""
        while not size.endswith(b":"):
            c = self.sock.recv(1)
            if not c:
                raise EOFError
            size += c
        data = b""
        while len(data) < int(size[:-1]):
            data += self.sock.recv(int(size[:-1]) - len(data))
        return json.loads(data)

    def __call__(self, command, **args):
        self.n += 1
        data = json.dumps([0, self.n, command, args]).encode()
        self.sock.sendall(str(len(data)).encode() + b":" + data)
        _, _, error, result = self.recv()
        if error:
            raise RuntimeError(error["message"])
        return result

    def js(self, context, body, *args):
        self("Marionette:SetContext", value=context)
        script = "const done = arguments[arguments.length-1]; (async (...args) => {" + body + "})(...arguments).then(v => done({v}), e => done({e: String(e) + ' ' + e?.stack}));"
        out = self("WebDriver:ExecuteAsyncScript", script=script, args=list(args))["value"]
        if "e" in out:
            raise RuntimeError(out["e"])
        return out.get("v")


@unittest.skipUnless(ZEN and XPI, "Zen with the Bitwarden extension is not installed")
class RealExtension(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = Path(tempfile.mkdtemp(prefix="cbu-zen-"))
        cls.procs = []
        cls.addClassCleanup(cls.stop)
        package = os.environ.get("COEL_TEST_PACKAGE") or subprocess.run(
            ["nix", "build", "--no-link", "--print-out-paths", f"path:{REPO}#checks.x86_64-linux.bitwarden-unlock"],
            check=True, capture_output=True, text=True).stdout.strip()
        exe = f"{package}/bin/coel-bitwarden-unlock"
        for name, body in (("pkcheck", 'echo "$@" >> "$(dirname "$0")/asked"; test -e "$(dirname "$0")/approve"'),
                           ("creds", 'if [ "$1" = decrypt ]; then cat "$3"; else cat > "$6"; fi')):
            (cls.tmp / name).write_text(f"#!/bin/sh\n{body}\n")
            (cls.tmp / name).chmod(0o755)
        store = ["--store", cls.tmp / "store", "--systemd-creds", cls.tmp / "creds"]
        subprocess.run([exe, "enroll", USER, *store], input=KEY, text=True, check=True)
        cls.start([exe, "daemon", *store, "--pkcheck", cls.tmp / "pkcheck", "--socket", cls.tmp / "sock"], None)

        hosts = cls.tmp / "home/.mozilla/native-messaging-hosts"
        extensions = cls.tmp / "profile/extensions"
        for d in (hosts, extensions, cls.tmp / "run"):
            d.mkdir(parents=True, mode=0o700)
        (hosts / "com.8bit.bitwarden.json").write_text(json.dumps(
            {"name": "com.8bit.bitwarden", "description": "test", "path": exe, "type": "stdio", "allowed_extensions": [ID]}))
        shutil.copy(XPI[0], extensions / f"{ID}.xpi")
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        (cls.tmp / "profile/user.js").write_text(f'user_pref("marionette.port", {port});\n')
        cls.start([ZEN, "--headless", "--no-remote", "--profile", cls.tmp / "profile", "--marionette", "--remote-allow-system-access"], {
            "PATH": os.environ["PATH"], "HOME": str(cls.tmp / "home"), "XDG_RUNTIME_DIR": str(cls.tmp / "run"),
            "TMPDIR": str(cls.tmp / "run"), "LANG": "C.UTF-8", "MOZ_REMOTE_ALLOW_SYSTEM_ACCESS": "1",
            "DBUS_SESSION_BUS_ADDRESS": "disabled:", "COEL_BITWARDEN_UNLOCK_SOCKET": str(cls.tmp / "sock")})
        cls.zen = Marionette(port)
        cls.version, host = cls.zen.js("chrome", """
          const {AddonManager} = ChromeUtils.importESModule("resource://gre/modules/AddonManager.sys.mjs");
          const {ExtensionPermissions} = ChromeUtils.importESModule("resource://gre/modules/ExtensionPermissions.sys.mjs");
          const ready = async () => { for (let i = 0; i < 60; i++) {
            const a = await AddonManager.getAddonByID(args[0]); const p = WebExtensionPolicy.getByID(args[0]);
            if (a?.isActive && p?.extension) return [a, p]; await new Promise(r => setTimeout(r, 300)); } throw "extension did not start"; };
          let [a, p] = await ready();
          await ExtensionPermissions.add(args[0], {permissions: ["nativeMessaging"], origins: [], data_collection: []}, p.extension);
          await a.reload(); [a, p] = await ready();
          return [a.version, p.mozExtensionHostname];""", ID)
        cls.zen("Marionette:SetContext", value="content")
        cls.zen("WebDriver:Navigate", url=f"moz-extension://{host}/popup/index.html")

    @classmethod
    def start(cls, cmd, env):
        cls.procs.append(subprocess.Popen([str(c) for c in cmd], env=env, start_new_session=True,
                                          stdout=subprocess.DEVNULL, stderr=open(cls.tmp / "log", "a")))

    @classmethod
    def stop(cls):
        for p in cls.procs:
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.killpg(p.pid, sig)
                except ProcessLookupError:
                    break
                try:
                    p.wait(5)
                except subprocess.TimeoutExpired:
                    pass
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def biometrics(self, body, *args):
        """Runs `body` with `bio`, the biometrics service of the extension's background page."""
        return self.zen.js("content", """
          const page = window.wrappedJSObject ?? window;
          let bio; for (let i = 0; i < 60 && !bio; i++) {
            const background = await page.browser.runtime.getBackgroundPage();
            bio = background?.bitwardenMain?.ossMain?.biometricsService; if (!bio) await new Promise(r => setTimeout(r, 300)); }
          if (!bio) throw "no biometrics service in the background page";
          """ + body, *args)

    def test_the_extension_gets_the_key_after_approval_only(self):
        status = "return await bio.getBiometricsStatusForUser(args[0]);"
        end = time.monotonic() + 40  # it connects, and reads its server's flags, at its own pace
        while (got := self.biometrics(status, USER)) != 0 and time.monotonic() < end:
            time.sleep(1)
        self.assertEqual(got, 0, f"extension {self.version}: BiometricsStatus.Available is 0; log: " + (self.tmp / "log").read_text()[-600:])
        self.assertNotEqual(self.biometrics(status, USER.replace("6", "7")), 0, "an account we have no key for")

        # What the unlock button calls, minus its last step (opening the vault). It checks the key against the account and
        # drops ours, a made-up one, so that check is stood in for; what it was given is what arrived.
        unlock = """
          const keys = bio.keyService(); keys.validateUserKey = () => Promise.resolve(true);
          const k = await bio.unlockWithDesktop(args[0]); return k ? (k.keyB64 ?? k.toBase64()) : null;"""
        self.assertIsNone(self.biometrics(unlock, USER))
        self.assertIn("bitwarden-unlock.unlock", (self.tmp / "asked").read_text())

        (self.tmp / "approve").touch()
        self.assertEqual(self.biometrics(unlock, USER), KEY)


if __name__ == "__main__":
    unittest.main()
