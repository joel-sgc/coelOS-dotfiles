#!/usr/bin/env python3
"""coel-airplay: mirror the screen to AirPlay receivers (stdlib only, except mDNS discovery's avahi call).

coel-airplay scan [seconds] [--json]        list AirPlay receivers on the network
coel-airplay cast <name|address> [--pin XXXX] [--source portal|test] [--no-audio] [--fps 30|60]
                                             start casting (the engine runs as a transient user service)
coel-airplay stop                           stop casting
coel-airplay status                         what the engine is doing
coel-airplay logs                           follow the engine's log
"""

import asyncio
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ENGINE_DIR = os.environ.get("AIRPLAY_ENGINE_DIR", os.path.join(HERE, "..", "engine"))
sys.path.insert(0, ENGINE_DIR)
import discover  # noqa: E402

ENGINE = os.environ.get("AIRPLAY_ENGINE", os.path.join(ENGINE_DIR, "airplay_engine.py"))
DOUBLETAKE_BIN = os.environ.get("AIRPLAY_DOUBLETAKE", "doubletake")
SYSTEMD_RUN = os.environ.get("AIRPLAY_SYSTEMD_RUN", "systemd-run")
SYSTEMCTL = os.environ.get("AIRPLAY_SYSTEMCTL", "systemctl")
JOURNALCTL = os.environ.get("AIRPLAY_JOURNALCTL", "journalctl")
UNIT = "airplay-source"
STATUS = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "airplay-source.json")
NEED_PIN = 3


def status():
    try:
        with open(STATUS) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def stop_engine():
    subprocess.run([SYSTEMCTL, "--user", "stop", UNIT], stderr=subprocess.DEVNULL)
    subprocess.run([SYSTEMCTL, "--user", "reset-failed", UNIT], stderr=subprocess.DEVNULL)


def scan(argv):
    as_json = "--json" in argv                     # for front ends (the Quickshell cast tab): always valid JSON, exit 0
    argv = [a for a in argv if a != "--json"]
    seconds = float(argv[0]) if argv else 4.0
    devices = asyncio.run(discover.browse(seconds))
    if as_json:
        print(json.dumps([{"name": d["name"], "model": d["model"], "manufacturer": d["manufacturer"],
                           "address": (d["addresses"] or [d["host"]])[0], "port": d["port"],
                           "deviceid": d["deviceid"], "paired": discover.paired(d["deviceid"])}
                          for d in devices]))
        return 0
    if not devices:
        print("no AirPlay receivers found (guest/campus Wi-Fi often isolates clients and blocks mDNS)")
        return 1
    for d in devices:
        print("%-28s %-22s %s:%d  %s" % (d["name"], d["model"], (d["addresses"] or [d["host"]])[0], d["port"],
                                         "(paired)" if discover.paired(d["deviceid"]) else ""))
    return 0


def resolve(query):
    """Literal address is used as is; anything else is looked up by name."""
    if re.fullmatch(r"\d{1,3}(?:\.\d{1,3}){3}", query):
        return {"name": query, "addresses": [query], "deviceid": ""}
    return discover.find(asyncio.run(discover.browse(4.0)), query)


def cast(argv):
    if not argv:
        sys.exit("usage: coel-airplay cast <name|address> [--pin XXXX] [--source portal|test] [--no-audio] [--fps 30|60]")
    extra = list(argv[1:])
    foreground = "--foreground" in extra
    if foreground:
        extra.remove("--foreground")
    try:
        dev = resolve(argv[0])
    except ValueError as e:
        sys.exit(str(e))
    host = dev["addresses"][0] if dev.get("addresses") else dev["host"]
    cmd = [ENGINE, "--target", host, "--doubletake-bin", DOUBLETAKE_BIN] + extra
    if foreground:                                  # become the engine: signals (Ctrl-C, SIGTERM) reach it directly
        argv = [sys.executable] + cmd if ENGINE.endswith(".py") else cmd
        os.execv(argv[0], argv)
    print("casting to %s (%s)" % (dev["name"], host))
    stop_engine()
    try:
        os.unlink(STATUS)                       # a previous run's status must not be mistaken for this one's
    except OSError:
        pass
    # Software H.264 encoding is CPU-bound; a background build/compile/whatever stealing cycles from
    # under it is a real cause of the "sometimes smooth, sometimes choppy" pattern, not just Wi-Fi.
    # CPUWeight (cgroup-relative, no special privilege needed) gives the cast session a 3x share.
    r = subprocess.run([SYSTEMD_RUN, "--user", "--collect", "--quiet", "-p", "CPUWeight=300", "--unit", UNIT] + cmd)
    if r.returncode:
        sys.exit("could not start the engine")
    shown = None
    end = time.time() + 60
    while time.time() < end:
        st = status()
        state = st.get("state")
        if state != shown and state:
            shown = state
            note = {"connecting": "connecting and pairing with the receiver"}.get(state)
            if note:
                print(note)
        if state == "streaming":
            print("casting (stop with: coel-airplay stop)")
            return 0
        if state == "need-pin":
            print("the receiver is showing a pairing PIN -- rerun with --pin <code>")
            return NEED_PIN
        if state == "error":
            stop_engine()
            sys.exit(st.get("error") or "the engine failed")
        if state == "ended":
            sys.exit("the engine ended: %s" % st.get("reason", ""))
        time.sleep(0.5)
    stop_engine()
    sys.exit("timed out waiting for the receiver (state: %s)" % shown)


def main(argv):
    cmd = argv[0] if argv else "status"
    if cmd == "scan":
        return scan(argv[1:])
    if cmd == "cast":
        return cast(argv[1:])
    if cmd == "stop":
        stop_engine()
        print("stopped")
    elif cmd == "status":
        st = status()
        print(json.dumps(st, indent=2) if st else "not running")
    elif cmd == "logs":
        subprocess.run([JOURNALCTL, "--user", "-u", UNIT, "-f", "-n", "50"])
    else:
        print(__doc__)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]) or 0)
