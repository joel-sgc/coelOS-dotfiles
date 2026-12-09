"""Find AirPlay receivers on the LAN (mDNS service _airplay._tcp) with avahi, and tell which ones
doubletake has already paired with.

`avahi-browse -rpt` prints one parsable line per resolved service:

    =;wlp1s0;IPv4;Roku Express;_airplay._tcp;local;X0260069N898.local;192.168.0.168;7000;"deviceid=F5:28:88:CC:03:E5" "model=3960X" "manufacturer=Roku" ...

Unlike Cast's TXT record, AirPlay's has no friendly-name key -- the name is the service instance
itself (field 4, "Roku Express" above). TXT keys of interest: deviceid (the receiver's MAC, also
the key doubletake's credentials file uses), model, manufacturer.
"""

import asyncio
import json
import os
import re
import shutil

SERVICE = "_airplay._tcp"


def unescape(s):
    """avahi-browse -p escapes bytes as \\DDD in every field, not just TXT (e.g. a space in a service name)."""
    return re.sub(r"\\(\d{3})", lambda m: chr(int(m.group(1))), s or "")


def parse_txt(raw):
    """'"deviceid=a" "model=b"' -> {'deviceid': 'a', 'model': 'b'}."""
    out = {}
    for item in re.findall(r'"((?:[^"\\]|\\.)*)"', raw or ""):
        item = unescape(item)
        k, _, v = item.partition("=")
        out[k] = v
    return out


def parse_browse(text):
    """Parse `avahi-browse -rpt _airplay._tcp` output into a de-duplicated list of devices."""
    devices = {}
    for line in text.splitlines():
        f = line.split(";")
        if len(f) < 9 or f[0] != "=" or f[4] != SERVICE:
            continue
        proto, name, host, addr, port = f[2], unescape(f[3]), f[6], f[7], f[8]
        txt = parse_txt(";".join(f[9:]))
        key = txt.get("deviceid") or name
        dev = devices.setdefault(key, {
            "deviceid": txt.get("deviceid", ""), "name": name, "model": txt.get("model", ""),
            "manufacturer": txt.get("manufacturer", ""), "host": host, "port": int(port or 7000),
            "addresses": [], "txt": txt})
        if addr and addr not in dev["addresses"]:
            (dev["addresses"].insert(0, addr) if proto == "IPv4" else dev["addresses"].append(addr))
    return sorted(devices.values(), key=lambda d: d["name"].lower())


async def browse(timeout=4.0, avahi_browse=None):
    """Browse live for `timeout` seconds (avahi-browse -t only dumps its cache, which is empty on a fresh network
    -- the same lesson as coel-cast-scan), then read the resolved list."""
    exe = avahi_browse or shutil.which("avahi-browse") or "avahi-browse"
    try:
        live = await asyncio.create_subprocess_exec(exe, "-rp", SERVICE, stdout=asyncio.subprocess.PIPE,
                                                    stderr=asyncio.subprocess.DEVNULL)
    except FileNotFoundError:
        raise RuntimeError("avahi-browse not found (enable services.avahi)")
    out = b""
    loop = asyncio.get_running_loop()
    deadline = loop.time() + timeout
    while True:                                  # keep what arrived: cancelling a single read() would drop it
        remaining = deadline - loop.time()
        if remaining <= 0:
            break
        try:
            chunk = await asyncio.wait_for(live.stdout.read(4096), remaining)
        except asyncio.TimeoutError:
            break
        if not chunk:
            break
        out += chunk
    if live.returncode is None:
        live.terminate()
        try:
            await asyncio.wait_for(live.wait(), 2)
        except asyncio.TimeoutError:
            live.kill()
    final = await asyncio.create_subprocess_exec(exe, "-rpt", SERVICE, stdout=asyncio.subprocess.PIPE,
                                                 stderr=asyncio.subprocess.DEVNULL)
    cached = (await final.communicate())[0]
    return parse_browse((out + b"\n" + cached).decode(errors="replace"))


def find(devices, query):
    """Pick a device by (part of) its name, model, deviceid, host or address. Raises ValueError unless exactly one matches."""
    q = query.lower()
    exact = [d for d in devices if q in (d["name"].lower(), d["deviceid"].lower(), d["host"].lower()) or q in d["addresses"]]
    if len(exact) == 1:
        return exact[0]
    part = [d for d in devices if q in d["name"].lower() or q in d["model"].lower()]
    if len(part) == 1:
        return part[0]
    if not part and not exact:
        raise ValueError("no AirPlay receiver matches %r" % query)
    raise ValueError("%r matches %d devices: %s" % (query, len(part or exact), ", ".join(d["name"] for d in (part or exact))))


def credentials_path():
    return os.environ.get("DOUBLETAKE_CREDS") or os.path.expanduser("~/.config/doubletake/credentials.json")


def paired(deviceid, path=None):
    """Whether doubletake already holds pairing credentials for this receiver (file cred-backend only)."""
    if not deviceid:
        return False
    try:
        with open(path or credentials_path()) as f:
            creds = json.load(f)
    except (OSError, ValueError):
        return False
    return deviceid in creds
