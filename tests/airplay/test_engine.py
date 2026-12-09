"""airplay_engine.py's doubletake-log-line -> status-file state machine, against canned doubletake output
(captured from real runs against a Roku Express this session) instead of the real binary or a receiver."""

import json
import os
import subprocess
import sys
import tempfile
import textwrap
import unittest

ENGINE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..",
                      "modules", "airplay", "engine", "airplay_engine.py")

STREAMING_SCRIPT = textwrap.dedent('''\
    #!/bin/sh
    echo "connected to: Roku Express (model: 3960X, initialVolume: unavailable, volumeControlType: 1)"
    echo "using saved credentials (file)"
    echo "pairing complete"
    echo "screen capture started at 1920x1080 using h264"
    sleep 0.1
    echo "shutting down..."
''')

NEED_PIN_SCRIPT = textwrap.dedent('''\
    #!/bin/sh
    echo "connected to: Roku Express (model: 3960X, initialVolume: unavailable, volumeControlType: 1)"
    printf "Enter the PIN shown on the receiver: "
    sleep 0.1
    echo "pairing credential cannot be empty"
''')

ERROR_SCRIPT = textwrap.dedent('''\
    #!/bin/sh
    echo "connected to: Roku Express"
    echo "mirror setup failed: prepare 1920x1080 video capture: no decodable startup sequence" >&2
    exit 1
''')


def run_engine(script, extra_args=(), timeout=10):
    with tempfile.TemporaryDirectory() as d:
        fake = os.path.join(d, "fake-doubletake.sh")
        with open(fake, "w") as f:
            f.write(script)
        os.chmod(fake, 0o755)
        status_path = os.path.join(d, "airplay-source.json")
        r = subprocess.run([sys.executable, ENGINE, "--target", "192.168.0.168",
                            "--doubletake-bin", fake, "--status", status_path] + list(extra_args),
                           timeout=timeout, capture_output=True, text=True)
        try:
            with open(status_path) as f:
                status = json.load(f)
        except OSError:
            status = None
        return r.returncode, status


class EngineStateTests(unittest.TestCase):
    def test_streaming_then_ended(self):
        code, status = run_engine(STREAMING_SCRIPT)
        self.assertEqual(code, 0)
        self.assertEqual(status["state"], "ended")
        self.assertEqual(status["mode"], {"width": 1920, "height": 1080})

    def test_need_pin(self):
        code, status = run_engine(NEED_PIN_SCRIPT)
        self.assertEqual(code, 3)
        self.assertEqual(status["state"], "need-pin")

    def test_error_surfaces_last_line(self):
        code, status = run_engine(ERROR_SCRIPT)
        self.assertEqual(code, 1)
        self.assertEqual(status["state"], "error")
        self.assertIn("no decodable startup sequence", status["error"])

    def test_test_source_passes_the_test_flag(self):
        # a script that echoes its own argv first, so we can confirm -test made it through to doubletake
        script = "#!/bin/sh\necho \"$@\"\necho \"screen capture started at 1280x720 using h264\"\nsleep 0.1\n"
        with tempfile.TemporaryDirectory() as d:
            fake = os.path.join(d, "fake-doubletake.sh")
            with open(fake, "w") as f:
                f.write(script)
            os.chmod(fake, 0o755)
            status_path = os.path.join(d, "airplay-source.json")
            r = subprocess.run([sys.executable, ENGINE, "--target", "192.168.0.168", "--doubletake-bin", fake,
                                "--status", status_path, "--source", "test"], timeout=10, capture_output=True, text=True)
            with open(status_path) as f:
                status = json.load(f)
        self.assertIn("-test", r.stderr)
        self.assertNotIn("-no-cursor", r.stderr)
        self.assertEqual(status["mode"], {"width": 1280, "height": 720})


if __name__ == "__main__":
    unittest.main()
