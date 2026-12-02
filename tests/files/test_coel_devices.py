"""coel-files sidebar data and the Trash jobs (modules/files/coel_devices.py, coel_ops.py), on throwaway files."""

import os
import unittest
from unittest import mock
from pathlib import Path

import coel_devices_path  # noqa: F401  (puts modules/files on sys.path)
from coel_devices import internal_devices, link_target, mounts, network_config, network_places, parse_mounts, unescape, unmounted

from test_coel_ops import Ops

MOUNTINFO = r"""22 1 259:2 / / rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw
36 22 8:17 / /run/media/joel/SAN\040DISK rw,nosuid shared:100 - vfat /dev/sdb1 rw
37 22 0:30 / /run/user/1000 rw,nosuid - tmpfs tmpfs rw
38 22 8:33 / /mnt/backup rw - ext4 /dev/sdc1 rw
39 22 0:41 / /run/media/joel/ghost rw - tmpfs tmpfs rw
40 22 0:45 / /run/user/1000/doc rw - fuse.portal portal rw
41 22 8:49 / /media/stick rw - exfat /dev/sdd1 rw
garbage line
"""


# this machine: luks-root behind "/" and /nix, luks-home behind /home, the ESP, the server over sshfs, noise
THIS_MACHINE = r"""20 1 0:30 / / rw,relatime - btrfs /dev/mapper/luks-root rw,subvolid=5,subvol=/
21 20 0:31 /nix /nix rw - btrfs /dev/mapper/luks-root rw,subvol=/nix
22 20 0:31 /var /var rw - btrfs /dev/mapper/luks-root rw,subvol=/var
23 20 259:3 / /home rw - ext4 /dev/mapper/luks-home rw
24 20 259:1 / /boot rw - vfat /dev/nvme0n1p1 rw
25 20 0:50 / /run/user/1000 rw - tmpfs tmpfs rw
26 25 0:60 / /run/user/1000/server rw,nosuid - fuse.sshfs sftp@jsgc-server:/upload rw
27 20 7:0 / /snap/x ro - squashfs /dev/loop0 ro
28 20 8:17 / /run/media/joel/STICK rw - vfat /dev/sdb1 rw
"""


class Internal(unittest.TestCase):
    def devices(self, text=THIS_MACHINE, home="/home/joel"):
        return internal_devices(parse_mounts(text), home, measure=lambda mp: (1000, 400))

    def test_the_system_disk_first_then_home_and_each_disk_once(self):
        got = self.devices()
        self.assertEqual([(d["label"], d["role"], d["path"]) for d in got],
                         [("luks-root", "system", "/"), ("luks-home", "home", "/home/joel")])

    def test_what_it_says_about_a_disk(self):
        root = self.devices()[0]
        self.assertEqual((root["kind"], root["fstype"], root["total"], root["free"], root["mounted"], root["removable"]),
                         ("internal", "btrfs", 1000, 400, True, False))
        self.assertEqual((root["uri"], root["source"]), ("file:///", "/dev/mapper/luks-root"))

    def test_the_boot_partition_loops_and_usb_sticks_are_not_internal_disks(self):
        names = [d["label"] for d in self.devices()]
        self.assertNotIn("nvme0n1p1", names)
        self.assertNotIn("loop0", names)
        self.assertNotIn("sdb1", names)

    def test_home_on_the_root_disk_is_not_a_second_entry(self):
        text = "1 0 0:1 / / rw - ext4 /dev/sda2 rw\n2 1 0:1 /home /home rw - ext4 /dev/sda2 rw\n"
        self.assertEqual([(d["label"], d["role"]) for d in self.devices(text.replace("\\n", "\n"))], [("sda2", "system")])

    def test_another_disk_comes_after_and_opens_at_its_shortest_mount(self):
        text = THIS_MACHINE + "30 20 8:1 / /data/media rw - ext4 /dev/sda1 rw\n31 20 8:1 / /data rw - ext4 /dev/sda1 rw\n"
        got = self.devices(text)
        self.assertEqual([(d["label"], d["path"]) for d in got[2:]], [("sda1", "/data")])

    def test_without_a_home_on_its_own_disk(self):
        text = "1 0 0:1 / / rw - ext4 /dev/sda2 rw\n"
        self.assertEqual([d["role"] for d in self.devices(text.replace("\\n", "\n"))], ["system"])

    def test_nothing_mounted(self):
        self.assertEqual(self.devices(""), [])


class Network(unittest.TestCase):
    CONFIG = [{"label": "server", "path": "~/server", "remote": "sftp@jsgc-server:/upload", "connect": ["systemctl", "--user", "restart", "x"]}]

    def places(self, config, mounted, home):
        text = ("20 1 0:30 / / rw - btrfs /dev/mapper/luks-root rw\n" + "".join(
            f"26 20 0:60 / {m} rw - fuse.sshfs sftp@host:/up rw\n" for m in mounted)).replace("\\n", "\n")
        return network_places(config, parse_mounts(text), home, probe=lambda mp: ("mounted", 500, 100))

    def setUp(self):
        import tempfile
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = self.tmp.name
        self.mount = os.path.join(self.home, "run-server")
        os.symlink(self.mount, os.path.join(self.home, "server"))  # the link the service makes; may dangle

    def test_connected(self):
        (server,) = self.places(self.CONFIG, [self.mount], self.home)
        self.assertEqual((server["label"], server["state"], server["mounted"], server["total"], server["free"], server["connectable"]),
                         ("server", "mounted", True, 500, 100, True))
        self.assertEqual(server["path"], os.path.join(self.home, "server"))

    def test_not_connected_is_still_listed_and_nothing_is_touched(self):
        (server,) = self.places(self.CONFIG, [], self.home)
        self.assertEqual((server["state"], server["mounted"], server["total"]), ("offline", False, None))
        self.assertFalse(os.path.exists(self.mount))  # a dangling link: never created, never read

    def test_a_mount_that_has_stopped_answering_is_never_touched(self):
        """The sidebar is read on the helper's one thread: stat-ing a dead sshfs there froze every listing."""
        real_lstat, real_stat = os.lstat, os.stat
        touched = []

        def guard(real):
            def wrapper(path, *args, **kwargs):
                if str(path).startswith(self.mount):
                    touched.append(str(path))
                    raise AssertionError("stat of the mount: " + str(path))
                return real(path, *args, **kwargs)
            return wrapper

        for mounted in ([self.mount], []):
            with mock.patch.object(os, "lstat", guard(real_lstat)), mock.patch.object(os, "stat", guard(real_stat)), \
                    mock.patch.object(os, "statvfs", side_effect=AssertionError("statvfs")):
                (server,) = self.places(self.CONFIG, mounted, self.home)
            self.assertEqual(touched, [])
            self.assertEqual(server["mounted"], bool(mounted))

    def test_where_a_link_leads_is_read_without_following_it(self):
        base = self.home
        os.symlink("run-server", os.path.join(base, "relative"))
        os.symlink(os.path.join(base, "relative"), os.path.join(base, "twice"))
        self.assertEqual(link_target(os.path.join(base, "relative")), os.path.join(base, "run-server"))
        self.assertEqual(link_target(os.path.join(base, "twice")), os.path.join(base, "run-server"))
        self.assertEqual(link_target(os.path.join(base, "not-a-link")), os.path.join(base, "not-a-link"))
        os.symlink("loop-b", os.path.join(base, "loop-a"))
        os.symlink("loop-a", os.path.join(base, "loop-b"))
        link_target(os.path.join(base, "loop-a"))   # a loop ends

    def test_a_slow_mount_is_stale(self):
        text = f"26 20 0:60 / {self.mount} rw - fuse.sshfs sftp@host:/up rw\n".replace("\\n", "\n")
        (server,) = network_places(self.CONFIG, parse_mounts(text), self.home, probe=lambda mp: ("stale", None, None))
        self.assertEqual((server["state"], server["mounted"]), ("stale", True))

    def test_some_other_network_mount_is_listed_too(self):
        got = self.places(self.CONFIG, [self.mount, "/mnt-other/nas"], self.home)
        self.assertEqual([(p["label"], p["state"]) for p in got], [("server", "mounted"), ("nas", "mounted")])

    def test_no_config_and_nothing_mounted(self):
        self.assertEqual(self.places([], [], self.home), [])

    def test_the_config_file(self):
        good = '[{"label":"server","path":"~/server","remote":"r","connect":["a","b"]},{"label":"x","path":"/p"}]'
        got = network_config(good)
        self.assertEqual([(c["label"], c["connect"]) for c in got], [("server", ["a", "b"]), ("x", None)])
        for bad in ("", "nope", "{}", "null", '[5]', '[{"label":"x"}]', '[{"label":"","path":"/p"}]'):
            self.assertEqual(network_config(bad), [], bad)
        self.assertIsNone(network_config('[{"label":"x","path":"/p","connect":[1]}]')[0]["connect"])
        self.assertIsNone(network_config('[{"label":"x","path":"/p","connect":[]}]')[0]["connect"])


class Parsing(unittest.TestCase):
    def test_only_drives_you_would_want_in_a_sidebar(self):
        self.assertEqual(mounts(MOUNTINFO), [("/media/stick", "/dev/sdd1", "exfat"), ("/mnt/backup", "/dev/sdc1", "ext4"),
                                            ("/run/media/joel/SAN DISK", "/dev/sdb1", "vfat")])

    def test_octal_escapes(self):
        self.assertEqual(unescape(r"a\040b\011c\134d"), "a b\tc\\d")
        self.assertEqual(unescape("plain"), "plain")

    def test_nothing_mounted(self):
        self.assertEqual(mounts(""), [])


LSBLK = """{"blockdevices": [
  {"name": "nvme0n1", "path": "/dev/nvme0n1", "size": 512, "type": "disk", "fstype": null, "label": null, "mountpoints": [null],
   "rm": false, "hotplug": false, "model": "SAMSUNG",
   "children": [{"name": "nvme0n1p1", "path": "/dev/nvme0n1p1", "size": 1, "type": "part", "fstype": "vfat", "label": null, "mountpoints": ["/boot"], "rm": false, "hotplug": false}]},
  {"name": "sdb", "path": "/dev/sdb", "size": 64000, "type": "disk", "fstype": null, "label": null, "mountpoints": [null], "rm": true, "hotplug": true, "model": "USB DISK  ",
   "children": [
     {"name": "sdb1", "path": "/dev/sdb1", "size": 32000, "type": "part", "fstype": "exfat", "label": "PHOTOS", "mountpoints": [null], "rm": true, "hotplug": true},
     {"name": "sdb2", "path": "/dev/sdb2", "size": 8000, "type": "part", "fstype": "vfat", "label": "MOUNTED", "mountpoints": ["/run/media/joel/MOUNTED"], "rm": true, "hotplug": true},
     {"name": "sdb3", "path": "/dev/sdb3", "size": 4000, "type": "part", "fstype": "crypto_LUKS", "label": null, "mountpoints": [null], "rm": true, "hotplug": true},
     {"name": "sdb4", "path": "/dev/sdb4", "size": 2000, "type": "part", "fstype": "ntfs", "label": null, "mountpoints": [null], "rm": true, "hotplug": true}]},
  {"name": "sdc", "path": "/dev/sdc", "size": 16000, "type": "disk", "fstype": "ext4", "label": null, "mountpoints": [null], "rm": true, "hotplug": true, "model": "STICK"},
  {"name": "sda", "path": "/dev/sda", "size": 999, "type": "disk", "fstype": "ext4", "label": "INTERNAL", "mountpoints": [null], "rm": false, "hotplug": false}
]}"""


class Unmounted(unittest.TestCase):
    def test_only_removable_things_you_could_mount(self):
        got = unmounted(LSBLK)
        self.assertEqual([(d["device"], d["label"], d["fstype"], d["mounted"]) for d in got],
                         [("/dev/sdb1", "PHOTOS", "exfat", False), ("/dev/sdb4", "sdb4", "ntfs", False), ("/dev/sdc", "STICK", "ext4", False)])
        self.assertEqual(got[0]["total"], 32000)

    def test_a_broken_answer_is_nothing(self):
        for bad in ("", "nope", "{}", '{"blockdevices": 5}', "null"):
            self.assertEqual(unmounted(bad), [], bad)


class TrashJobs(Ops):
    def trash(self):
        return self.dir / ".data" / "Trash"

    def trashed(self, *names):
        out = []
        for n in names:
            self.make(n, n)
            out.append(self.run_job("trash", items=self.uri(n))["results"][0])
        return out

    def test_put_back_where_it_came_from_even_if_the_folder_is_gone(self):
        self.make("keep/sub/a.txt", "a")
        (done,) = [self.run_job("trash", items=self.uri("keep/sub/a.txt"))["results"][0]]
        subprocess = __import__("subprocess")
        subprocess.run(["rm", "-rf", str(self.dir / "keep")], check=True)
        back = self.run_job("untrash", items=[done["trash"]])
        self.assertEqual((back["failed"], (self.dir / "keep/sub/a.txt").read_text()), ([], "a"))
        self.assertEqual(os.listdir(self.trash() / "info"), [])

    def test_it_will_not_replace_what_is_there_now(self):
        (t,) = self.trashed("a.txt")
        self.make("a.txt", "newer")
        back = self.run_job("untrash", items=[t["trash"]])
        self.assertEqual([f["message"] for f in back["failed"]], ["something is already there"])
        self.assertEqual((self.dir / "a.txt").read_text(), "newer")
        self.assertTrue((self.trash() / "files/a.txt").exists())

    def test_when_the_trash_forgot_where_it_came_from(self):
        (t,) = self.trashed("a.txt")
        (self.trash() / "info/a.txt.trashinfo").unlink()
        back = self.run_job("untrash", items=[t["trash"]])
        self.assertEqual([f["message"] for f in back["failed"]], ["it doesn't say where it came from"])

    def test_only_what_is_in_the_trash_can_be_put_back_or_deleted(self):
        self.make("outside.txt", "x")
        for kind in ("untrash", "purge"):
            done = self.run_job(kind, items=self.uri("outside.txt"))
            self.assertEqual(len(done["failed"]), 1, kind)
        done = self.run_job("purge", items=[(self.trash() / "files/../../outside.txt").as_uri()])
        self.assertEqual(len(done["failed"]), 1)
        self.assertEqual((self.dir / "outside.txt").read_text(), "x")
        self.make("deep/x.txt")
        self.run_job("trash", items=self.uri("deep"))
        inside = (self.trash() / "files/deep/x.txt").as_uri()   # a thing *inside* a trashed folder: not directly in the trash
        self.assertEqual(len(self.run_job("purge", items=[inside])["failed"]), 1)
        self.assertTrue((self.trash() / "files/deep/x.txt").exists())

    def test_deleting_for_good(self):
        ts = self.trashed("a.txt", "b.txt")
        done = self.run_job("purge", items=[ts[0]["trash"]])
        self.assertEqual((done["failed"], sorted(os.listdir(self.trash() / "files"))), ([], ["b.txt"]))
        self.assertEqual(sorted(os.listdir(self.trash() / "info")), ["b.txt.trashinfo"])

    def test_a_folder_a_link_and_a_folder_that_forbids_it(self):
        self.make("d/inner/x", "x")
        os.symlink(self.dir / "outside", self.dir / "l")
        self.make("outside/precious", "keep")
        (self.dir / "d" / "inner").chmod(0o500)
        ts = [self.run_job("trash", items=self.uri(n))["results"][0] for n in ("d", "l")]
        done = self.run_job("purge", items=[t["trash"] for t in ts])
        self.assertEqual((done["failed"], os.listdir(self.trash() / "files")), ([], []))
        self.assertEqual((self.dir / "outside/precious").read_text(), "keep")   # the link was removed, not followed

    def test_emptying_it(self):
        self.trashed("a.txt", "b.txt", "c.txt")
        (self.trash() / "info/stale.trashinfo").write_text("[Trash Info]\nPath=/x\n")
        done = self.run_job("empty-trash")
        self.assertEqual((done["failed"], len(done["results"])), ([], 3))
        self.assertEqual(os.listdir(self.trash() / "files") + os.listdir(self.trash() / "info"), [])

    def test_emptying_an_empty_trash(self):
        done = self.run_job("empty-trash")
        self.assertEqual((done["failed"], done["results"], done["cancelled"]), ([], [], False))

    def test_what_the_sidebar_says_about_the_trash(self):
        self.send({"op": "sidebar"})
        first = self.reply()
        self.assertEqual((first["event"], first["trash"]["count"]), ("sidebar", 0))
        self.assertEqual(first["trash"]["path"], str(self.trash() / "files"))
        self.assertIsInstance(first["devices"], list)
        self.trashed("a.txt")
        self.send({"op": "sidebar"})
        self.assertEqual(self.reply()["trash"]["count"], 1)

    def test_mounting_something_that_is_not_a_device(self):
        self.send({"op": "sidebar"})
        self.reply()
        for bad in ({"device": "/etc/passwd"}, {"device": 5}, {}):
            self.send({"op": "mount", **bad})
            self.assertEqual(self.reply()["code"], "bad-request", bad)

    def test_ejecting_what_is_not_mounted(self):
        self.send({"op": "sidebar"})
        self.reply()
        self.send({"op": "eject", "path": "/run/media/nobody/nothing"})
        r = self.reply()
        while r["event"] != "eject":
            r = self.reply()
        self.assertEqual((r["ok"], r["message"]), (False, "that drive isn't mounted"))


if __name__ == "__main__":
    unittest.main()
