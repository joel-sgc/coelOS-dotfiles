"""coel-localsend end to end: two backends on loopback, and hostile requests.

Multicast discovery is not covered (the sandbox has no network for it); the
devices find each other by probing, as over Tailscale.
"""

import hashlib
import http.client
import json
import queue
import shutil
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "modules/localsend/coel_localsend.py"
sys.path.insert(0, str(SCRIPT.parent))
import coel_localsend as ls  # noqa: E402


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Backend:
    def __init__(self, root, name, port, probe=None, prompt=20):
        self.root = Path(root) / name
        self.runtime = self.root / "runtime"
        self.runtime.mkdir(parents=True)
        command = [sys.executable, "-I", str(SCRIPT), "--dir", str(self.root / "in"), "--name", name,
                   "--port", str(port), "--state", str(self.root / "state"), "--runtime", str(self.runtime),
                   "--no-multicast", "--prompt-timeout", str(prompt)]
        if probe:
            command += ["--probe", f"127.0.0.1:{probe}"]
        self.proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.events = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.proc.stdout:
            self.events.put(json.loads(line))

    def send(self, **m):
        self.proc.stdin.write(json.dumps(m) + "\n")
        self.proc.stdin.flush()

    def expect(self, ev, timeout=20, **match):
        deadline, seen = time.monotonic() + timeout, []
        while time.monotonic() < deadline:
            try:
                m = self.events.get(timeout=max(0.01, deadline - time.monotonic()))
            except queue.Empty:
                break
            seen.append(m)
            if m["ev"] == ev and all(m.get(k) == v for k, v in match.items()):
                return m
        raise AssertionError(f"no {ev} {match}; got {seen}")

    def close(self):
        if self.proc.poll() is None:
            self.proc.stdin.close()
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                raise
        self.proc.stdout.close()


class TwoDevices(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        a, self.port = free_port(), free_port()
        self.bob = self.start("Bob", self.port)
        self.alice = self.start("Alice", a, probe=self.port)
        self.bob.send(op="visibility", value="on")
        self.bob.expect("state", visibility="on", radio="up")
        self.alice.send(op="discover", on=True)
        self.device = self.alice.expect("device", name="Bob")["id"]

    def start(self, *args, **kwargs):
        b = Backend(self.tmp.name, *args, **kwargs)
        self.addCleanup(b.close)
        return b

    def file(self, name, data):
        path = Path(self.tmp.name) / name
        path.write_bytes(data)
        return str(path)

    def test_files_arrive_intact_after_an_accept(self):
        big = bytes(range(256)) * 20000
        self.alice.send(op="send", id=self.device, files=[self.file("a.bin", big), self.file("empty", b"")], urls=[])
        asked = self.bob.expect("incoming")
        self.assertEqual(asked["from"], "Alice")
        self.assertEqual(sorted(f["name"] for f in asked["files"]), ["a.bin", "empty"])
        self.assertFalse((self.bob.root / "in").exists(), "nothing is written before an accept")
        self.bob.send(op="accept", req=asked["req"])
        got = self.bob.expect("received")
        self.assertEqual({Path(p).name: Path(p).read_bytes() for p in got["paths"]}, {"a.bin": big, "empty": b""})
        self.alice.expect("done", id=self.device)

    def test_a_decline_is_reported(self):
        self.alice.send(op="send", id=self.device, files=[self.file("a", b"x")], urls=[])
        self.bob.send(op="decline", req=self.bob.expect("incoming")["req"])
        self.alice.expect("declined", id=self.device)

    def test_links_and_copied_text_arrive_as_messages(self):
        self.alice.send(op="send", id=self.device, files=[], urls=["https://example.org/x"])
        asked = self.bob.expect("incoming")
        self.assertEqual((asked["files"], asked["urls"]), ([], ["https://example.org/x"]))
        self.bob.send(op="accept", req=asked["req"])
        self.assertEqual(self.bob.expect("received")["urls"], ["https://example.org/x"])
        self.alice.expect("done", id=self.device)
        text = self.alice.runtime / "text-10-00-00.txt"
        text.write_text("two words")
        self.alice.send(op="send", id=self.device, files=[str(text)], urls=[])
        self.bob.send(op="accept", req=self.bob.expect("incoming")["req"])
        self.assertEqual(self.bob.expect("received")["text"], "two words")

    def test_cancelling_a_waiting_send_withdraws_the_prompt(self):
        self.alice.send(op="send", id=self.device, files=[self.file("a", b"x")], urls=[])
        req = self.bob.expect("incoming")["req"]
        self.alice.send(op="cancel")
        self.alice.expect("cancelled", id=self.device)
        self.bob.expect("withdrawn", req=req)

    def test_a_visible_computer_makes_itself_known_without_searching(self):
        # Bob (from setUp) only listens; Carol is visible and never searches.
        self.bob.send(op="discover", on=True)
        self.bob.expect("looking", on=True)
        carol = self.start("Carol", free_port(), probe=self.port)
        carol.send(op="visibility", value="on")
        self.bob.expect("device", name="Carol")

    def test_a_send_waits_for_a_device_not_found_yet(self):
        self.alice.send(op="discover", on=False)
        self.alice.expect("looking", on=False)
        self.alice.send(op="send", id=self.device, files=[self.file("a", b"x")], urls=[])
        self.alice.expect("waiting", id=self.device)
        self.bob.send(op="accept", req=self.bob.expect("incoming")["req"])
        self.alice.expect("done", id=self.device)

    def test_a_device_that_contacted_us_is_asked_again(self):
        # Carol probes nobody: she only learns of Bob from his one message.
        port = free_port()
        carol = self.start("Carol", port)
        carol.send(op="discover", on=True)
        carol.expect("state", radio="up")
        bob = ls.connect({"ip": "127.0.0.1", "port": self.port, "protocol": "https"}, 5)
        bob.request("GET", "/api/localsend/v2/info")
        info = {**json.loads(bob.getresponse().read()), "port": self.port}
        bob.close()
        conn = ls.connect({"ip": "127.0.0.1", "port": port, "protocol": "https"}, 5)
        self.assertEqual(ls.post(conn, "register", info)[0], 200)
        conn.close()
        carol.expect("device", name="Bob")
        carol.send(op="discover", on=False)
        carol.expect("gone")
        carol.send(op="discover", on=True)
        carol.expect("device", name="Bob")

    def test_two_files_of_one_name_both_arrive(self):
        other = Path(self.tmp.name) / "d"
        other.mkdir()
        (other / "same").write_bytes(b"2")
        self.alice.send(op="send", id=self.device, files=[self.file("same", b"1"), str(other / "same")], urls=[])
        self.bob.send(op="accept", req=self.bob.expect("incoming")["req"])
        paths = self.bob.expect("received")["paths"]
        self.assertEqual(sorted(Path(p).read_bytes() for p in paths), [b"1", b"2"])

    def test_a_device_with_another_certificate_is_refused(self):
        with self.assertRaises(ls.Problem):
            ls.connect({"ip": "127.0.0.1", "port": self.port, "protocol": "https", "fingerprint": "AB" * 32}, 5)


class NoNetwork(unittest.TestCase):
    def test_a_switched_off_radio_is_offered_and_switched_on(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            ip, nmcli, on = tmp / "ip", tmp / "nmcli", tmp / "on"
            ip.write_text("#!/bin/sh\necho '[]'\n")
            nmcli.write_text(f"#!/bin/sh\nif [ \"$3\" = on ]; then : > {on}; elif [ -e {on} ]; then echo enabled; "
                             "else echo disabled; fi\n")
            for script in (ip, nmcli):
                script.write_text(script.read_text().replace("#!/bin/sh", "#!" + shutil.which("sh")))
                script.chmod(0o755)
            command = [sys.executable, "-I", str(SCRIPT), "--dir", str(tmp / "in"), "--state", str(tmp / "state"),
                       "--port", str(free_port()), "--ip", str(ip), "--nmcli", str(nmcli)]
            b = Backend.__new__(Backend)
            b.proc = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            b.events = queue.Queue()
            threading.Thread(target=b.read, daemon=True).start()
            try:
                b.expect("state", available=False, reason="no network", fix="turn on Wi-Fi")
                self.assertFalse(on.exists(), "only on request")
                b.send(op="fix")
                b.expect("state", fix="")
                self.assertTrue(on.exists())
            finally:
                b.close()


class DemandingReceiver(unittest.TestCase):
    """The phone app asks for the caller's certificate."""

    def test_our_certificate_is_shown(self):
        with tempfile.TemporaryDirectory() as tmp:
            ours = ls.identity(Path(tmp) / "ours", "openssl")
            theirs = ls.identity(Path(tmp) / "theirs", "openssl")
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.load_cert_chain(*theirs[:2])
            context.verify_mode = ssl.CERT_REQUIRED
            context.load_verify_locations(ours[0])
            listener = socket.create_server(("127.0.0.1", 0))
            self.addCleanup(listener.close)
            shown = []

            def serve():
                with context.wrap_socket(listener.accept()[0], server_side=True) as s:
                    shown.append(hashlib.sha256(s.getpeercert(binary_form=True)).hexdigest().upper())
                    s.recv(1)

            thread = threading.Thread(target=serve, daemon=True)
            thread.start()
            self.addCleanup(setattr, ls, "client_identity", None)
            ls.client_identity = ours[:2]
            peer = {"ip": "127.0.0.1", "port": listener.getsockname()[1], "protocol": "https", "fingerprint": theirs[2]}
            conn = ls.connect(peer, 5)
            conn.sock.sendall(b"x")
            thread.join(5)
            conn.close()
            self.assertEqual(shown, [ours[2]])


class HostileSender(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.port = free_port()
        self.bob = Backend(tmp.name, "Bob", self.port, prompt=3)
        self.addCleanup(self.bob.close)
        self.bob.send(op="visibility", value="on")
        self.bob.expect("state", visibility="on", radio="up")

    def post(self, path, body=b"", headers=None, answer=None):
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        context.check_hostname, context.verify_mode = False, ssl.CERT_NONE
        conn = http.client.HTTPSConnection("127.0.0.1", self.port, context=context, timeout=20)
        self.addCleanup(conn.close)
        conn.request("POST", "/api/localsend/v2/" + path, body=body, headers=headers or {})
        if answer:
            answer()
        r = conn.getresponse()
        return r.status, r.read()

    def prepare(self, files, accept=True):
        result = {}

        def respond():
            req = self.bob.expect("incoming")
            result["asked"] = req
            self.bob.send(op="accept" if accept else "decline", req=req["req"])

        body = json.dumps({"info": {"alias": "Mallory", "fingerprint": "m"}, "files": files}).encode()
        status, data = self.post("prepare-upload", body, answer=respond)
        return status, json.loads(data) if data else None, result["asked"]

    def test_file_names_stay_inside_the_folder(self):
        names = ["../../../etc/passwd", "..", "a\\..\\..\\b", "/abs/olute", "x" * 400 + ".txt"]
        status, session, asked = self.prepare({str(i): {"fileName": n, "size": 1} for i, n in enumerate(names)})
        self.assertEqual(status, 200)
        for fid, token in session["files"].items():
            self.assertEqual(self.post(f"upload?sessionId={session['sessionId']}&fileId={fid}&token={token}", b"y")[0], 200)
        paths = [Path(p) for p in self.bob.expect("received")["paths"]]
        staging = (self.bob.root / "in").resolve()
        for p in paths:
            self.assertEqual(p.resolve().parent.parent, staging)
            self.assertLessEqual(len(p.name.encode()), 200)
        self.assertIn("passwd", [p.name for p in paths])

    def test_a_wrong_token_or_size_is_refused(self):
        status, session, _ = self.prepare({"f": {"fileName": "a", "size": 3}})
        sid, token = session["sessionId"], session["files"]["f"]
        self.assertEqual(self.post(f"upload?sessionId={sid}&fileId=f&token=nope", b"abc")[0], 403)
        self.assertEqual(self.post(f"upload?sessionId={sid}&fileId=f&token={token}", b"abcdef")[0], 500)
        self.bob.expect("receive_failed")
        self.assertEqual(self.post(f"upload?sessionId={sid}&fileId=f&token={token}", b"abc")[0], 403)
        self.assertEqual([p for p in (self.bob.root / "in").rglob("*") if p.is_file()], [])

    def test_a_chunked_body_cannot_outgrow_its_size(self):
        _, session, _ = self.prepare({"f": {"fileName": "a", "size": 3}})
        query = f"sessionId={session['sessionId']}&fileId=f&token={session['files']['f']}"
        status, _ = self.post(f"upload?{query}", b"6\r\nabcdef\r\n0\r\n\r\n", {"Transfer-Encoding": "chunked"})
        self.assertEqual(status, 500)

    def test_a_chunked_register_is_understood(self):
        self.bob.send(op="discover", on=True)
        self.bob.expect("looking", on=True)
        body = json.dumps({"alias": "Phone", "fingerprint": "p"}).encode()
        framed = b"%x\r\n%s\r\n0\r\n\r\n" % (len(body), body)
        self.assertEqual(self.post("register", framed, {"Transfer-Encoding": "chunked"})[0], 200)
        self.bob.expect("device", name="Phone")

    def test_nothing_without_an_accept(self):
        self.assertEqual(self.prepare({"f": {"fileName": "a", "size": 1}}, accept=False)[0], 403)
        self.assertEqual(self.post("upload?sessionId=x&fileId=f&token=y", b"a")[0], 403)
        body = json.dumps({"info": {"alias": "M", "fingerprint": "m"}, "files": {"f": {"fileName": "a", "size": 1}}})
        status, _ = self.post("prepare-upload", body.encode())  # unanswered
        self.assertEqual(status, 403)
        self.bob.expect("withdrawn")

    def test_bad_requests_and_hidden_computers(self):
        for body in (b"junk", b"[]", b'{"info": {}, "files": {}}',
                     b'{"info": {"alias": "M", "fingerprint": "m"}, "files": {"f": {"fileName": "a", "size": -1}}}'):
            self.assertEqual(self.post("prepare-upload", body)[0], 400, body)
        self.bob.send(op="discover", on=True)
        self.bob.send(op="visibility", value="off")
        self.bob.expect("state", visibility="off")
        body = json.dumps({"info": {"alias": "M", "fingerprint": "m"}, "files": {"f": {"fileName": "a", "size": 1}}})
        self.assertEqual(self.post("prepare-upload", body.encode())[0], 403)
        # Nothing listens once it is neither looking nor visible.
        self.bob.send(op="discover", on=False)
        self.bob.expect("state", radio="off")
        time.sleep(0.5)
        with self.assertRaises(OSError):
            self.post("register", b"{}")


if __name__ == "__main__":
    unittest.main()
