import sys
import os
import tempfile
import json
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "airplay", "engine"))
import discover  # noqa: E402

# A real `avahi-browse -rpt _airplay._tcp` line captured against a Roku Express this session (field 3, the
# service name, is escaped by avahi -p just like TXT values -- "Roku\032Express", not "Roku Express").
BROWSE = r'''=;wlp1s0;IPv4;Roku\032Express;_airplay._tcp;local;X0260069N898.local;192.168.0.168;7000;"pk=653c9dcd4f04de7a3b64bfd154742ea0f8a9dad69eb10a3024ad689891972654" "gcgl=0" "gid=00000000-0000-0000-0000-F52888CC03E5" "pi=F5:28:88:CC:03:E5" "manufacturer=Roku" "integrator=Roku" "model=3960X" "deviceid=F5:28:88:CC:03:E5" "acl=0"
=;wlp1s0;IPv6;Roku\032Express;_airplay._tcp;local;X0260069N898.local;fe80::1;7000;"deviceid=F5:28:88:CC:03:E5" "model=3960X" "manufacturer=Roku"
=;wlp1s0;IPv4;Sam's\032Office\032Printer;_ipp._tcp;local;printer.local;192.168.0.9;631;"note=not an airplay receiver"
'''


class ParseTests(unittest.TestCase):
    def test_devices_are_deduplicated_and_ipv4_first(self):
        devs = discover.parse_browse(BROWSE)
        self.assertEqual(len(devs), 1)                                  # the IPP printer is not an AirPlay receiver
        d = devs[0]
        self.assertEqual(d["name"], "Roku Express")                     # unescaped, not "Roku\032Express"
        self.assertEqual(d["addresses"], ["192.168.0.168", "fe80::1"])
        self.assertEqual((d["deviceid"], d["model"], d["manufacturer"], d["port"]),
                          ("F5:28:88:CC:03:E5", "3960X", "Roku", 7000))

    def test_txt_escapes(self):
        self.assertEqual(discover.parse_txt('"model=a\\032b" "x=1"'), {"model": "a b", "x": "1"})

    def test_ignores_noise(self):
        self.assertEqual(discover.parse_browse("garbage\n+;a;b\n"), [])


class FindTests(unittest.TestCase):
    def setUp(self):
        self.devs = discover.parse_browse(BROWSE)

    def test_by_name_part_model_deviceid_and_address(self):
        self.assertEqual(discover.find(self.devs, "roku")["deviceid"], "F5:28:88:CC:03:E5")
        self.assertEqual(discover.find(self.devs, "3960X")["name"], "Roku Express")
        self.assertEqual(discover.find(self.devs, "F5:28:88:CC:03:E5")["name"], "Roku Express")
        self.assertEqual(discover.find(self.devs, "192.168.0.168")["name"], "Roku Express")

    def test_no_match_raises(self):
        with self.assertRaises(ValueError):
            discover.find(self.devs, "nonexistent")


class PairedTests(unittest.TestCase):
    def test_paired_checks_the_credentials_file(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "credentials.json")
            with open(path, "w") as f:
                json.dump({"F5:28:88:CC:03:E5": {"pairing_id": "x"}}, f)
            self.assertTrue(discover.paired("F5:28:88:CC:03:E5", path))
            self.assertFalse(discover.paired("AA:BB:CC:DD:EE:FF", path))
            self.assertFalse(discover.paired("", path))

    def test_missing_file_is_unpaired(self):
        self.assertFalse(discover.paired("F5:28:88:CC:03:E5", "/nonexistent/credentials.json"))


if __name__ == "__main__":
    unittest.main()
