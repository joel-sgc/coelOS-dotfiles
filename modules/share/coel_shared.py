"""coel-shared: the hub between the shell's share UI and the share backends.

The UI (home/quickshell/services/ShareHub.qml documents its messages) connects
over a Unix socket; each backend is a child process speaking the protocol in
README.md over stdin / stdout. The hub merges the backends' devices into one
list, routes sends, files what is received, remembers your devices and builds
the payload (clipboard, screenshot, file chooser). It knows no share protocol
itself and needs only the standard library.

    coel-shared --config FILE [--socket PATH]     (or socket activation)
"""

import argparse
import asyncio
import json
import os
import re
import shutil
import socket
import struct
import sys
import time
import urllib.parse
from pathlib import Path

# In the UI's preference order. Networks without a backend are shown as off.
NETWORKS = ("localsend", "quickshare", "airdrop")
# Those whose transfers take over the Wi-Fi card, or (LocalSend) would be cut
# off by another doing so.
WIFI = {"quickshare", "airdrop", "localsend"}
LABELS = {"quickshare": "Quick Share", "airdrop": "AirDrop", "localsend": "LocalSend"}
IMAGES = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic")
LINE_LIMIT = 4 << 20


def log(*parts):
    print(*parts, file=sys.stderr, flush=True)


def device_id(name):
    """One tile per name across networks (straight and curly apostrophes alike)."""
    return "d:" + " ".join(name.replace("’", "'").split()).casefold()


def what(items, urls=()):
    """"2 photos", "1 file", "link"."""
    if urls and not items:
        return "link" if len(urls) == 1 else f"{len(urls)} links"
    noun = "photo" if items and all(i["name"].lower().endswith(IMAGES) for i in items) else "file"
    return f"{len(items)} {noun}{'' if len(items) == 1 else 's'}"


def human(size):
    for unit, scale in (("GB", 1e9), ("MB", 1e6), ("KB", 1e3)):
        if size >= scale:
            return f"{size / scale:.1f} {unit}" if unit != "KB" else f"{size / scale:.0f} KB"
    return f"{size} B"


def safe_name(name, fallback="unknown"):
    """A sender's device name as one folder name (it is theirs to choose)."""
    name = "".join(c for c in name if c.isprintable() and c not in "/\\")
    name = name.strip().lstrip(".").strip()
    return name.encode()[:120].decode(errors="ignore") or fallback


def unique(folder, name):
    """A path in `folder` for `name` that overwrites nothing."""
    target = folder / name
    stem, suffix = os.path.splitext(name)
    n = 2
    while target.exists() or target.is_symlink():
        target = folder / f"{stem} ({n}){suffix}"
        n += 1
    return target


def tree_size(path):
    if not path.is_dir():
        return path.stat().st_size
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            try:
                total += os.lstat(os.path.join(root, f)).st_size
            except OSError:
                pass
    return total


def file_items(paths):
    items = []
    for p in map(Path, paths):
        if p.exists():
            items.append({"name": p.name, "size": tree_size(p), "path": str(p)})
    return items


def files_payload(items, title=None):
    return {"kind": "files", "title": title or (what(items) if items else "nothing selected"), "items": items}


def png_size(path):
    try:
        with open(path, "rb") as f:
            head = f.read(24)
        if head[:8] == b"\x89PNG\r\n\x1a\n":
            return "%d × %d" % struct.unpack(">II", head[16:24])
    except OSError:
        pass
    return ""


def ago(seconds):
    for limit, scale, unit in ((90, 1, "s"), (5400, 60, "min"), (129600, 3600, "h"), (float("inf"), 86400, "d")):
        if seconds < limit:
            return f"{max(0, round(seconds / scale))} {unit} ago"


class Backend:
    def __init__(self, hub, name, command):
        self.hub, self.name, self.command = hub, name, command
        self.proc = None
        self.available, self.reason, self.visibility = False, "starting", "off"
        self.fix = ""   # a button label, if the user can ask the backend to repair something

    def send(self, msg):
        if self.proc and self.proc.returncode is None:
            self.proc.stdin.write((json.dumps(msg) + "\n").encode())

    async def run(self):
        delay = 2
        while True:
            started = time.monotonic()
            try:
                staging = self.hub.downloads / ".incoming" / self.name
                self.proc = await asyncio.create_subprocess_exec(
                    *self.command, "--dir", str(staging), limit=LINE_LIMIT,
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE)
                if self.hub.discovering:
                    self.send({"op": "discover", "on": True})
                if self.name in self.hub.held:
                    self.send({"op": "hold", "on": True})
                while line := await self.proc.stdout.readline():
                    try:
                        await self.hub.from_backend(self, json.loads(line))
                    except Exception as e:  # one bad event mustn't take the backend down
                        log(f"{self.name}: bad event {line[:200]!r}: {e!r}")
                await self.proc.wait()
                log(f"{self.name} exited with {self.proc.returncode}")
            except (OSError, ValueError) as e:
                log(f"{self.name}: {e}")
                if self.proc and self.proc.returncode is None:
                    self.proc.kill()
            self.available, self.reason, self.visibility, self.fix = False, "not running", "off", ""
            self.hub.backend_gone(self)
            delay = 2 if time.monotonic() - started > 60 else min(delay * 2, 60)
            await asyncio.sleep(delay)

    async def stop(self):
        if self.proc and self.proc.returncode is None:
            self.proc.stdin.close()  # asks it to give back what it holds
            try:
                await asyncio.wait_for(self.proc.wait(), 25)
            except asyncio.TimeoutError:
                self.proc.kill()


class Hub:
    def __init__(self, config, state_dir, runtime_dir):
        home = Path.home()
        self.downloads = Path(os.path.expanduser(config.get("downloads") or str(home / "Downloads/Shared")))
        self.screenshots = Path(os.path.expanduser(config.get("screenshots") or str(home / "Pictures/Screenshots")))
        self.commands = {"paste": ["wl-paste"], "copy": ["wl-copy"], "pick": ["coel-pick-file", "Share"],
                         **config.get("commands", {})}
        self.store = Path(state_dir) / "devices.json"
        self.runtime = Path(runtime_dir)
        self.backends = {n: Backend(self, n, c) for n, c in config.get("backends", {}).items() if n in NETWORKS}
        self.clients = set()
        self.discovering = False
        self.payload = None
        self.picking = False
        self.own = self.load()
        self.devices = {}    # id -> {name, kind, refs: {net: backend id}}
        for name, d in self.own.items():
            self.devices[device_id(name)] = {"name": name, "kind": d.get("kind", "phone"), "refs": {}}
        self.sends = {}      # (net, backend id) -> {to, name, start}
        self.held = set()    # backends told to keep off the Wi-Fi card
        self.queue = []      # sends waiting for the card: {to, net, payload}
        self.incoming = {}   # hub id -> {net, req, from, items, urls, msg}
        self.tasks = set()

    # ---- your devices ----
    def load(self):
        try:
            data = json.loads(self.store.read_text())
            return data if isinstance(data, dict) else {}
        except (OSError, ValueError):
            return {}

    def save(self):
        self.store.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.store.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.own, indent=1, ensure_ascii=False))
        tmp.replace(self.store)

    def own_entry(self, did):
        return next(((n, d) for n, d in self.own.items() if device_id(n) == did), (None, None))

    def set_own(self, did, own):
        d = self.devices.get(did)
        name, entry = self.own_entry(did)
        if own and d and entry is None:
            self.own[d["name"]] = {"kind": d["kind"], "prefer": "", "ids": dict(d["refs"])}
        elif not own and entry is not None:
            del self.own[name]
        else:
            return
        self.save()
        if d:
            self.announce(did)

    # ---- to the UI ----
    def emit(self, msg, client=None):
        data = (json.dumps(msg, ensure_ascii=False) + "\n").encode()
        for w in [client] if client else list(self.clients):
            if not w.is_closing():
                w.write(data)

    def device_msg(self, did):
        d = self.devices[did]
        _, entry = self.own_entry(did)
        nets = d["refs"] or (entry or {}).get("ids", {})
        return {"ev": "device", "id": did, "name": d["name"], "kind": d["kind"], "own": entry is not None,
                "via": [n for n in NETWORKS if n in nets], "prefer": (entry or {}).get("prefer", ""),
                "here": bool(d["refs"])}

    def busy(self, did):
        return any(s["to"] == did for s in self.sends.values()) or any(q["to"] == did for q in self.queue)

    def announce(self, did):
        d = self.devices.get(did)
        if not d:
            return
        if not d["refs"] and self.own_entry(did)[1] is None and not self.busy(did):
            del self.devices[did]
            self.emit({"ev": "gone", "id": did})
        else:
            self.emit(self.device_msg(did))

    def networks(self, client=None):
        off, visibility, fixes = {}, {}, {}
        for n in NETWORKS:
            b = self.backends.get(n)
            visibility[n] = b.visibility if b else "off"
            if b and b.fix:
                fixes[n] = b.fix
            if not b:
                off[n] = "not built"
            elif not b.available:
                off[n] = b.reason
        self.emit({"ev": "networks", "off": off, "visibility": visibility, "fixes": fixes}, client)

    # ---- the one Wi-Fi card ----
    def moving(self):
        """Networks with a transfer running or about to."""
        return {net for net, _ in self.sends} | {r["net"] for r in self.incoming.values() if r["accepted"]}

    def blocked_by(self, net):
        """The other network whose transfer has the card, or None."""
        return next((n for n in sorted(self.moving()) if n != net and {n, net} <= WIFI), None)

    def must_wait(self, net):
        """Whether a send over `net` has to queue: another network has the card, or it is Quick Share, whose one
        direct link serves one phone at a time."""
        return bool(self.blocked_by(net)) or (net == "quickshare" and any(n == net for n, _ in self.sends))

    def pump(self):
        """Starts what can start, in the order it was asked for. Nothing overtakes an earlier send that still has to
        wait, so one network can't keep the card from the other for good."""
        while self.queue and not self.must_wait(self.queue[0]["net"]):
            q = self.queue.pop(0)
            self.start_send(q["to"], q["net"], q["payload"], queued=True)

    def arbitrate(self):
        """AirDrop and Quick Share both take over the Wi-Fi card for a transfer, and one ending reconnects it under
        the other: while one moves files, the others are told to keep off it."""
        moving = self.moving() & WIFI
        hold = {n for n in self.backends if n in WIFI and moving and n not in moving}
        for n in sorted(hold ^ self.held):
            self.backends[n].send({"op": "hold", "on": n in hold})
        self.held = hold

    # ---- from backends ----
    def backend_gone(self, b):
        for key in [k for k in self.sends if k[0] == b.name]:
            self.end_send(key, "failed", why="backend stopped")
        for hid in [h for h, r in self.incoming.items() if r["net"] == b.name]:
            del self.incoming[hid]
            self.emit({"ev": "withdrawn", "id": hid})
        for did, d in list(self.devices.items()):
            if d["refs"].pop(b.name, None) is not None:
                self.announce(did)
        self.networks()
        self.arbitrate()
        self.pump()

    def end_send(self, key, ev, **extra):
        s = self.sends.pop(key, None)
        if not s:
            return
        secs = round(time.monotonic() - s["start"])
        self.emit({"ev": ev, "to": s["to"], "name": s["name"], "via": key[0], "what": s["what"],
                   "bytes": s["bytes"], "secs": secs, **extra})
        self.announce(s["to"])
        self.arbitrate()
        self.pump()

    async def from_backend(self, b, m):
        ev, net = m.get("ev"), b.name
        if ev == "state":
            b.available, b.reason, b.visibility = m["available"], m.get("reason", ""), m.get("visibility", "off")
            b.fix = m.get("fix", "")
            self.networks()
        elif ev == "looking":
            self.emit({"ev": "looking", "on": m["on"]})
        elif ev == "device":
            did = device_id(m["name"])
            d = self.devices.setdefault(did, {"name": m["name"], "kind": m.get("kind", "phone"), "refs": {}})
            changed = d["refs"].get(net) != m["id"] or d["kind"] != m.get("kind", d["kind"])
            d["refs"][net] = m["id"]
            d["kind"], d["name"] = m.get("kind", d["kind"]), m["name"]
            _, entry = self.own_entry(did)
            if entry is not None and entry.setdefault("ids", {}).get(net) != m["id"]:
                entry["ids"][net] = m["id"]
                entry["kind"] = d["kind"]
                self.save()
            if changed:
                self.announce(did)
        elif ev == "gone":
            for did, d in list(self.devices.items()):
                if d["refs"].get(net) == m["id"]:
                    del d["refs"][net]
                    self.announce(did)
        elif ev in ("waiting", "progress", "done", "declined", "failed", "cancelled"):
            self.from_send((net, m["id"]), ev, m)
        elif ev == "incoming":
            hid = f"in:{net}:{m['req']}"
            did = device_id(m["from"])
            items, urls = m.get("files", []), m.get("urls", [])
            # Nothing is accepted here: every request waits for the user.
            msg = {"ev": "incoming", "id": hid, "from": m["from"], "device": did, "via": net, "pin": m.get("pin", ""),
                   "items": items, "bytes": m.get("bytes") or sum(i.get("size", 0) for i in items),
                   "urls": urls, "own": self.own_entry(did)[1] is not None,
                   "timeout": m.get("timeout", 30)}
            self.incoming[hid] = {"net": net, "req": m["req"], "from": m["from"], "items": items, "urls": urls,
                                  "msg": msg, "accepted": False}
            self.emit(msg)
        elif ev in ("withdrawn", "receiving", "received", "receive_failed"):
            await self.from_receive(f"in:{net}:{m['req']}", net, ev, m)

    def from_send(self, key, ev, m):
        s = self.sends.get(key)
        if not s:
            return
        if ev == "waiting":
            self.emit({"ev": "waiting", "to": s["to"], "pin": m.get("pin", "")})
        elif ev == "progress":
            now = time.monotonic()
            sent, total = m.get("sent", 0), m.get("total", 0)
            if s["moving"] is None:
                s["moving"] = (now, sent)
                s["start"] = now
            since, base = s["moving"]
            s["bytes"] = total or s["bytes"]
            rate = (sent - base) / (now - since) if now - since > 0.5 else 0
            self.emit({"ev": "progress", "to": s["to"], "p": sent * 100 // total if total else 0,
                       "rate": human(int(rate)) + "/s" if rate else ""})
        elif ev == "failed":
            self.end_send(key, "failed", why=m.get("why", "failed"))
        else:
            self.end_send(key, ev)

    async def from_receive(self, hid, net, ev, m):
        r = self.incoming.get(hid)
        if not r:
            return
        label = what(r["items"], r["urls"])
        if ev == "withdrawn":
            del self.incoming[hid]
            self.emit({"ev": "withdrawn", "id": hid})
            self.arbitrate()
            self.pump()
        elif ev == "receiving":
            self.emit({"ev": "receiving", "id": hid, "from": r["from"], "what": label, "via": net,
                       "p": m.get("p", -1)})
        elif ev == "receive_failed":
            del self.incoming[hid]
            self.emit({"ev": "receive_failed", "id": hid, "from": r["from"], "why": m.get("why", "")})
            self.arbitrate()
            self.pump()
        elif not r["accepted"]:
            log(f"{net}: files for a request that wasn't accepted; left in staging")
        else:
            del self.incoming[hid]
            self.arbitrate()
            self.pump()
            out = {"ev": "received", "id": hid, "from": r["from"], "what": label, "folder": "", "path": "", "link": ""}
            try:
                if m.get("urls"):
                    # Shown and copied, never opened: the sender is only a name.
                    out["link"] = m["urls"][0]
                    await self.run_command("copy", input="\n".join(m["urls"]).encode(), capture=False)
                elif m.get("text"):
                    out["link"], out["what"] = "text", "text"
                    await self.run_command("copy", input=m["text"].encode(), capture=False)
                if m.get("paths"):
                    folder = self.downloads / safe_name(r["from"])
                    await asyncio.to_thread(self.file_away, m["paths"], folder)
                    out["folder"] = f"{self.downloads.name}/{folder.name}"
                    out["path"] = str(folder)
            except OSError as e:
                self.emit({"ev": "receive_failed", "id": hid, "from": r["from"], "why": str(e)})
                return
            self.emit(out)

    def file_away(self, paths, folder):
        folder.mkdir(parents=True, exist_ok=True)
        for p in map(Path, paths):
            shutil.move(str(p), str(unique(folder, p.name)))

    # ---- payload ----
    async def run_command(self, key, *args, input=None, capture=True, timeout=10):
        """(exit status, stdout). `capture=False` for wl-copy, whose child keeps the pipes."""
        try:
            proc = await asyncio.create_subprocess_exec(
                *self.commands[key], *args,
                stdin=asyncio.subprocess.PIPE if input is not None else asyncio.subprocess.DEVNULL,
                stdout=asyncio.subprocess.PIPE if capture else asyncio.subprocess.DEVNULL,
                stderr=asyncio.subprocess.DEVNULL)
        except OSError as e:
            log(f"{key}: {e}")
            return 127, b""
        try:
            out, _ = await asyncio.wait_for(proc.communicate(input), timeout)
        except asyncio.TimeoutError:
            proc.kill()
            return 124, b""
        return proc.returncode, out or b""

    async def clipboard(self):
        """("files", [path]) | ("image", mime) | ("link"|"text", str) | None."""
        code, out = await self.run_command("paste", "--list-types")
        if code:
            return None
        types = out.decode(errors="replace").split()
        if "text/uri-list" in types:
            _, out = await self.run_command("paste", "--no-newline", "--type", "text/uri-list")
            paths = [urllib.parse.unquote(urllib.parse.urlparse(u).path)
                     for u in out.decode(errors="replace").split() if u.startswith("file://")]
            if paths:
                return "files", paths
        for mime in ("image/png", "image/jpeg", "image/webp", "image/gif"):
            if mime in types:
                return "image", mime
        if any(t.startswith("text/") or t in ("UTF8_STRING", "STRING") for t in types):
            _, out = await self.run_command("paste", "--no-newline")
            text = out.decode(errors="replace")
            if text.strip():
                if re.fullmatch(r"https?://\S+", text.strip()):
                    return "link", text.strip()
                return "text", text
        return None

    def last_shot(self):
        try:
            shots = [p for p in self.screenshots.iterdir() if p.suffix.lower() in IMAGES and p.is_file()]
            return max(shots, key=lambda p: p.stat().st_mtime, default=None)
        except OSError:
            return None

    async def sources(self, client=None):
        out = {"ev": "sources"}
        shot = self.last_shot()
        if shot:
            st = shot.stat()
            out["shot"] = {"name": shot.name, "size": human(st.st_size), "res": png_size(shot),
                           "taken": time.strftime("%H:%M", time.localtime(st.st_mtime)),
                           "ago": ago(time.time() - st.st_mtime)}
        clip = await self.clipboard()
        if clip:
            kind, value = clip
            text = what(file_items(value)) if kind == "files" else "an image" if kind == "image" else value
            out["clipboard"] = {"kind": kind, "text": " ".join(text[:200].split())}
        self.emit(out, client)

    async def pick(self):
        """The file chooser; the UI steps aside while it is up. None if cancelled."""
        if self.picking:
            return None
        self.picking = True
        self.emit({"ev": "picking", "on": True})
        try:
            code, out = await self.run_command("pick", timeout=600)
        finally:
            self.picking = False
            self.emit({"ev": "picking", "on": False})
        return None if code else file_items(out.decode(errors="replace").splitlines())

    async def make_payload(self, source):
        payload = None
        if source == "shot":
            shot = self.last_shot()
            payload = files_payload(file_items([shot]) if shot else [], "screenshot" if shot else "no screenshot")
        elif source == "clipboard":
            clip = await self.clipboard()
            if clip and clip[0] == "files":
                payload = files_payload(file_items(clip[1]))
            elif clip and clip[0] == "image":
                ext = clip[1].split("/")[1]
                code, data = await self.run_command("paste", "--type", clip[1])
                if not code and data:
                    path = self.runtime / f"clipboard-{time.strftime('%H-%M-%S')}.{ext}"
                    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                    path.write_bytes(data)
                    payload = files_payload(file_items([path]), "clipboard")
            elif clip:
                payload = {"kind": clip[0], "title": "link" if clip[0] == "link" else "clipboard", "text": clip[1]}
        if payload is None:   # "files", "add", or nothing on the clipboard
            picked = await self.pick()
            old = self.payload if source == "add" and self.payload and self.payload["kind"] == "files" else None
            if picked is None:
                payload = old or files_payload([])
            else:
                have = old["items"] if old else []
                seen = {i["path"] for i in have}
                payload = files_payload(have + [i for i in picked if i["path"] not in seen])
        self.payload = payload
        self.emit({"ev": "payload", "payload": payload})

    # ---- from the UI ----
    def content(self, payload):
        """{"files": [...]} or {"urls": [...]} for a payload."""
        if payload["kind"] == "link":
            return {"urls": [payload["text"]]}
        if payload["kind"] == "text":
            path = self.runtime / f"text-{time.strftime('%H-%M-%S')}.txt"
            path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            path.write_text(payload["text"])
            return {"files": [str(path)]}
        return {"files": [i["path"] for i in payload.get("items", [])]}

    def start_send(self, did, net, payload, queued=False):
        d, b = self.devices.get(did), self.backends.get(net)
        _, entry = self.own_entry(did)
        bid = (d["refs"].get(net) if d else None) or (entry or {}).get("ids", {}).get(net)
        content = self.content(payload)
        why = ("nothing to send" if not any(content.values()) else "out of reach" if not (b and bid)
               else None if b.available else b.reason)
        if why:
            self.emit({"ev": "failed", "to": did, "name": d["name"] if d else did, "via": net, "why": why})
            return
        if (net, bid) in self.sends or any(q["to"] == did for q in self.queue):
            return
        # A new send also waits behind what is already queued.
        if self.must_wait(net) or (self.queue and not queued):
            self.queue.append({"to": did, "net": net, "payload": payload})
            self.emit({"ev": "queued", "to": did})
            return
        items = payload.get("items", [])
        self.sends[(net, bid)] = {
            "to": did, "name": d["name"], "start": time.monotonic(), "moving": None,
            "what": what(items) if payload["kind"] == "files" else payload["kind"],
            "bytes": sum(i.get("size", 0) for i in items)}
        if entry is not None and entry.get("prefer") != net:
            entry["prefer"] = net
            self.save()
        self.emit({"ev": "waiting", "to": did})
        self.arbitrate()   # before the transfer starts
        b.send({"op": "send", "id": bid, **content})

    def spawn(self, coroutine):
        task = asyncio.get_running_loop().create_task(coroutine)
        self.tasks.add(task)
        task.add_done_callback(self.tasks.discard)

    def idle(self):
        """Nothing worth staying up for: the shell's share panel is closed
        (mirrors `discover`, sent by ShareHub.qml's openModal/close), no
        network is left visible to others, and nothing is moving or
        waiting on the user."""
        return (not self.discovering and not self.picking
                and not self.sends and not self.incoming and not self.queue
                and all(b.visibility == "off" for b in self.backends.values()))

    def discover(self, on):
        self.discovering = on
        for b in self.backends.values():
            b.send({"op": "discover", "on": on})

    async def from_ui(self, client, m):
        op = m.get("op")
        if op == "hello":
            self.networks(client)
            for did in self.devices:
                self.emit(self.device_msg(did), client)
            for r in self.incoming.values():
                if not r["accepted"]:
                    self.emit(r["msg"], client)
            self.spawn(self.sources(client))
        elif op == "sources":
            self.spawn(self.sources(client))
        elif op == "discover":
            self.discover(bool(m["on"]))
        elif op == "payload":
            self.spawn(self.make_payload(m.get("from", "clipboard")))
        elif op == "send":
            for did in m["to"]:
                self.start_send(did, m["via"].get(did, ""), m["payload"])
        elif op == "cancel":
            # The queue first: ending the running sends mustn't start it.
            waiting, self.queue = self.queue, []
            for q in waiting:
                self.emit({"ev": "cancelled", "to": q["to"]})
                self.announce(q["to"])
            for net in {k[0] for k in self.sends}:
                self.backends[net].send({"op": "cancel"})
        elif op in ("accept", "decline"):
            r = self.incoming.get(m["id"])
            if not r:
                self.emit({"ev": "withdrawn", "id": m["id"]})
                return
            if op == "accept":
                if other := self.blocked_by(r["net"]):
                    del self.incoming[m["id"]]
                    self.backends[r["net"]].send({"op": "decline", "req": r["req"]})
                    self.emit({"ev": "receive_failed", "id": m["id"], "from": r["from"],
                               "why": f"a {LABELS[other]} transfer is running"})
                    return
                r["accepted"] = True
                # Another network's unanswered prompt keeps its backend on the card: turn it down now.
                for hid, o in list(self.incoming.items()):
                    if not o["accepted"] and o["net"] != r["net"] and {o["net"], r["net"]} <= WIFI:
                        del self.incoming[hid]
                        self.backends[o["net"]].send({"op": "decline", "req": o["req"]})
                        self.emit({"ev": "withdrawn", "id": hid})
                if m.get("own"):
                    self.devices.setdefault(r["msg"]["device"], {"name": r["from"], "kind": "phone", "refs": {}})
                    self.set_own(r["msg"]["device"], True)
            else:
                del self.incoming[m["id"]]
            self.arbitrate()
            self.backends[r["net"]].send({"op": op, "req": r["req"]})
            self.pump()
        elif op == "visibility":
            if b := self.backends.get(m["net"]):
                b.send({"op": "visibility", "value": m["value"]})
        elif op == "fix":
            # Only on the user's say-so, and never under a transfer (it may drop Wi-Fi).
            if (b := self.backends.get(m["net"])) and b.fix and not self.moving() & WIFI:
                b.send({"op": "fix"})
        elif op in ("own", "unown"):
            self.set_own(m["id"], op == "own" and m.get("own", True))

    async def client(self, reader, writer):
        self.clients.add(writer)
        try:
            while line := await reader.readline():
                try:
                    await self.from_ui(writer, json.loads(line))
                except Exception as e:
                    log(f"bad request {line[:200]!r}: {e!r}")
        except (ConnectionError, ValueError) as e:
            log(f"client: {e}")
        finally:
            self.clients.discard(writer)
            writer.close()
            if not self.clients and self.discovering:
                self.discover(False)


async def listen(hub, sock):
    # The socket file is systemd's: it must outlive this process. (Python 3.13
    # removes it on close unless told not to, and every restart then left the
    # shell unable to connect.)
    return await asyncio.start_unix_server(hub.client, sock=sock, limit=LINE_LIMIT, cleanup_socket=False)


async def idle_watch(hub, stop, timeout):
    """Stops the hub (same path as SIGTERM) after `timeout`s of continuous
    idle() -- systemd's socket activation starts a fresh one on the next
    connection. Checked every 5s rather than reacting to each state change:
    nothing here needs sub-5s precision, and this is simpler than hooking a
    timer into every place idle()'s inputs can change."""
    idle_since = None
    while not stop.is_set():
        await asyncio.sleep(5)
        if hub.idle():
            idle_since = idle_since or time.monotonic()
            if time.monotonic() - idle_since >= timeout:
                log(f"idle for {timeout}s, stopping")
                stop.set()
        else:
            idle_since = None


async def serve(hub, sock, idle_timeout):
    server = await listen(hub, sock)
    runners = [asyncio.create_task(b.run()) for b in hub.backends.values()]
    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (2, 15):
        loop.add_signal_handler(sig, stop.set)
    watcher = asyncio.create_task(idle_watch(hub, stop, idle_timeout)) if idle_timeout > 0 else None
    await stop.wait()
    server.close()
    if watcher:
        watcher.cancel()
    for task in runners:
        task.cancel()
    await asyncio.gather(*(b.stop() for b in hub.backends.values()))


def listening_socket(path):
    if os.environ.get("LISTEN_PID") == str(os.getpid()) and os.environ.get("LISTEN_FDS") == "1":
        return socket.socket(fileno=3)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass
    old = os.umask(0o177)
    try:
        s.bind(path)
    finally:
        os.umask(old)
    s.listen()
    return s


def main():
    runtime = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
    state = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    args = argparse.ArgumentParser(prog="coel-shared")
    args.add_argument("--config", required=True)
    args.add_argument("--socket", default=os.path.join(runtime, "coel-share.sock"))
    args.add_argument("--idle-timeout", type=float, default=0,
                       help="stop after this many idle seconds (0 disables; systemd's socket restarts it on the next connection)")
    args = args.parse_args()
    config = json.loads(Path(args.config).read_text())
    hub = Hub(config, Path(state) / "coel-share", Path(runtime) / "coel-share")
    asyncio.run(serve(hub, listening_socket(args.socket), args.idle_timeout))


if __name__ == "__main__":
    main()
