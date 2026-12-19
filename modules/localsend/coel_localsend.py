"""coel-localsend: LocalSend (protocol v2) as a coel-share backend.

    coel_localsend.py --dir DIR [--name NAME] [--port N] [--probe HOST[:PORT]]

Speaks the backend protocol of modules/share on stdin/stdout. Nothing is
accepted without an `accept` command: a sender is only a name anyone can claim.
The network port is open only while discovering, visible or transferring.
"""

import argparse
import concurrent.futures
import hashlib
import http.client
import json
import mimetypes
import os
import secrets
import select
import shutil
import socket
import ssl
import struct
import subprocess
import sys
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PORT = 53317
GROUP = "224.0.0.167"
API = "/api/localsend/v2/"
MAX_JSON = 2 << 20
MAX_FILES = 1000
CHUNK = 64 << 10
ANNOUNCE_EVERY = 5      # while looking
PROBE_EVERY = 8
LOST_AFTER = 25         # a device unheard of for this long is gone
CONNECT_FOR = 15        # Wi-Fi may be reconnecting as a send starts
ANSWER_WITHIN = 90      # the other side's accept
STALL = 60
FIND_WITHIN = 30        # a send waits this long for its device to answer
MAX_DEVICES = 100
REMEMBER = 600          # keep asking an address that contacted us this recently
# Interfaces that never reach a neighbour by multicast.
VIRTUAL = ("lo", "tailscale", "virbr", "docker", "veth", "br-", "tun", "awdl", "owly", "ap0", "hs0", "qsc", "p2p")
KINDS = {"mobile": "phone", "desktop": "desktop"}

_out = threading.Lock()


def emit(ev, **fields):
    with _out:
        print(json.dumps({"ev": ev, **fields}, ensure_ascii=False), flush=True)


def log(*parts):
    print(*parts, file=sys.stderr, flush=True)


def trace(*parts):
    """Network traffic, shown only with --watch."""
    if trace.on:
        log(time.strftime("%H:%M:%S"), *parts)


trace.on = False


def file_name(name, fallback="file"):
    """The last part of a sender's file name, safe to create in our folder."""
    name = str(name).replace("\\", "/").rstrip("/").rsplit("/", 1)[-1]
    name = "".join(c for c in name if c.isprintable()).strip()
    if name in ("", ".", ".."):
        return fallback
    stem, suffix = os.path.splitext(name)
    suffix = suffix.encode()[:40].decode(errors="ignore")
    return stem.encode()[:200 - len(suffix.encode())].decode(errors="ignore") + suffix or fallback


def free_path(folder, name):
    stem, suffix = os.path.splitext(name)
    target, n = folder / name, 2
    while target.exists() or target.is_symlink():
        target, n = folder / f"{stem} ({n}){suffix}", n + 1
    return target


def peer_info(data):
    """The fields we use from another device's announcement, or None."""
    try:
        alias = "".join(c for c in str(data["alias"]) if c.isprintable()).strip()[:64]
        fingerprint = str(data["fingerprint"])
        port = int(data.get("port", PORT))
    except (KeyError, TypeError, ValueError):
        return None
    if not alias or not 0 < len(fingerprint) <= 128 or not 0 < port < 65536:
        return None
    return {"name": alias, "fingerprint": fingerprint, "port": port,
            "protocol": "http" if data.get("protocol") == "http" else "https",
            "kind": KINDS.get(data.get("deviceType"), "laptop")}


def identity(state, openssl):
    """(cert, key, fingerprint): made once, so others remember this computer."""
    cert, key = state / "cert.pem", state / "key.pem"
    if not (cert.exists() and key.exists()):
        state.mkdir(parents=True, exist_ok=True, mode=0o700)
        old = os.umask(0o077)
        try:
            subprocess.run([openssl, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "3650",
                            "-subj", "/CN=LocalSend User", "-keyout", str(key), "-out", str(cert)],
                           check=True, capture_output=True, timeout=60)
        finally:
            os.umask(old)
    der = ssl.PEM_cert_to_DER_cert(cert.read_text())
    return cert, key, hashlib.sha256(der).hexdigest().upper()


class Problem(Exception):
    """A transfer failed, in words for the UI."""


# (cert, key) shown on outgoing connections: the LocalSend app (protocol 2.2)
# refuses callers without one. It is the certificate our fingerprint names.
client_identity = None


def connect(peer, timeout):
    """A connection to the peer, holding the certificate it announced."""
    if peer["protocol"] == "http":
        conn = http.client.HTTPConnection(peer["ip"], peer["port"], timeout=timeout)
        conn.connect()
        return conn
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE  # self-signed: the fingerprint is checked instead
    if client_identity:
        context.load_cert_chain(*client_identity)
    conn = http.client.HTTPSConnection(peer["ip"], peer["port"], timeout=timeout, context=context)
    conn.connect()
    found = hashlib.sha256(conn.sock.getpeercert(binary_form=True)).hexdigest()
    if peer.get("fingerprint") and found.lower() != peer["fingerprint"].lower():
        conn.close()
        raise Problem("its certificate doesn't match what it announced")
    return conn


def post(conn, path, body=None):
    data = b"" if body is None else json.dumps(body).encode()
    conn.request("POST", API + path, body=data, headers={"Content-Type": "application/json"})
    answer = conn.getresponse()
    return answer.status, answer.read(MAX_JSON)


class Send:
    def __init__(self, bridge, did, peer, files, urls):
        self.bridge, self.id, self.peer, self.files, self.urls = bridge, did, peer, files, urls
        self.cancelled = threading.Event()
        self.refused = ""      # set when the receiver cancels
        self.session = ""
        self.conn = None

    def cancel(self, why=""):
        self.refused = why
        self.cancelled.set()
        sock = self.conn.sock if self.conn else None
        if sock:
            try:
                sock.shutdown(socket.SHUT_RDWR)  # wakes a blocked read or write
            except OSError:
                pass

    def entries(self):
        """{file id: (description, path or bytes)} as prepare-upload wants them."""
        out = {}

        def message(text):
            data = text.encode()
            out[secrets.token_hex(8)] = ({"fileName": "message.txt", "size": len(data), "fileType": "text/plain",
                                          "preview": text}, data)

        for p in map(Path, self.files):
            # coel-shared writes copied text to its runtime folder: send it as a message.
            if p.parent == self.bridge.runtime and p.name.startswith("text-") and p.stat().st_size < MAX_JSON // 4:
                message(p.read_text(errors="replace"))
                continue
            if not p.is_file():
                raise Problem("folders can't be sent" if p.is_dir() else f"{p.name} is gone")
            mime = mimetypes.guess_type(p.name)[0] or "application/octet-stream"
            out[secrets.token_hex(8)] = ({"fileName": p.name, "size": p.stat().st_size, "fileType": mime}, p)
        if self.urls:
            message("\n".join(self.urls))
        if not out:
            raise Problem("nothing to send")
        for fid, (desc, _) in out.items():
            desc["id"] = fid
        return out

    def run(self):
        emit("waiting", id=self.id, pin="")
        try:
            self.transfer()
        except Exception as e:  # every send must end with an event
            if self.cancelled.is_set():
                if self.refused:
                    emit("failed", id=self.id, why=self.refused)
                else:
                    emit("cancelled", id=self.id)
            else:
                why = str(e) if isinstance(e, Problem) else "stalled" if isinstance(e, TimeoutError) else "connection lost"
                if not isinstance(e, Problem):
                    log(f"send to {self.peer['ip']}: {e!r}")
                emit("failed", id=self.id, why=why)
            self.tell_cancel()
        finally:
            if self.conn:
                self.conn.close()
            self.bridge.send_ended(self)

    def reach(self):
        deadline = time.monotonic() + CONNECT_FOR
        while True:
            try:
                return connect(self.peer, 5)
            except OSError as e:
                if self.cancelled.is_set() or time.monotonic() > deadline:
                    log(f"connect to {self.peer['ip']}:{self.peer['port']}: {e!r}")
                    raise Problem("can't reach it on this network") from e
                self.cancelled.wait(1)

    def check(self):
        if self.cancelled.is_set():
            raise Problem("cancelled")

    def transfer(self):
        entries = self.entries()
        self.conn = self.reach()
        self.check()
        self.conn.sock.settimeout(ANSWER_WITHIN)
        try:
            status, body = post(self.conn, "prepare-upload", {
                "info": self.bridge.info(), "files": {fid: desc for fid, (desc, _) in entries.items()}})
        except TimeoutError as e:
            raise Problem("no answer") from e
        self.check()
        if status == 403:
            emit("declined", id=self.id)
            return
        if status == 204:  # taken from the preview: nothing left to send
            emit("done", id=self.id)
            return
        if status != 200:
            raise Problem({401: "it asks for a PIN", 409: "busy with another transfer",
                           429: "too many requests"}.get(status, f"it answered with error {status}"))
        try:
            answer = json.loads(body)
            self.session, tokens = str(answer["sessionId"]), dict(answer["files"])
        except (ValueError, KeyError, TypeError) as e:
            raise Problem("it sent an unreadable answer") from e
        wanted = [(fid, entries[fid]) for fid in tokens if fid in entries]
        total, sent, shown = sum(desc["size"] for _, (desc, _) in wanted), 0, 0.0
        emit("progress", id=self.id, sent=0, total=total)
        for fid, (desc, source) in wanted:
            self.check()
            self.conn.close()
            self.conn = self.reach()
            self.conn.sock.settimeout(STALL)
            query = urllib.parse.urlencode({"sessionId": self.session, "fileId": fid, "token": tokens[fid]})
            self.conn.putrequest("POST", f"{API}upload?{query}")
            self.conn.putheader("Content-Type", "application/octet-stream")
            self.conn.putheader("Content-Length", str(desc["size"]))
            self.conn.endheaders()
            left = desc["size"]
            stream = None if isinstance(source, bytes) else open(source, "rb")
            try:
                while left:
                    chunk = stream.read(min(CHUNK, left)) if stream else source[desc["size"] - left:][:CHUNK]
                    if not chunk:
                        raise Problem(f"{desc['fileName']} changed while sending")
                    self.conn.send(chunk)
                    self.check()
                    left -= len(chunk)
                    sent += len(chunk)
                    if time.monotonic() - shown > 0.2:
                        shown = time.monotonic()
                        emit("progress", id=self.id, sent=sent, total=total)
            finally:
                if stream:
                    stream.close()
            result = self.conn.getresponse()
            result.read(MAX_JSON)
            if result.status not in (200, 204):
                raise Problem(f"it refused a file (error {result.status})")
        self.session = ""
        emit("progress", id=self.id, sent=total, total=total)
        emit("done", id=self.id)

    def tell_cancel(self):
        if not self.session or self.refused:
            return
        try:
            conn = connect(self.peer, 3)
            post(conn, "cancel?" + urllib.parse.urlencode({"sessionId": self.session}))
            conn.close()
        except (OSError, http.client.HTTPException, Problem):
            pass


class Incoming:
    """One sender's request, from its prompt to its last file."""

    def __init__(self, ip, sender, files):
        self.ip, self.sender, self.files = ip, sender, files   # files: {id: description}
        self.id = secrets.token_urlsafe(16)
        self.tokens = {fid: secrets.token_urlsafe(16) for fid in files}
        self.total = sum(f["size"] for f in files.values())
        self.decided = threading.Event()
        self.accepted = False
        self.over = False
        self.got = 0
        self.paths = {}        # id -> finished file
        self.busy = set()
        self.touched = time.monotonic()
        self.shown = 0.0
        self.folder = None


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 30

    def log_message(self, *args):
        pass

    def log_request(self, code="-", size="-"):
        trace("http from", self.client_address[0], self.requestline.split("?")[0], "->", int(code))

    def reply(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        if status != 204:
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
        # One request per connection: an unread body can't be taken for the next.
        self.send_header("Connection", "close")
        self.close_connection = True
        self.end_headers()
        if data and status != 204:
            self.wfile.write(data)

    def json_body(self):
        try:
            if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
                raw = bytearray()
                while n := int(self.rfile.readline(1024).split(b";")[0], 16):
                    if n < 0 or len(raw) + n > MAX_JSON:
                        return None
                    raw += self.rfile.read(n)
                    self.rfile.readline(1024)
                self.rfile.readline(1024)
            else:
                length = int(self.headers.get("Content-Length", ""))
                if not 0 <= length <= MAX_JSON:
                    return None
                raw = self.rfile.read(length)
            data = json.loads(raw)
            return data if isinstance(data, dict) else None
        except ValueError:
            return None

    def gone(self):
        """Whether the sender hung up while waiting for the answer."""
        if not select.select([self.connection], [], [], 0)[0]:
            return False
        self.connection.settimeout(0.2)
        try:
            return self.connection.recv(1) == b""
        except (TimeoutError, ssl.SSLWantReadError):
            return False
        except OSError:
            return True
        finally:
            self.connection.settimeout(self.timeout)

    def do_GET(self):
        if urllib.parse.urlparse(self.path).path == API + "info":
            self.reply(200, self.server.bridge.info())
        else:
            self.reply(404)

    def do_POST(self):
        url = urllib.parse.urlparse(self.path)
        query = {k: v[0] for k, v in urllib.parse.parse_qs(url.query).items()}
        route = url.path[len(API):] if url.path.startswith(API) else ""
        action = {"register": self.register, "prepare-upload": self.prepare, "upload": self.upload,
                  "cancel": self.cancel}.get(route)
        try:
            if action:
                action(query)
            else:
                self.reply(404)
        except (OSError, http.client.HTTPException) as e:
            log(f"{route} from {self.client_address[0]}: {e!r}")
            self.close_connection = True

    def register(self, query):
        data = self.json_body()
        peer = peer_info(data) if data else None
        if not peer:
            return self.reply(400)
        self.server.bridge.saw(peer, self.client_address[0])
        self.reply(200, self.server.bridge.info())

    def prepare(self, query):
        bridge, ip = self.server.bridge, self.client_address[0]
        data = self.json_body()
        try:
            sender = peer_info(data["info"])
            files = {}
            for fid, f in data["files"].items():
                size = f["size"]
                if type(size) is not int or not 0 <= size < 1 << 50:
                    raise ValueError(size)
                preview = f.get("preview")
                files[str(fid)] = {"name": file_name(f["fileName"]), "size": size, "type": str(f.get("fileType", "")),
                                   "preview": preview if isinstance(preview, str) else None}
            if not sender or not 0 < len(files) <= MAX_FILES:
                raise ValueError("no sender or files")
        except (KeyError, TypeError, ValueError, AttributeError):
            return self.reply(400)
        request = Incoming(ip, sender, files)
        only = next(iter(files.values()))
        message = only["preview"] if len(files) == 1 and only["type"].startswith("text") else None
        refusal = bridge.offer(request, message)
        if refusal:
            return self.reply(refusal)
        deadline = time.monotonic() + bridge.prompt_for
        while not request.decided.wait(0.3):
            if self.gone() or time.monotonic() > deadline:
                if bridge.withdraw(request):
                    return self.reply(403)
        if not request.accepted:
            return self.reply(403)
        if message is not None:
            self.reply(204)
            return bridge.took_message(request, message)
        self.reply(200, {"sessionId": request.id, "files": request.tokens})

    def upload(self, query):
        bridge = self.server.bridge
        fid = query.get("fileId", "")
        request = bridge.claim(query.get("sessionId", ""), fid, query.get("token", ""), self.client_address[0])
        if not request:
            return self.reply(403)
        size = request.files[fid]["size"]
        part = None
        try:
            try:
                length = int(self.headers.get("Content-Length", ""))
            except ValueError:
                length = -1
            # (Chunked bodies have no length; the declared size bounds them too.)
            chunked = self.headers.get("Transfer-Encoding", "").lower() == "chunked"
            if not chunked and length != size:
                raise Problem("a file isn't the size it was announced as")
            part = request.folder / f".{secrets.token_hex(8)}.part"
            with open(part, "xb") as f:
                for chunk in self.chunks(size, chunked):
                    f.write(chunk)
                    if not bridge.progress(request, len(chunk)):
                        raise Problem("cancelled")
            target = bridge.keep(request, fid, part)
        except (OSError, Problem, ValueError) as e:
            if part:
                part.unlink(missing_ok=True)
            bridge.fail(request, str(e) if isinstance(e, Problem) else "the transfer broke off")
            self.close_connection = True
            return self.reply(500)
        self.reply(200)
        bridge.finished(request, fid, target)

    def chunks(self, size, chunked):
        got = 0
        while True:
            if chunked:
                n = int(self.rfile.readline(1024).split(b";")[0], 16)
                if n < 0 or got + n > size:
                    raise Problem("a file is larger than announced")
                if n == 0:
                    break
            else:
                n = size - got
                if n == 0:
                    break
            while n:
                chunk = self.rfile.read1(min(CHUNK, n))
                if not chunk:
                    raise Problem("the transfer broke off")
                n -= len(chunk)
                got += len(chunk)
                yield chunk
            if chunked:
                self.rfile.readline(1024)
        if got != size:
            raise Problem("a file is shorter than announced")

    def cancel(self, query):
        self.server.bridge.cancelled_by_peer(query.get("sessionId", ""), self.client_address[0])
        self.reply(200)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, bridge, port, context):
        self.bridge, self.context = bridge, context
        self.slots = threading.BoundedSemaphore(32)
        super().__init__(("0.0.0.0", port), Handler)

    def get_request(self):
        sock, address = self.socket.accept()
        sock.settimeout(Handler.timeout)
        # The handshake happens on the first read, in the request's own thread.
        return self.context.wrap_socket(sock, server_side=True, do_handshake_on_connect=False), address

    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            return self.shutdown_request(request)
        super().process_request(request, address)

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            self.slots.release()

    def handle_error(self, request, address):
        log(f"request from {address[0]}: {sys.exc_info()[1]!r}")


class Bridge:
    def __init__(self, args):
        self.name, self.port = args.name, args.port
        self.dir = Path(args.dir)
        self.runtime = Path(args.runtime)
        self.multicast = not args.no_multicast
        self.probes = args.probe
        self.ip_command, self.tailscale = args.ip, args.tailscale
        self.prompt_for = args.prompt_timeout
        cert, key, self.fingerprint = identity(Path(args.state), args.openssl)
        global client_identity
        client_identity = (cert, key)
        self.context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self.context.load_cert_chain(cert, key)
        self.lock = threading.RLock()
        self.discovering = False
        self.visible = False
        self.server = None
        self.udp = None
        self.joined = []       # local addresses the multicast group was joined on
        self.devices = {}      # id -> peer + {ip, seen}
        self.sends = {}        # id -> Send
        self.waiting = {}      # id -> (files, urls, since): sends looking for their device
        self.known = {}        # (ip, port) -> when a device there last contacted or answered us
        self.request = None    # the one Incoming
        self.error = ""
        self.addresses = []
        self.wifi_off = False
        self.nmcli = args.nmcli
        self.last_state = None
        self.answered = {}     # ip -> when we last answered its announcement
        self.announced = self.probed = self.looked = 0.0
        self.pool = concurrent.futures.ThreadPoolExecutor(max_workers=16)
        self.probing = set()

    def info(self, announce=None):
        info = {"alias": self.name, "version": "2.1", "deviceModel": "Linux", "deviceType": "desktop",
                "fingerprint": self.fingerprint, "port": self.port, "protocol": "https", "download": False}
        return info if announce is None else {**info, "announce": announce}

    def looking(self):
        return self.discovering or bool(self.waiting)

    # ---- network ----
    def local_addresses(self):
        """IPv4 addresses of the interfaces multicast goes over."""
        try:
            out = subprocess.run([self.ip_command, "-j", "-4", "addr"], capture_output=True, timeout=5, check=True)
            return sorted(a["local"] for i in json.loads(out.stdout)
                          if i.get("operstate") != "DOWN" and not i.get("ifname", "lo").startswith(VIRTUAL)
                          for a in i.get("addr_info", []))
        except (OSError, subprocess.SubprocessError, ValueError, KeyError):
            return []

    def radio(self, *value):
        """NetworkManager's Wi-Fi switch: its state, or set it."""
        try:
            out = subprocess.run([self.nmcli, "radio", "wifi", *value], capture_output=True, text=True, timeout=10,
                                 check=True)
            return out.stdout.strip()
        except (OSError, subprocess.SubprocessError) as e:
            log(f"nmcli: {e}")
            return ""

    def gateways(self):
        """The router, which on a phone's hotspot is the phone: its multicast
        doesn't reach us. One address each, never a scan."""
        if not self.multicast:
            return []
        try:
            out = subprocess.run([self.ip_command, "-j", "-4", "route", "show", "default"],
                                 capture_output=True, timeout=5, check=True)
            return [r["gateway"] for r in json.loads(out.stdout)
                    if "gateway" in r and not r.get("dev", "").startswith(VIRTUAL)]
        except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
            return []

    def tailnet(self):
        """Addresses of the tailnet's online devices: multicast doesn't reach them."""
        if not self.tailscale:
            return []
        try:
            out = subprocess.run([self.tailscale, "status", "--json"], capture_output=True, timeout=5, check=True)
            peers = (json.loads(out.stdout).get("Peer") or {}).values()
            return [ip for p in peers if p.get("Online") for ip in p.get("TailscaleIPs", [])[:1]]
        except (OSError, subprocess.SubprocessError, ValueError, AttributeError):
            return []

    def open_udp(self):
        self.close_udp()
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            s.bind(("", self.port))
        except OSError as e:
            self.error = f"port {self.port} is in use"
            return log(f"udp: {e}")
        for address in self.addresses:
            try:
                s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
                             socket.inet_aton(GROUP) + socket.inet_aton(address))
            except OSError as e:
                log(f"multicast on {address}: {e}")
        s.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 1)
        s.settimeout(1)
        self.udp, self.joined = s, list(self.addresses)
        threading.Thread(target=self.listen_udp, args=(s,), daemon=True).start()

    def close_udp(self):
        if self.udp:
            self.udp.close()
        self.udp, self.joined = None, []

    def listen_udp(self, sock):
        while sock is self.udp:
            try:
                data, (ip, _) = sock.recvfrom(8192)
                message = json.loads(data)
                peer = peer_info(message)
            except TimeoutError:
                continue
            except OSError:
                return
            except ValueError:
                continue
            if not peer or peer["fingerprint"] == self.fingerprint:
                if not peer:
                    trace("udp from", ip, "unreadable:", data[:120])
                continue
            trace("udp from", ip, peer["name"], "announce" if message.get("announce") else "reply")
            self.saw(peer, ip)
            if message.get("announce") and time.monotonic() - self.answered.get(ip, 0) > 2:
                if len(self.answered) > 500:
                    self.answered.clear()
                self.answered[ip] = time.monotonic()
                self.pool.submit(self.answer, {**peer, "ip": ip})

    def multicast_send(self, announce):
        for address in self.joined:
            try:
                self.udp.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(address))
                self.udp.sendto(json.dumps(self.info(announce)).encode(), (GROUP, self.port))
                trace("announced on", address)
            except (OSError, AttributeError) as e:
                log(f"announce on {address}: {e}")

    def answer(self, peer):
        """Tell an announcing device we're here: over HTTP, else by multicast."""
        try:
            conn = connect(peer, 3)
            post(conn, "register", self.info())
            conn.close()
        except (OSError, http.client.HTTPException, Problem) as e:
            trace("couldn't register with", peer["ip"], repr(e), "- replying by multicast")
            with self.lock:
                if self.udp:
                    self.multicast_send(False)

    def probe(self, host, port):
        try:
            conn = connect({"ip": host, "port": port, "protocol": "https"}, 4)
            try:
                certificate = hashlib.sha256(conn.sock.getpeercert(binary_form=True)).hexdigest()
                status, body = post(conn, "register", self.info())
            finally:
                conn.close()
            data = json.loads(body) if status == 200 else None
            trace("asked", host, "->", status)
            if data:
                # The answer need not repeat the port or protocol we just used.
                peer = peer_info({"fingerprint": certificate.upper(), **data, "port": port, "protocol": "https"})
                if peer and peer["fingerprint"].lower() == certificate and certificate != self.fingerprint.lower():
                    self.saw(peer, host)
        except (OSError, http.client.HTTPException, Problem, ValueError, TypeError) as e:
            trace("asked", host, "->", repr(e))
        finally:
            with self.lock:
                self.probing.discard((host, port))

    def probe_all(self):
        targets = []
        for p in self.probes:
            host, _, port = p.partition(":")
            targets.append((host, int(port or self.port)))
        targets += [(ip, self.port) for ip in self.gateways() + self.tailnet()]
        now = time.monotonic()
        with self.lock:
            self.known = {t: at for t, at in self.known.items() if now - at < REMEMBER}
            targets += list(self.known)
        for target in targets:
            with self.lock:
                if target in self.probing:
                    continue
                self.probing.add(target)
            self.pool.submit(self.probe, *target)

    # ---- devices ----
    def saw(self, peer, ip):
        with self.lock:
            if peer["fingerprint"] == self.fingerprint:
                return
            if peer["protocol"] == "https" and (len(self.known) < MAX_DEVICES or (ip, peer["port"]) in self.known):
                self.known[ip, peer["port"]] = time.monotonic()
            if not self.looking():
                return
            did = "ls:" + peer["fingerprint"]
            old = self.devices.get(did)
            if not old and len(self.devices) >= MAX_DEVICES:
                return
            self.devices[did] = {**peer, "ip": ip, "seen": time.monotonic()}
            if not old or (old["name"], old["kind"]) != (peer["name"], peer["kind"]):
                emit("device", id=did, name=peer["name"], kind=peer["kind"])
            if did in self.waiting:
                files, urls, _ = self.waiting.pop(did)
                self.begin(did, files, urls)

    def forget(self, older_than=None):
        now = time.monotonic()
        for did, d in list(self.devices.items()):
            if did not in self.sends and (older_than is None or now - d["seen"] > older_than):
                del self.devices[did]
                emit("gone", id=did)

    # ---- sending ----
    def start_send(self, did, files, urls):
        with self.lock:
            if did in self.sends or did in self.waiting:
                return
            if did in self.devices:
                self.begin(did, files, urls)
            else:
                self.waiting[did] = (files, urls, time.monotonic())
                self.announced = self.probed = 0.0
                emit("waiting", id=did, pin="")
        self.tick()

    def begin(self, did, files, urls):
        send = self.sends[did] = Send(self, did, dict(self.devices[did]), files, urls)
        self.update()
        threading.Thread(target=send.run, daemon=True).start()

    def send_ended(self, send):
        with self.lock:
            self.sends.pop(send.id, None)
            if send.id in self.devices:
                self.devices[send.id]["seen"] = time.monotonic()
        self.update()

    # ---- receiving ----
    def offer(self, request, message):
        """An HTTP status refusing the request, or None once the user is asked."""
        with self.lock:
            if not self.visible:
                return 403
            if self.request:
                return 409
            self.request = request
            items = [] if message is not None else [{"name": f["name"], "size": f["size"]} for f in request.files.values()]
            emit("incoming", req=request.id, **{"from": request.sender["name"]}, model="", files=items,
                 bytes=request.total, urls=[] if message is None else [message[:200]], timeout=self.prompt_for, pin="")
        return None

    def withdraw(self, request):
        """Whether the request was still unanswered, and is now dropped."""
        with self.lock:
            if request.decided.is_set():
                return False
            request.over = True
            request.decided.set()
            self.request = None
            emit("withdrawn", req=request.id)
        self.update()
        return True

    def decide(self, req, accept):
        with self.lock:
            request = self.request
            if not request or request.id != req or request.decided.is_set():
                if accept:
                    emit("withdrawn", req=req)
                return
            if accept:
                try:
                    self.dir.mkdir(parents=True, exist_ok=True)
                    if request.total > shutil.disk_usage(self.dir).free:
                        raise OSError("not enough disk space")
                    request.folder = self.dir / secrets.token_hex(8)
                    request.folder.mkdir(mode=0o700)
                except OSError as e:
                    self.request = None
                    emit("receive_failed", req=req, why=str(e))
                    request.decided.set()
                    return
                request.accepted = True
                request.touched = time.monotonic()
                emit("receiving", req=req, p=0)
            else:
                self.request = None
            request.decided.set()
        self.update()

    def took_message(self, request, message):
        with self.lock:
            if request.over:
                return
            request.over = True
            self.request = None
            text = message.strip()
            if text.startswith(("http://", "https://")) and len(text.split()) == 1:
                emit("received", req=request.id, paths=[], urls=[text])
            else:
                emit("received", req=request.id, paths=[], urls=[], text=message)
        self.update()

    def claim(self, session, fid, token, ip):
        with self.lock:
            r = self.request
            if (not r or not r.accepted or r.over or ip != r.ip or fid not in r.tokens or fid in r.paths
                    or fid in r.busy or not secrets.compare_digest(session.encode(), r.id.encode())
                    or not secrets.compare_digest(token.encode(), r.tokens[fid].encode())):
                return None
            r.busy.add(fid)
            r.touched = time.monotonic()
            return r

    def progress(self, request, n):
        with self.lock:
            if request.over:
                return False
            request.got += n
            request.touched = time.monotonic()
            if request.touched - request.shown > 0.2:
                request.shown = request.touched
                emit("receiving", req=request.id, p=request.got * 100 // max(request.total, 1))
        return True

    def keep(self, request, fid, part):
        """Gives a finished upload its name. Locked: two files may share one."""
        with self.lock:
            target = free_path(request.folder, request.files[fid]["name"])
            part.rename(target)
            return target

    def finished(self, request, fid, path):
        with self.lock:
            if request.over:
                return
            request.busy.discard(fid)
            request.paths[fid] = str(path)
            request.touched = time.monotonic()
            if len(request.paths) < len(request.files):
                return
            request.over = True
            self.request = None
            emit("received", req=request.id, paths=list(request.paths.values()), urls=[])
        self.update()

    def fail(self, request, why):
        with self.lock:
            if request.over:
                return
            request.over = True
            request.decided.set()
            if self.request is request:
                self.request = None
            emit("receive_failed", req=request.id, why=why)
            if request.folder:
                shutil.rmtree(request.folder, ignore_errors=True)
        self.update()

    def cancelled_by_peer(self, session, ip):
        with self.lock:
            r = self.request
            if r and r.id == session and r.ip == ip:
                if not self.withdraw(r):
                    self.fail(r, "cancelled by the sender")
                return
            for send in self.sends.values():
                if session and send.session == session and send.peer["ip"] == ip:
                    send.cancel("cancelled on the other device")

    # ---- state ----
    def update(self):
        """Opens or closes the port as needed, and reports changes."""
        with self.lock:
            needed = self.looking() or self.visible or self.sends or self.request
            if needed and not self.server:
                try:
                    self.server = Server(self, self.port, self.context)
                    self.error = ""
                    threading.Thread(target=self.server.serve_forever, args=(0.2,), daemon=True).start()
                except OSError as e:
                    if not self.error:  # retried every tick: say it once
                        log(f"listen: {e}")
                    self.error = f"port {self.port} is in use"
            elif not needed and self.server:
                server, self.server = self.server, None
                server.shutdown()  # at once, so the port is free for the next one
                server.server_close()
            listening = self.multicast and (self.looking() or self.visible) and self.addresses
            if listening and (not self.udp or self.joined != self.addresses):
                self.open_udp()
            elif not listening and self.udp:
                self.close_udp()
            reason = self.error or ("" if self.addresses or self.probes or not self.multicast else "no network")
            state = {"available": not reason, "reason": reason, "visibility": "on" if self.visible else "off",
                     "radio": "up" if self.server else "off", "fix": "turn on Wi-Fi" if self.wifi_off else ""}
            if state != self.last_state:
                self.last_state = state
                emit("state", **state)

    def tick(self):
        now = time.monotonic()
        if now - self.looked > 3:
            self.looked = now
            addresses = self.local_addresses() if self.multicast else []
            # Only worth asking when there is no network to use.
            off = self.multicast and not addresses and self.radio() == "disabled"
            with self.lock:
                self.addresses, self.wifi_off = addresses, off
        with self.lock:
            for did, (_, _, since) in list(self.waiting.items()):
                if now - since > FIND_WITHIN:
                    del self.waiting[did]
                    emit("failed", id=did, why="not found: open LocalSend on the other device")
            # Visible counts too: where multicast doesn't get through, a phone
            # learns of us only because we contact it.
            wanted = self.looking() or self.visible
            announce = wanted and now - self.announced > ANNOUNCE_EVERY
            probing = wanted and now - self.probed > PROBE_EVERY
            if announce and self.udp:
                self.announced = now
                self.multicast_send(True)
            if probing:
                self.probed = now
            if self.discovering:
                self.forget(LOST_AFTER)
            r = self.request
            if r and r.accepted and now - r.touched > STALL:
                self.fail(r, "stalled")
        if probing:
            self.pool.submit(self.probe_all)
        self.update()

    def command(self, m):
        op = m.get("op")
        if op == "discover":
            with self.lock:
                self.discovering = bool(m["on"])
                self.announced = self.probed = 0.0
                if not self.looking():
                    self.forget()
            emit("looking", on=self.discovering)
        elif op == "visibility":
            with self.lock:
                self.visible = m["value"] != "off"
                r = self.request
                if not self.visible and r and not r.decided.is_set():
                    self.withdraw(r)
                self.announced = self.probed = 0.0
            self.update()
            with self.lock:
                if self.visible and self.udp:
                    self.multicast_send(True)
        elif op == "send":
            return self.start_send(m["id"], m.get("files", []), m.get("urls", []))
        elif op == "cancel":
            with self.lock:
                for did, send in self.sends.items():
                    if m.get("id") in (None, did):
                        send.cancel()
                for did in [d for d in self.waiting if m.get("id") in (None, d)]:
                    del self.waiting[did]
                    emit("cancelled", id=did)
        elif op in ("accept", "decline"):
            return self.decide(m["req"], op == "accept")
        elif op == "fix":
            if self.wifi_off:
                self.radio("on")
                self.looked = 0.0
        self.tick()

    def close(self):
        with self.lock:
            self.discovering = self.visible = False
            self.waiting.clear()
            sends = list(self.sends.values())
            for send in sends:
                send.cancel()
            if self.request and not self.withdraw(self.request):
                self.fail(self.request, "the hub stopped")
        deadline = time.monotonic() + 5
        while self.sends and time.monotonic() < deadline:
            time.sleep(0.05)
        self.update()
        self.pool.shutdown(wait=False, cancel_futures=True)

    def run(self, commands):
        def read():
            for line in commands:
                try:
                    self.command(json.loads(line))
                except Exception as e:  # one bad command mustn't take the backend down
                    log(f"bad command {line[:200]!r}: {e!r}")
            done.set()

        done = threading.Event()
        # What an earlier run left half-received.
        if self.dir.is_dir():
            for old in self.dir.iterdir():
                if old.is_dir() and not any(p for p in old.iterdir() if not p.name.endswith(".part")):
                    shutil.rmtree(old, ignore_errors=True)
        self.tick()
        threading.Thread(target=read, daemon=True).start()
        while not done.wait(0.5):
            self.tick()
        self.close()


def main():
    runtime = os.environ.get("XDG_RUNTIME_DIR", "/tmp")
    state = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    args = argparse.ArgumentParser(prog="coel-localsend")
    args.add_argument("--dir", required=True, help="where received files are put")
    args.add_argument("--name", default=socket.gethostname())
    args.add_argument("--port", type=int, default=PORT)
    args.add_argument("--state", default=os.path.join(state, "coel-share/localsend"))
    args.add_argument("--runtime", default=os.path.join(runtime, "coel-share"), help="coel-shared's text files")
    args.add_argument("--probe", action="append", default=[], metavar="HOST[:PORT]")
    args.add_argument("--no-multicast", action="store_true")
    args.add_argument("--openssl", default="openssl")
    args.add_argument("--ip", default="ip")
    args.add_argument("--nmcli", default="nmcli")
    args.add_argument("--tailscale", default="", help="the tailscale command; empty: don't probe the tailnet")
    args.add_argument("--prompt-timeout", type=int, default=60)
    args.add_argument("--watch", type=int, metavar="SECONDS",
                      help="diagnose discovery: search and be visible for that long, logging all traffic")
    args = args.parse_args()
    commands = sys.stdin
    if args.watch:
        trace.on = True

        def watch():
            yield '{"op": "visibility", "value": "on"}'
            yield '{"op": "discover", "on": true}'
            time.sleep(args.watch)

        commands = watch()
    Bridge(args).run(commands)


if __name__ == "__main__":
    main()
