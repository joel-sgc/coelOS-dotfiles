"""coel-lan (modules/lan): reading arp-scan, keeping the last scan per network,
names, and a whole hello -> scan -> name run with a stand-in arp-scan."""
import io
import json
import os
import stat
import sys
import tempfile
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "lan"))
import coel_lan as lan  # noqa: E402

SCAN = (
    "192.168.1.12\ta4:c3:f0:5e:12:8b\tIntel\t0.4\n"
    "192.168.1.1\t50:c7:bf:3a:91:0e\tTP-Link\t2.5\n"
    "192.168.1.31\t9e:41:0b:c2:57:3a\t(Unknown: locally administered)\t48.2\n"
    "192.168.1.1\t50:c7:bf:3a:91:0e\tTP-Link\t3.0\n"      # a duplicate answer
    "Starting arp-scan 1.10.0 with 256 hosts\n"
)


class Parsing(unittest.TestCase):
    def test_sorted_by_address_without_duplicates_or_noise(self):
        hosts = lan.parse_scan(SCAN)
        self.assertEqual([h["ip"] for h in hosts], ["192.168.1.1", "192.168.1.12", "192.168.1.31"])
        self.assertEqual(hosts[0]["ping"], 2.5)

    def test_unknown_vendor_is_empty(self):
        self.assertEqual(lan.parse_scan(SCAN)[2]["vendor"], "")

    def test_randomised_macs(self):
        self.assertTrue(lan.randomised("9e:41:0b:c2:57:3a"))
        self.assertFalse(lan.randomised("50:c7:bf:3a:91:0e"))

    def test_short_addresses(self):
        self.assertEqual([lan.short("192.168.1.77", 24), lan.short("10.0.3.77", 16), lan.short("10.1.2.3", 8)],
                         [".77", ".3.77", ".1.2.3"])

    def test_network_key_prefers_the_gateway_mac(self):
        self.assertEqual(lan.net_key("50:C7:BF:3A:91:0E", "LUC"), "50-c7-bf-3a-91-0e")
        self.assertEqual(lan.net_key(None, "Café Wi-Fi"), "caf-wi-fi")

    def test_magic_packet(self):
        p = lan.magic_packet("aa:bb:cc:dd:ee:ff")
        self.assertEqual((len(p), p[:6], p[6:12]), (102, b"\xff" * 6, bytes.fromhex("aabbccddeeff")))


class Merging(unittest.TestCase):
    def found(self, *macs):
        return [{"ip": "192.168.1.%d" % (i + 2), "mac": m, "vendor": "", "ping": 3} for i, m in enumerate(macs)]

    def test_first_scan_is_nothing_new(self):
        hosts = lan.merge({}, self.found("aa", "bb"), "me", 100, True)
        self.assertEqual([h["fresh"] for h in hosts.values()], [False, False])

    def test_a_newcomer_stays_new_and_the_missing_become_gone(self):
        hosts = lan.merge({}, self.found("aa", "bb"), "me", 100, True)
        hosts = lan.merge(hosts, self.found("aa", "cc"), "me", 200, False)
        self.assertTrue(hosts["cc"]["fresh"])
        self.assertFalse(hosts["bb"]["up"])
        self.assertEqual((hosts["aa"]["first"], hosts["aa"]["last"]), (100, 200))
        hosts = lan.merge(hosts, self.found("aa", "cc"), "me", 300, False)
        self.assertTrue(hosts["cc"]["fresh"])    # until you name it


class Helper(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        lan.CONFIG = os.path.join(self.dir, "lan.json")
        lan.CACHE = os.path.join(self.dir, "cache")
        arp = os.path.join(self.dir, "arp-scan")
        with open(arp, "w") as f:
            f.write("#!/bin/sh\nprintf '%s' '%s'\n" % (SCAN.replace("'", ""), ""))
        os.chmod(arp, os.stat(arp).st_mode | stat.S_IXUSR)
        lan.ARP_SCAN = arp
        lan.resolve = lambda ip: ("pi-hole", "dns") if ip.endswith(".12") else None
        self.out = io.StringIO()
        self.h = lan.Helper(self.out)
        self.h.net = {"iface": "wlan0", "cidr": "192.168.1.0/24", "prefix": 24, "ip": "192.168.1.40", "mac": "ee:ee:ee:ee:ee:01",
                      "gw": "192.168.1.1", "gwmac": "50:c7:bf:3a:91:0e", "name": "LUC", "key": "50-c7", "hostname": "coel", "known": []}

    def events(self):
        return [json.loads(x) for x in self.out.getvalue().splitlines()]

    def wait_scan(self):
        for _ in range(100):
            if not self.h.busy.is_set():
                return
            time.sleep(0.05)
        self.fail("scan never finished")

    def test_an_untrusted_network_is_not_scanned_unless_asked_once(self):
        self.h.scan()
        self.assertEqual(self.events()[0]["ev"], "scanfail")
        self.out.seek(0)
        self.out.truncate(0)
        self.h.scan(once=True)
        self.wait_scan()
        self.assertFalse(os.path.exists(self.h.cache_path()), "a one-off scan must not be remembered")
        done = [e for e in self.events() if e["ev"] == "hosts"][0]
        self.assertEqual(len(done["hosts"]), 4)   # three found + this computer

    def test_trusted_scan_is_cached_and_named(self):
        lan.write_json(lan.CONFIG, {"trusted": ["50-c7"], "labels": {}})
        self.h.scan()
        self.wait_scan()
        ev = self.events()
        self.assertIn({"ev": "name", "mac": "a4:c3:f0:5e:12:8b", "name": "pi-hole", "src": "dns"}, ev)
        cached = self.h.cached()
        self.assertEqual(cached["scans"], 1)
        self.assertEqual(cached["hosts"]["a4:c3:f0:5e:12:8b"]["name"], "pi-hole")

    def test_your_name_beats_the_resolved_one_and_forgetting_removes_it(self):
        lan.write_json(lan.CONFIG, {"trusted": ["50-c7"], "labels": {}})
        self.h.scan()
        self.wait_scan()
        mac = "a4:c3:f0:5e:12:8b"
        self.h.label(mac, "  nas  ")
        row = [r for r in self.h.rows(self.h.cached()["hosts"]) if r["mac"] == mac][0]
        self.assertEqual((row["label"], row["src"]), ("nas", "yours"))
        self.h.forget(mac)
        self.assertNotIn(mac, [r["mac"] for r in self.h.rows(self.h.cached()["hosts"])])

    def test_this_computer_is_always_in_the_list(self):
        rows = self.h.rows({})
        self.assertEqual([(r["you"], r["name"]) for r in rows], [(True, "coel")])


if __name__ == "__main__":
    unittest.main()
