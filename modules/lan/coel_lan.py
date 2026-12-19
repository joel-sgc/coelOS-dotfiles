#!/usr/bin/env python3
"""coel-lan: the network map's side (home/quickshell/lan/, services/NetScan.qml).

  coel-lan helper     JSON lines on stdin (requests) and stdout (events); see handle()
  coel-lan scan       one scan, printed as a table

The scan is arp-scan through a capability wrapper (modules/lan/default.nix):
raw sockets without root. Names you give devices are kept in
~/.config/coel/lan.json, what the last scan found in ~/.cache/coel/lan/, both
per network (keyed by the gateway's MAC, so a renamed SSID is still the same
place)."""
import concurrent.futures
import ipaddress
import json
import os
import re
import socket
import subprocess
import sys
import threading
import time

ARP_SCAN = os.environ.get("COEL_ARP_SCAN", "arp-scan")
CONFIG = os.environ.get("COEL_LAN_CONFIG") or os.path.expanduser("~/.config/coel/lan.json")
CACHE = os.environ.get("COEL_LAN_CACHE") or os.path.expanduser("~/.cache/coel/lan")
FORMAT = "${ip}\\t${mac}\\t${vendor}\\t${rtt}\\n"


# ---- pure pieces (tests/lan) ----

def parse_scan(text):
    """arp-scan --plain --rtt --format=FORMAT -> [{ip, mac, vendor, ping}], by address."""
    seen = {}
    for line in text.splitlines():
        f = line.split("\t")
        if len(f) < 2 or not re.fullmatch(r"\d+\.\d+\.\d+\.\d+", f[0]):
            continue
        vendor = f[2].strip() if len(f) > 2 else ""
        if vendor.startswith("(Unknown"):
            vendor = ""
        try:
            ping = float(f[3]) if len(f) > 3 else 0.0
        except ValueError:
            ping = 0.0
        seen.setdefault(f[1].lower(), {"ip": f[0], "mac": f[1].lower(), "vendor": vendor, "ping": round(ping, 1)})
    return sorted(seen.values(), key=lambda h: ipaddress.ip_address(h["ip"]))


def randomised(mac):
    """A locally administered address: a phone hiding behind a per-network MAC."""
    try:
        return bool(int(mac[:2], 16) & 2)
    except ValueError:
        return False


def short(ip, prefix):
    """The part of an address that differs inside its network: .77, or .3.77 on a /16."""
    parts = ip.split(".")
    return "." + ".".join(parts[max(1, min(4, prefix // 8)):])


def net_key(gateway_mac, name):
    return re.sub(r"[^a-z0-9]+", "-", (gateway_mac or name or "unknown").lower()).strip("-")


def merge(old, found, me_mac, now, first_scan):
    """The cached hosts of a network and what a scan found -> the new cache.
    Everything found is up now; the rest stays, remembered as gone."""
    hosts = {m: dict(h, up=False) for m, h in old.items()}
    for f in found:
        h = hosts.get(f["mac"], {})
        hosts[f["mac"]] = {**h, **f, "up": True, "last": now, "first": h.get("first", now),
                           "fresh": bool(h.get("fresh")) or (not first_scan and "first" not in h)}
    for m, h in hosts.items():
        if m == me_mac:
            h["up"] = True
    return hosts


def magic_packet(mac):
    raw = bytes.fromhex(mac.replace(":", ""))
    return b"\xff" * 6 + raw * 16


# ---- the machine ----

def run(argv, timeout=10):
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def jrun(argv):
    try:
        return json.loads(run(argv) or "[]")
    except ValueError:
        return []


def network():
    """The connected network, or None."""
    route = (jrun(["ip", "-j", "-4", "route", "show", "default"]) or [None])[0]
    if not route:
        return None
    dev, gw = route.get("dev"), route.get("gateway")
    addr = next((a for i in jrun(["ip", "-j", "-4", "addr", "show", "dev", dev]) for a in i.get("addr_info", [])), None)
    if not addr:
        return None
    link = (jrun(["ip", "-j", "link", "show", "dev", dev]) or [{}])[0]
    iface = ipaddress.ip_interface(f"{addr['local']}/{addr['prefixlen']}")
    neigh = {n.get("dst"): n.get("lladdr") for n in jrun(["ip", "-j", "-4", "neigh", "show", "dev", dev])}
    name = run(["nmcli", "-g", "GENERAL.CONNECTION", "device", "show", dev]).strip() or dev
    gwmac = neigh.get(gw)
    return {"iface": dev, "cidr": str(iface.network), "prefix": iface.network.prefixlen, "ip": addr["local"],
            "mac": (link.get("address") or "").lower(), "gw": gw, "gwmac": gwmac, "name": name,
            "key": net_key(gwmac, name), "hostname": socket.gethostname(),
            "known": [{"ip": ip, "mac": mac, "vendor": ""} for ip, mac in sorted(neigh.items()) if mac]}


def read_json(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)


def resolve(ip):
    """(name, source) for an address, or None: mDNS first, then reverse DNS."""
    out = run(["avahi-resolve-address", ip], timeout=2).split()
    if len(out) >= 2 and out[1] and out[1] != ip:
        return re.sub(r"\.local\.?$", "", out[1]), "mdns"
    try:
        socket.setdefaulttimeout(1.5)
        name = socket.gethostbyaddr(ip)[0]
        if name and name != ip:
            return name.split(".")[0], "dns"
    except (OSError, UnicodeError):
        pass
    finally:
        socket.setdefaulttimeout(None)
    return None


class Helper:
    def __init__(self, out=sys.stdout):
        self.out, self.lock, self.busy = out, threading.Lock(), threading.Event()
        self.net = None

    def emit(self, **ev):
        with self.lock:
            self.out.write(json.dumps(ev) + "\n")
            self.out.flush()

    # -- state on disk --
    def cache_path(self):
        return os.path.join(CACHE, self.net["key"] + ".json")

    def cached(self):
        return read_json(self.cache_path(), {"scans": 0, "hosts": {}})

    def config(self):
        return read_json(CONFIG, {"labels": {}, "trusted": []})

    def trusted(self):
        return self.net["key"] in self.config().get("trusted", [])

    def rows(self, hosts):
        """The list the shell draws: cache + your names + this computer."""
        n = self.net
        labels = self.config().get("labels", {}).get(n["key"], {})
        me = {"mac": n["mac"], "ip": n["ip"], "vendor": "", "ping": 0, "first": 0, "up": True, "you": True, "name": n["hostname"], "src": "you"}
        out = []
        for mac, h in {**hosts, n["mac"]: {**hosts.get(n["mac"], {}), **me}}.items():
            label = labels.get(mac, "")
            out.append({"mac": mac, "ip": h["ip"], "short": short(h["ip"], n["prefix"]), "vendor": h.get("vendor", ""),
                        "ping": h.get("ping", 0), "first": h.get("first", 0), "last": h.get("last", 0),
                        "up": bool(h.get("up")), "you": mac == n["mac"], "gw": h["ip"] == n["gw"], "priv": randomised(mac),
                        "label": label, "name": h.get("name", ""), "src": "yours" if label else h.get("src", ""),
                        "wol": bool(h.get("wol")), "new": bool(h.get("fresh")) and not label})
        return sorted(out, key=lambda r: ipaddress.ip_address(r["ip"]))

    # -- requests --
    def hello(self):
        self.net = network()
        if not self.net:
            return self.emit(ev="net", state="offline")
        n = self.net
        cache = self.cached()
        self.emit(ev="net", state="home" if self.trusted() else "public", name=n["name"], iface=n["iface"], cidr=n["cidr"],
                  gw=n["gw"], known=n["known"], size=2 ** (32 - n["prefix"]) - 2, scanned=cache.get("last", 0), scans=cache.get("scans", 0))
        self.emit(ev="hosts", hosts=self.rows(cache["hosts"]))

    def scan(self, once=False):
        if not self.net or self.busy.is_set():
            return
        if not self.trusted() and not once:
            return self.emit(ev="scanfail", reason="not yours")
        self.busy.set()
        threading.Thread(target=self._scan, args=(once and not self.trusted(),), daemon=True).start()

    def _scan(self, forget):
        n = self.net
        try:
            self.emit(ev="scanning", total=2 ** (32 - n["prefix"]) - 2)
            p = subprocess.run([ARP_SCAN, "-I", n["iface"], "--localnet", "--plain", "--rtt", "--format=" + FORMAT],
                               capture_output=True, text=True, timeout=60)
            found = parse_scan(p.stdout)
            if p.returncode and not found:
                return self.emit(ev="scanfail", reason=(p.stderr.strip().splitlines() or ["arp-scan failed"])[-1])
            cache = {"scans": 0, "hosts": {}} if forget else self.cached()
            now = int(time.time())
            cache["hosts"] = merge(cache["hosts"], found, n["mac"], now, cache["scans"] == 0)
            cache["scans"] += 1
            cache["last"] = now
            if not forget:
                write_json(self.cache_path(), cache)
            self.emit(ev="hosts", hosts=self.rows(cache["hosts"]), done=True, scanned=now)
            self.names(cache, forget)
        except (OSError, subprocess.SubprocessError) as e:
            self.emit(ev="scanfail", reason=str(e))
        finally:
            self.busy.clear()

    def names(self, cache, forget):
        todo = [h for h in cache["hosts"].values() if h.get("up") and not h.get("name") and h["mac"] != self.net["mac"]]
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for h, r in zip(todo, pool.map(lambda h: resolve(h["ip"]), todo)):
                if r:
                    h["name"], h["src"] = r
                    self.emit(ev="name", mac=h["mac"], name=r[0], src=r[1])
        if todo and not forget:
            write_json(self.cache_path(), cache)

    def label(self, mac, name):
        cfg = self.config()
        labels = cfg.setdefault("labels", {}).setdefault(self.net["key"], {})
        if name.strip():
            labels[mac] = name.strip()[:24]
        else:
            labels.pop(mac, None)
        write_json(CONFIG, cfg)
        self.emit(ev="label", mac=mac, label=labels.get(mac, ""))

    def forget(self, mac):
        cache = self.cached()
        cache["hosts"].pop(mac, None)
        write_json(self.cache_path(), cache)
        self.label(mac, "")
        self.emit(ev="forgot", mac=mac)

    def trust(self):
        cfg = self.config()
        cfg.setdefault("trusted", []).append(self.net["key"])
        write_json(CONFIG, cfg)
        self.emit(ev="trusted")
        self.emit(ev="net", state="home", name=self.net["name"], iface=self.net["iface"], cidr=self.net["cidr"], gw=self.net["gw"],
                  known=self.net["known"], size=2 ** (32 - self.net["prefix"]) - 2, scanned=self.cached().get("last", 0), scans=self.cached().get("scans", 0))
        self.emit(ev="hosts", hosts=self.rows(self.cached()["hosts"]))
        self.scan()

    def wake(self, mac, ip):
        threading.Thread(target=self._wake, args=(mac, ip), daemon=True).start()

    def _wake(self, mac, ip):
        self.emit(ev="waking", mac=mac)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, self.net["iface"].encode())
            s.sendto(magic_packet(mac), ("255.255.255.255", 9))
        start = time.time()
        while time.time() - start < 120:
            time.sleep(2)
            if subprocess.run(["ping", "-c", "1", "-W", "1", ip], capture_output=True).returncode == 0:
                cache = self.cached()
                h = cache["hosts"].get(mac)
                if h:
                    h.update(up=True, wol=True, last=int(time.time()))
                    write_json(self.cache_path(), cache)
                return self.emit(ev="woke", mac=mac, seconds=round(time.time() - start))
        self.emit(ev="wakefail", mac=mac)

    def handle(self, req):
        op = req.get("op")
        if op == "hello":
            self.hello()
        elif not self.net:
            return
        elif op == "scan":
            self.scan(bool(req.get("once")))
        elif op == "label":
            self.label(str(req["mac"]), str(req.get("name", "")))
        elif op == "forget":
            self.forget(str(req["mac"]))
        elif op == "trust":
            self.trust()
        elif op == "wake":
            self.wake(str(req["mac"]), str(req["ip"]))


def main(argv):
    if argv[:1] == ["helper"]:
        h = Helper()
        for line in sys.stdin:
            try:
                h.handle(json.loads(line))
            except (ValueError, KeyError, TypeError) as e:
                print("bad request:", e, file=sys.stderr)
        return 0
    if argv[:1] == ["scan"]:
        h = Helper(sys.stderr)
        h.net = network()
        if not h.net:
            print("not connected", file=sys.stderr)
            return 1
        found = parse_scan(subprocess.run([ARP_SCAN, "-I", h.net["iface"], "--localnet", "--plain", "--rtt", "--format=" + FORMAT],
                                          capture_output=True, text=True).stdout)
        for f in found:
            print(f"{f['ip']:<16}{f['mac']}  {f['ping']:>6} ms  {f['vendor']}")
        return 0
    print(__doc__.split("\n\n")[0], file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
