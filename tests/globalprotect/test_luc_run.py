"""modules/globalprotect/openconnect-luc-run.sh runs as root on a file any program of the user can write, started without
a prompt: nothing in that file may run or become an option of root's openconnect."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "modules/globalprotect/openconnect-luc-run.sh"
GOOD = {
    "COOKIE": "authcookie=ab12&portal=x%20y&user=it'\\''s me&computer=c",
    "HOST": "10.1.2.3",
    "CONNECT_URL": "https://gw.example.edu:443/ssl-vpn?a=b",
    "FINGERPRINT": "pin-sha256:Ab+/9=",
    "RESOLVE": "gw.example.edu:10.1.2.3",
}


class LucRun(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        for name, body in {"ip": "", "openconnect": 'printf "%s\\n" "$@" > args; cat > cookie'}.items():
            (self.dir / name).write_text(f"#!/bin/sh\ncd '{self.dir}'\n{body}\n")
            (self.dir / name).chmod(0o755)

    def run_with(self, session):
        """Exit code; the arguments openconnect got, or None if it never ran."""
        (self.dir / "session").write_text(session)
        env = {**os.environ, "PATH": f"{self.dir}:{os.environ['PATH']}", "GP_SESSION_FILE": str(self.dir / "session"), "HIP_WRAPPER": "/hip"}
        code = subprocess.run(["bash", "-euo", "pipefail", SCRIPT, "1000"], env=env, cwd=self.dir, capture_output=True).returncode
        args = self.dir / "args"
        return code, args.read_text().splitlines() if args.exists() else None

    def session(self, **changes):
        return "".join(f"{k}='{v}'\n" for k, v in {**GOOD, **changes}.items() if v is not None)

    def test_a_real_session(self):
        code, args = self.run_with(self.session())
        self.assertEqual(code, 0)
        self.assertEqual(args[-3:], ["--servercert=pin-sha256:Ab+/9=", "--resolve=gw.example.edu:10.1.2.3", GOOD["CONNECT_URL"]])
        self.assertEqual((self.dir / "cookie").read_text(), "authcookie=ab12&portal=x%20y&user=it's me&computer=c\n")
        self.assertFalse((self.dir / "session").exists(), "single use")

    def test_host_alone_is_enough(self):
        code, args = self.run_with(self.session(CONNECT_URL=None, FINGERPRINT=None, RESOLVE=None))
        self.assertEqual((code, args[-1]), (0, "10.1.2.3"))

    def test_nothing_in_the_file_runs(self):
        for evil in ["touch ran\n", "$(touch ran)\n", "COOKIE=x; touch ran\n", "HOST='$(touch ran)'\n", "COOKIE='a'; touch ran; X='b'\n",
                     "PATH='.'\nHIP_WRAPPER='/tmp/x'\n"]:
            _, args = self.run_with(self.session() + evil)
            self.assertFalse((self.dir / "ran").exists(), evil)
            self.assertIn("--csd-wrapper=/hip", args or ["--csd-wrapper=/hip"])

    def test_no_options_through_the_address(self):
        for key in ("CONNECT_URL", "HOST"):
            for value in ("--script=/tmp/x", "-s/tmp/x", "a b", "file:///etc/shadow", "http://gw.example.edu"):
                self.assertEqual(self.run_with(self.session(**{key: value})), (1, None), (key, value))

    def test_incomplete(self):
        for session in ("", self.session(COOKIE=None), self.session(CONNECT_URL=None, HOST=None)):
            code, args = self.run_with(session)
            self.assertNotEqual(code, 0)
            self.assertIsNone(args)


if __name__ == "__main__":
    unittest.main()
