"""coel-shared (modules/share): the hub against a fake backend and fake clipboard / file chooser."""

import asyncio
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "modules", "share"))

import coel_shared as hubmod  # noqa: E402


class Helpers(unittest.TestCase):
    def test_one_id_whatever_the_apostrophe(self):
        self.assertEqual(hubmod.device_id("Test’s  Phone"), hubmod.device_id("test's phone"))

    def test_what_is_sent(self):
        self.assertEqual(hubmod.what([{"name": "a.JPG"}, {"name": "b.heic"}]), "2 photos")
        self.assertEqual(hubmod.what([{"name": "a.pdf"}]), "1 file")
        self.assertEqual(hubmod.what([], ["http://x"]), "link")

    def test_a_senders_name_cannot_leave_the_folder(self):
        for name in ("../../etc", "..", "/abs", "a\x00b\n", ""):
            safe = hubmod.safe_name(name)
            self.assertNotIn("/", safe)
            self.assertFalse(safe.startswith("."), safe)
            self.assertTrue(safe)
        self.assertLessEqual(len(hubmod.safe_name("é" * 500).encode()), 120)

    def test_nothing_is_overwritten(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            (d / "a.jpg").write_text("x")
            (d / "a (2).jpg").write_text("x")
            self.assertEqual(hubmod.unique(d, "a.jpg").name, "a (3).jpg")
            os.symlink("/nowhere", d / "link")
            self.assertEqual(hubmod.unique(d, "link").name, "link (2)")


class UI:
    def __init__(self, reader, writer):
        self.reader, self.writer, self.seen = reader, writer, []

    def say(self, **m):
        self.writer.write((json.dumps(m) + "\n").encode())

    async def until(self, ev, **match):
        """The next `ev` message whose fields match."""
        while True:
            line = await asyncio.wait_for(self.reader.readline(), 5)
            if not line:
                raise AssertionError("hub closed the connection")
            m = json.loads(line)
            self.seen.append(m)
            if m["ev"] == ev and all(m.get(k) == v for k, v in match.items()):
                return m


class HubTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.d = Path(self.tmp.name)
        self.log = self.d / "backend.log"
        (self.d / "clip.json").write_text(json.dumps({"types": ["text/plain"], "data": "https://example.org/"}))
        (self.d / "paste.py").write_text(
            "import json, sys\n"
            f"c = json.load(open({str(self.d / 'clip.json')!r}))\n"
            "print('\\n'.join(c['types']) if '--list-types' in sys.argv else c['data'], end='')\n")
        (self.d / "copy.py").write_text(f"import sys\nopen({str(self.d / 'copied')!r}, 'w').write(sys.stdin.read())\n")
        (self.d / "pick.py").write_text(
            f"import os, sys\np = {str(self.d / 'picked')!r}\n"
            "if not os.path.exists(p): sys.exit(1)\nprint(open(p).read())\n")
        await self.start()

    async def start(self):
        py = sys.executable
        config = {
            "downloads": str(self.d / "Shared"), "screenshots": str(self.d / "shots"),
            "backends": {"airdrop": [py, os.path.join(HERE, "fake_backend.py"), str(self.log)]},
            "commands": {k: [py, str(self.d / f"{k}.py")] for k in ("paste", "copy", "pick")},
        }
        self.hub = hubmod.Hub(config, self.d / "state", self.d / "run")
        path = str(self.d / "s")
        self.server = await asyncio.start_unix_server(self.hub.client, path=path)
        self.runners = [asyncio.create_task(b.run()) for b in self.hub.backends.values()]
        self.ui = UI(*await asyncio.open_unix_connection(path))
        while not self.hub.backends["airdrop"].available:
            await asyncio.sleep(0.02)

    async def stop(self):
        self.ui.writer.close()
        self.server.close()
        for t in self.runners:
            t.cancel()
        for b in self.hub.backends.values():
            await b.stop()
        await asyncio.sleep(0.05)

    async def asyncTearDown(self):
        await self.stop()
        self.tmp.cleanup()

    def commands(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    async def command(self, op):
        for _ in range(250):
            for c in self.commands():
                if c["op"] == op:
                    return c
            await asyncio.sleep(0.02)
        raise AssertionError(f"the backend never got {op}")

    async def discover(self):
        self.ui.say(op="discover", on=True)
        return await self.ui.until("device", id="d:shy")

    def payload(self, url="http://ok"):
        return {"kind": "link", "title": "link", "text": url}

    async def test_hello_says_what_is_off(self):
        self.ui.say(op="hello")
        m = await self.ui.until("networks")
        self.assertEqual(m["off"], {"localsend": "not built", "quickshare": "not built"})
        self.assertEqual((await self.ui.until("sources"))["clipboard"]["kind"], "link")

    async def test_send_to_a_discovered_device(self):
        await self.discover()
        self.ui.say(op="send", to=["d:test's phone"], via={"d:test's phone": "airdrop"}, payload=self.payload())
        await self.ui.until("progress", p=50)
        done = await self.ui.until("done")
        self.assertEqual((done["name"], done["via"], done["what"]), ("Test’s Phone", "airdrop", "link"))
        self.assertEqual((await self.command("send"))["urls"], ["http://ok"])

    async def test_declined_and_unknown_targets(self):
        await self.discover()
        self.ui.say(op="send", to=["d:shy", "d:ghost"], via={"d:shy": "airdrop"}, payload=self.payload())
        # The unknown one fails at once; the other is declined by the backend.
        self.assertEqual((await self.ui.until("failed"))["to"], "d:ghost")
        self.assertEqual((await self.ui.until("declined"))["to"], "d:shy")

    async def test_text_is_sent_as_a_file(self):
        await self.discover()
        self.ui.say(op="send", to=["d:shy"], via={"d:shy": "airdrop"},
                    payload={"kind": "text", "title": "clipboard", "text": "hello"})
        sent = await self.command("send")
        self.assertEqual(Path(sent["files"][0]).read_text(), "hello")

    async def test_a_stranger_vanishes_but_your_device_stays(self):
        await self.discover()
        self.ui.say(op="own", id="d:shy", own=True)
        await self.ui.until("device", id="d:shy", own=True)
        self.ui.say(op="discover", on=False)
        await self.ui.until("device", id="d:shy", here=False)
        self.assertEqual(list(self.hub.devices), ["d:shy"])

    async def test_your_devices_survive_a_restart_and_can_still_be_sent_to(self):
        await self.discover()
        self.ui.say(op="own", id="d:shy", own=True)
        await self.ui.until("device", id="d:shy", own=True)
        await self.stop()
        self.log.unlink()
        await self.start()
        self.ui.say(op="hello")
        m = await self.ui.until("device", id="d:shy")
        self.assertEqual((m["own"], m["here"], m["via"]), (True, False, ["airdrop"]))
        self.ui.say(op="send", to=["d:shy"], via={"d:shy": "airdrop"}, payload=self.payload())
        self.assertEqual((await self.command("send"))["id"], "f:shy")

    async def test_incoming_waits_for_the_user_then_is_filed_safely(self):
        self.ui.say(op="visibility", net="airdrop", value="everyone")
        req = await self.ui.until("incoming")
        await asyncio.sleep(0.2)
        self.assertNotIn("accept", [c["op"] for c in self.commands()])
        folder = self.d / "Shared" / "EvilName"
        folder.mkdir(parents=True)
        (folder / "a.jpg").write_text("old")
        self.ui.say(op="accept", id=req["id"], own=False)
        got = await self.ui.until("received")
        self.assertEqual(got["path"], str(folder))
        self.assertEqual((folder / "a.jpg").read_text(), "old")
        self.assertEqual((folder / "a (2).jpg").read_text(), "new")

    async def test_your_own_device_still_has_to_ask(self):
        self.hub.own["../../Evil/Name"] = {"kind": "phone", "ids": {}}
        self.ui.say(op="visibility", net="airdrop", value="everyone")
        self.assertTrue((await self.ui.until("incoming"))["own"])
        await asyncio.sleep(0.2)
        self.assertNotIn("accept", [c["op"] for c in self.commands()])

    async def test_declining(self):
        self.ui.say(op="visibility", net="airdrop", value="everyone")
        req = await self.ui.until("incoming")
        self.ui.say(op="decline", id=req["id"])
        self.assertEqual((await self.command("decline"))["req"], "1")

    async def test_nothing_unaccepted_is_filed_or_copied(self):
        self.ui.say(op="visibility", net="airdrop", value="sneak")
        await self.ui.until("incoming")
        await asyncio.sleep(0.3)
        self.assertFalse((self.d / "copied").exists())

    async def test_an_accepted_link_is_copied(self):
        self.ui.say(op="visibility", net="airdrop", value="link")
        req = await self.ui.until("incoming")
        self.ui.say(op="accept", id=req["id"])
        self.assertEqual((await self.ui.until("received"))["link"], "https://example.org/x")
        self.assertEqual((self.d / "copied").read_text(), "https://example.org/x")

    async def test_clipboard_payloads(self):
        async def clip(types, data):
            (self.d / "clip.json").write_text(json.dumps({"types": types, "data": data}))
            self.ui.say(op="payload", **{"from": "clipboard"})
            return (await self.ui.until("payload"))["payload"]

        self.assertEqual((await clip(["text/plain"], "https://example.org/a"))["kind"], "link")
        self.assertEqual((await clip(["text/plain"], "see https://example.org"))["kind"], "text")
        f = self.d / "my file.pdf"
        f.write_text("12345")
        p = await clip(["text/uri-list", "text/plain"], "file://" + str(f).replace(" ", "%20"))
        self.assertEqual([(i["name"], i["size"]) for i in p["items"]], [("my file.pdf", 5)])

    async def test_an_empty_clipboard_opens_the_chooser_and_add_appends(self):
        (self.d / "clip.json").write_text(json.dumps({"types": [], "data": ""}))
        a, b = self.d / "a.txt", self.d / "b.txt"
        a.write_text("a")
        b.write_text("b")
        (self.d / "picked").write_text(str(a))
        self.ui.say(op="payload", **{"from": "clipboard"})
        await self.ui.until("picking", on=True)
        self.assertEqual((await self.ui.until("payload"))["payload"]["title"], "1 file")
        (self.d / "picked").write_text(str(b))
        self.ui.say(op="payload", **{"from": "add"})
        self.assertEqual((await self.ui.until("payload"))["payload"]["title"], "2 files")
        (self.d / "picked").unlink()   # cancelled
        self.ui.say(op="payload", **{"from": "add"})
        self.assertEqual(len((await self.ui.until("payload"))["payload"]["items"]), 2)

    async def test_discovery_stops_when_the_ui_goes(self):
        await self.discover()
        self.ui.writer.close()
        for _ in range(100):
            if {"op": "discover", "on": False} in self.commands():
                return
            await asyncio.sleep(0.02)
        self.fail("discovery was left on")

    async def test_a_dying_backend_fails_its_sends(self):
        await self.discover()
        phone = "d:test's phone"
        self.ui.say(op="send", to=[phone], via={phone: "airdrop"}, payload=self.payload("http://crash"))
        self.assertEqual((await self.ui.until("failed"))["why"], "backend stopped")
        off = (await self.ui.until("networks"))["off"]
        self.assertEqual(off["airdrop"], "not running")


if __name__ == "__main__":
    unittest.main()
