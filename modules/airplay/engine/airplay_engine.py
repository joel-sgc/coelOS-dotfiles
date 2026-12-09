#!/usr/bin/env python3
"""Mirror the screen (and audio) to an AirPlay receiver, via doubletake.

doubletake does its own screen capture (xdg-desktop-portal/PipeWire) and AirPlay protocol work; this
wrapper's only job is translating its stdout/stderr log lines into the JSON-status-file contract the
other casting engines (gcast, miracast) already use, so the Quickshell Cast tab can poll one shape
regardless of protocol.

    airplay_engine.py --target 192.168.0.168 [--pin 1234] [--no-audio] [--fps 60]
                      [--resolution 1920x1080] [--target-latency-ms 400]

  output : a JSON status file ($XDG_RUNTIME_DIR/airplay-source.json) and doubletake's own log on stderr

Status states: connecting -> streaming (mode: {width, height}), or connecting -> need-pin (the receiver
has just shown a pairing PIN on screen -- doubletake itself can't be fed the code once past this point, a
second attempt with --pin, i.e. DOUBLETAKE_CODE, completes pairing), or -> error. `ended` on a clean stop.
"""

import argparse
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import time

_castlib = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "castlib")
if os.path.isdir(_castlib):
    sys.path.insert(0, _castlib)
import direct_scanout_guard  # noqa: E402

STREAMING_RE = re.compile(r"screen capture started at (\d+)x(\d+) using")


class Status:
    def __init__(self, path):
        self.path = path
        self.data = {"state": "starting", "error": ""}

    def set(self, **kw):
        self.data.update(kw)
        self.data["updated"] = time.time()
        d = os.path.dirname(self.path) or "."
        os.makedirs(d, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=d, prefix=".status-")
        with os.fdopen(fd, "w") as f:
            json.dump(self.data, f)
        os.chmod(tmp, 0o644)
        os.replace(tmp, self.path)


def main(argv):
    p = argparse.ArgumentParser()
    p.add_argument("--target", required=True, help="AirPlay receiver address")
    p.add_argument("--pin", default=None, help="pairing PIN shown on the receiver (sets DOUBLETAKE_CODE)")
    p.add_argument("--source", choices=["portal", "test"], default="portal",
                   help="portal = the real screen via xdg-desktop-portal, test = doubletake's synthetic pattern")
    p.add_argument("--no-audio", action="store_true")
    p.add_argument("--fps", type=int, default=None)
    p.add_argument("--resolution", default="2256x1504",
                   help="this machine's own native capture aspect (3:2, Framework 13), not the receiver's "
                        "16:9 \"max\" -- doubletake fits an aspect-correct sub-canvas and the receiver does "
                        "its own (correct, black) pillarboxing; requesting the receiver's own aspect instead "
                        "forces doubletake to pad a 3:2 source into a 16:9 canvas itself, which renders those "
                        "bars green on this GPU (see README.md). Keep this in sync with this laptop's actual "
                        "screen aspect ratio, not its exact pixel size, if that ever changes")
    p.add_argument("--target-latency-ms", type=int, default=400,
                   help="joint audio/video playout buffer; doubletake's own mirror default is 250ms, which "
                        "leaves little margin for Wi-Fi jitter -- a bit more buffer trades a bit of extra "
                        "delay for fewer stutters/resyncs, still well under a second")
    p.add_argument("--doubletake-bin", default="doubletake",
                   help="path to the doubletake binary (systemd-run doesn't inherit our caller's PATH/env)")
    p.add_argument("--status", default=os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "airplay-source.json"))
    args = p.parse_args(argv)

    status = Status(args.status)
    status.set(state="connecting", device=args.target)

    # Software encoding (openh264) pegs a full CPU core here and was visibly choppy on real-device
    # testing -- GPU encoding (vaapi) measured ~7% CPU for the same stream and was smooth. The known
    # cost (see README.md) is vapostproc's padding bug: a letterbox/pillarbox border renders green
    # instead of black whenever the captured screen's aspect doesn't match the cast canvas. Smoothness
    # was the explicit priority, so that cosmetic tradeoff is accepted and vaapi is the default here.
    cmd = [args.doubletake_bin, "-target", args.target, "-resolution", args.resolution, "-hwaccel", "vaapi",
           "-target-latency-ms", str(args.target_latency_ms)]
    if args.source == "test":
        cmd.append("-test")
    else:
        cmd.append("-no-cursor")
    if args.no_audio:
        cmd.append("-no-audio")
    if args.fps:
        cmd += ["-fps", str(args.fps)]

    env = dict(os.environ)
    if args.pin:
        env["DOUBLETAKE_CODE"] = args.pin

    # Covers doubletake's own portal screencast session (open for this whole process's life, not
    # just while frames are actively flowing) -- see modules/castlib/direct_scanout_guard.py.
    with direct_scanout_guard.DirectScanoutGuard():
        proc = subprocess.Popen(cmd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True, bufsize=1)

        stopping = {"flag": False}

        def on_term(signum, frame):
            stopping["flag"] = True
            proc.terminate()

        signal.signal(signal.SIGTERM, on_term)
        signal.signal(signal.SIGINT, on_term)

        last_line = ""
        reached = None  # "streaming" | "need-pin" once decided, so a late exit doesn't overwrite it
        for line in proc.stdout:
            line = line.rstrip("\n")
            if not line:
                continue
            last_line = line
            print(line, file=sys.stderr)
            if reached:
                continue
            if "Enter the PIN shown on the receiver" in line:
                reached = "need-pin"
                status.set(state="need-pin", device=args.target)
                proc.terminate()
            else:
                m = STREAMING_RE.search(line)
                if m:
                    reached = "streaming"
                    status.set(state="streaming", device=args.target,
                                mode={"width": int(m.group(1)), "height": int(m.group(2))})

        proc.wait()

    if stopping["flag"]:
        status.set(state="ended", reason="stopped")
        return 0
    if reached == "need-pin":
        return 3
    if reached == "streaming":
        status.set(state="ended", reason="receiver closed the connection" if proc.returncode else "stream ended")
        return 0
    status.set(state="error", error=last_line or ("doubletake exited %d" % proc.returncode))
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
