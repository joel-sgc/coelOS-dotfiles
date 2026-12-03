"""What the sidebar shows besides the places: drives and the Trash (see coel_files.py).

  {"req": null, "event": "sidebar", "devices": [...], "trash": {"uri", "path", "count"}}
  {"req": null, "event": "connect", "label": ..., "ok": bool, "message": ""}
  {"req": null, "event": "eject", "path": mountpoint, "ok": bool, "message": ""}
  {"req": null, "event": "mount", "device": "/dev/sdb1", "ok": bool, "path": mountpoint, "uri": ..., "message": ""}

A device has a "kind":
  internal   a filesystem on a disk in this computer, shown whether you use it or not: the one
             behind "/" first ("role": "system"), then the one behind your home folder ("role":
             "home"), then any other. Several mounts of one disk (btrfs subvolumes) are one entry.
  removable  a mount under /run/media, /media or /mnt (what udiskie and fstab mount for you)
  network    a mounted network filesystem, and the ones listed in network-places.json (below)
             whether they are connected or not: "state" is "mounted", "offline" (nothing is
             mounted there) or "stale" (mounted, but it didn't answer in time)
with path (what to open), uri, label, source, fstype, total, free, removable, mounted. A removable drive that has a filesystem but isn't mounted is listed
too (mounted false, device instead of path): clicking it mounts it, through udisks.
The list is read from /proc/self/mountinfo and lsblk every few seconds, and sent when it
(or the Trash's size) changed.
"""

import json
import os
import re
import subprocess
import threading
import time

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

from coel_remote import Remote  # noqa: E402

# Where mounts you'd want to see live. The tests point these somewhere safe.
ROOTS = tuple(os.environ.get("COEL_FILES_DRIVE_ROOTS", "/run/media/:/media/:/mnt/").split(":"))
SKIP_SOURCES = ("/dev/loop", "/dev/zram", "/dev/ram", "/dev/sr", "/dev/fd")
BOOT = ("/boot", "/boot/efi", "/efi")
NETWORK_FS = ("fuse.sshfs", "nfs", "nfs4", "cifs", "smb3", "fuse.rclone", "ceph", "fuse.davfs")
# The network places you have set up, which are listed even when nothing is mounted there. Written by
# home/server-mount.nix: [{"label", "path", "remote", "connect": [argv]}]
NETWORK_JSON = os.environ.get("COEL_FILES_NETWORK_JSON") or os.path.expanduser("~/.config/coel/network-places.json")
PROBE_SECONDS = 3  # a network mount that takes longer than this to answer is "stale"
MOUNTINFO = os.environ.get("COEL_FILES_MOUNTINFO", "/proc/self/mountinfo")
POLL_SECONDS = 3
TOOL_SECONDS = 60


def unescape(field):
    """mountinfo writes spaces and the like as octal escapes."""
    return re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), field)


def mounts(text):
    """[(mountpoint, source, fstype)] for the user-visible mounts in /proc/self/mountinfo text."""
    out = []
    for line in text.splitlines():
        left, sep, right = line.partition(" - ")
        if not sep:
            continue
        fields = left.split(" ")
        if len(fields) < 5:
            continue
        mountpoint = unescape(fields[4])
        kind = right.split(" ")
        if len(kind) < 2 or not mountpoint.startswith(ROOTS) or kind[0] in ("tmpfs", "overlay", "fuse.portal"):
            continue
        out.append((mountpoint, unescape(kind[1]), kind[0]))
    return sorted(set(out))


def parse_mounts(text):
    """Every mount in /proc/self/mountinfo text, as [(mountpoint, source, fstype)]."""
    out = []
    for line in text.splitlines():
        left, sep, right = line.partition(" - ")
        fields, kind = left.split(" "), right.split(" ")
        if sep and len(fields) >= 5 and len(kind) >= 2:
            out.append((unescape(fields[4]), unescape(kind[1]), kind[0]))
    return out


def capacity(mountpoint):
    try:
        st = os.statvfs(mountpoint)
        return st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
    except OSError:
        return None, None


def internal_devices(all_mounts, home, measure=capacity):
    """The disks inside this computer that are mounted: [device dict], the system one first, then home's."""
    groups = {}
    for mountpoint, source, fstype in all_mounts:
        if not source.startswith("/dev/") or source.startswith(SKIP_SOURCES) or mountpoint in BOOT or mountpoint.startswith(ROOTS):
            continue
        groups.setdefault(source, []).append((mountpoint, fstype))
    found = []
    for source, mounted in groups.items():
        mountpoints = [m for m, _ in mounted]
        if "/" in mountpoints:
            rank, role, path, at = 0, "system", "/", "/"
        elif "/home" in mountpoints:
            rank, role, at = 1, "home", "/home"
            path = home if home == "/home" or home.startswith("/home/") else "/home"
        else:
            rank, role = 2, ""
            at = path = sorted(mountpoints, key=lambda m: (len(m), m))[0]
        total, free = measure(at)
        found.append((rank, os.path.basename(source), {
            "kind": "internal", "role": role, "path": path, "uri": Gio.File.new_for_path(path).get_uri(), "mountpoint": at,
            "label": os.path.basename(source), "source": source, "device": source, "fstype": dict(mounted)[at] if at in dict(mounted) else mounted[0][1],
            "total": total, "free": free, "removable": False, "mounted": True}))
    return [d for _, _, d in sorted(found, key=lambda f: (f[0], f[1]))]


def network_config(text):
    """network-places.json text -> [{"label", "path", "remote", "connect"}]; anything malformed is skipped."""
    try:
        items = json.loads(text)
    except (ValueError, TypeError):
        return []
    out = []
    for item in items if isinstance(items, list) else []:
        if not isinstance(item, dict) or not isinstance(item.get("label"), str) or not isinstance(item.get("path"), str) \
                or not item["label"] or not item["path"]:
            continue
        connect = item.get("connect")
        out.append({"label": item["label"], "path": item["path"], "remote": item.get("remote") if isinstance(item.get("remote"), str) else "",
                    "connect": connect if isinstance(connect, list) and connect and all(isinstance(a, str) for a in connect) else None})
    return out


def link_target(path):
    """Where `path` leads if it is a symbolic link (followed up to a few times), read WITHOUT touching
    what it leads to. os.path.realpath() stats the target, and a network mount that is reconnecting
    can hold that stat for minutes; this runs on the helper's one main thread, where that froze
    every listing. Not a link (or unreadable): the path itself."""
    for _ in range(8):
        try:
            target = os.readlink(path)
        except OSError:
            return path
        path = os.path.normpath(os.path.join(os.path.dirname(path), target))
    return path


def network_places(config, all_mounts, home, probe=lambda mountpoint: ("mounted", None, None)):
    """The configured network places, and any other network mount, with whether each is connected.
    `probe(mountpoint)` says ("mounted" | "stale", total, free) for a mount that is there."""
    mountpoints = {m: (s, f) for m, s, f in all_mounts if f in NETWORK_FS}
    out, used = [], set()
    for item in config:
        path = home + item["path"][1:] if item["path"] == "~" or item["path"].startswith("~/") else item["path"]
        real = link_target(path)
        mount = real if real in mountpoints else path if path in mountpoints else None
        entry = {"kind": "network", "label": item["label"], "path": path, "uri": Gio.File.new_for_path(path).get_uri(),
                 "remote": item["remote"], "connectable": item["connect"] is not None, "removable": False, "device": None,
                 "fstype": mountpoints[mount][1] if mount else "", "mounted": mount is not None, "state": "offline",
                 "total": None, "free": None}
        if mount:
            used.add(mount)
            entry["state"], entry["total"], entry["free"] = probe(mount)
            entry["source"] = mountpoints[mount][0]
        out.append(entry)
    for mount, (source, fstype) in sorted(mountpoints.items()):
        if mount in used or mount.startswith(ROOTS):
            continue
        state, total, free = probe(mount)
        out.append({"kind": "network", "label": os.path.basename(mount.rstrip("/")) or mount, "path": mount,
                    "uri": Gio.File.new_for_path(mount).get_uri(), "remote": source, "connectable": False, "removable": False,
                    "device": None, "fstype": fstype, "mounted": True, "state": state, "total": total, "free": free, "source": source})
    return out


# Filesystems worth offering to mount: not swap, not an encrypted container, not a RAID member.
MOUNTABLE = {"vfat", "exfat", "ntfs", "ntfs3", "ext2", "ext3", "ext4", "btrfs", "xfs", "f2fs", "hfsplus", "iso9660", "udf", "jfs", "reiserfs"}
LSBLK_JSON = os.environ.get("COEL_FILES_LSBLK_JSON")  # tests give the output instead of running lsblk


def unmounted(text):
    """Removable partitions (or whole drives) with a filesystem and no mount point, from `lsblk -J` text."""
    try:
        tree = json.loads(text)["blockdevices"]
    except (ValueError, KeyError, TypeError):
        return []
    if not isinstance(tree, list):
        return []
    out = []

    def walk(node, removable):
        removable = removable or bool(node.get("rm")) or bool(node.get("hotplug"))
        if removable and node.get("fstype") in MOUNTABLE and not [m for m in node.get("mountpoints") or [] if m]:
            label = node.get("label") or (node.get("model") or "").strip() or node.get("name")
            out.append({"kind": "removable", "path": None, "uri": "", "device": node.get("path"), "label": label, "source": node.get("path"),
                        "fstype": node.get("fstype"), "total": node.get("size"), "free": None, "removable": True,
                        "mounted": False})
        for child in node.get("children") or []:
            walk(child, removable)

    for node in tree:
        walk(node, False)
    return out


def read_unmounted():
    try:
        if LSBLK_JSON:
            with open(LSBLK_JSON, encoding="utf-8") as f:
                return unmounted(f.read())
        run = subprocess.run(["lsblk", "-J", "-b", "-o", "NAME,PATH,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,RM,HOTPLUG,MODEL"],
                             capture_output=True, text=True, timeout=5)
        return unmounted(run.stdout)
    except (OSError, subprocess.SubprocessError):
        return []


def describe(mountpoint, source, fstype):
    try:
        st = os.statvfs(mountpoint)
        total, free = st.f_blocks * st.f_frsize, st.f_bavail * st.f_frsize
    except OSError:
        total = free = None
    return {"path": mountpoint, "uri": Gio.File.new_for_path(mountpoint).get_uri(),
            "label": os.path.basename(mountpoint.rstrip("/")) or mountpoint, "source": source, "fstype": fstype,
            "total": total, "free": free, "removable": mountpoint.startswith(("/run/media/", "/media/")), "mounted": True, "device": source,
            "kind": "removable"}


def trash_root():
    return os.path.join(os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share"), "Trash")


def trash_state():
    files = os.path.join(trash_root(), "files")
    try:
        count = len(os.listdir(files))
    except OSError:
        count = 0
    return {"path": files, "uri": Gio.File.new_for_path(files).get_uri(), "count": count}


def parent_disk(source):
    """/dev/sdb1 -> /dev/sdb, /dev/nvme0n1p2 -> /dev/nvme0n1 (what can be powered off), or None."""
    try:
        out = subprocess.run(["lsblk", "-no", "pkname", source], capture_output=True, text=True, timeout=10).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None
    return "/dev/" + out.splitlines()[0] if out else None


def holders(mountpoint):
    """Names of the programs keeping a drive busy."""
    try:
        out = subprocess.run(["lsof", "-F", "c", "--", mountpoint], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    names = []
    for line in out.splitlines():
        if line.startswith("c") and line[1:] not in names:
            names.append(line[1:])
    return names[:4]


class Probe:
    """Capacity of network mounts, asked for in the background: a dead one can block statvfs for
    minutes, so nothing here waits for it. Answers (state, total, free); "stale" when it is slow."""

    def __init__(self):
        self.cache, self.running = {}, {}

    def __call__(self, mountpoint):
        now = time.monotonic()
        hit = self.cache.get(mountpoint)
        if mountpoint not in self.running and (hit is None or now - hit[2] > 10):
            self.running[mountpoint] = now

            def work():
                total, free = capacity(mountpoint)
                self.cache[mountpoint] = (total, free, time.monotonic())
                self.running.pop(mountpoint, None)

            threading.Thread(target=work, daemon=True).start()
        started = self.running.get(mountpoint)
        state = "stale" if started is not None and now - started > PROBE_SECONDS else "mounted"
        return state, hit[0] if hit else None, hit[1] if hit else None


def read_network_config():
    try:
        with open(NETWORK_JSON, encoding="utf-8") as f:
            return network_config(f.read())
    except OSError:
        return []


class Sidebar:
    def __init__(self, emit):
        self.emit = emit
        self.probe = Probe()
        self.last = None
        self.remote = Remote(emit, self.poked)
        self.timer = GLib.timeout_add_seconds(POLL_SECONDS, self.poll)
        self.poll(force=True)

    def stop(self):
        if self.timer:
            GLib.source_remove(self.timer)
            self.timer = 0

    def poked(self):
        """Something remote changed (a server mounted, a phone plugged in): look again, once, soon."""
        GLib.idle_add(lambda: (self.poll(), GLib.SOURCE_REMOVE)[1])

    def poll(self, force=False):
        try:
            with open(MOUNTINFO, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError:
            text = ""
        home = os.path.expanduser("~")
        everything = parse_mounts(text)
        devices = (internal_devices(everything, home) + network_places(read_network_config(), everything, home, self.probe)
                   + self.remote.devices() + [describe(*m) for m in mounts(text)] + read_unmounted())
        state = {"devices": devices, "trash": trash_state()}
        if force or state != self.last:
            self.last = state
            self.emit(req=None, event="sidebar", **state)
        return GLib.SOURCE_CONTINUE

    def connect(self, label):
        """Run the command a network place says connects it (from network-places.json, never from the window)."""
        item = next((c for c in read_network_config() if c["label"] == label and c["connect"]), None)

        def work():
            ok, message = False, "there is no way to connect that from here"
            if item:
                try:
                    run = subprocess.run(item["connect"], capture_output=True, text=True, timeout=TOOL_SECONDS)
                    ok = run.returncode == 0
                    text = (run.stderr or run.stdout).strip().splitlines()
                    message = "" if ok else (text[-1] if text else "it didn't start")
                except (OSError, subprocess.SubprocessError) as e:
                    message = str(e)
            GLib.idle_add(lambda: self.emit(req=None, event="connect", label=label, ok=ok, message=message) and GLib.SOURCE_REMOVE)

        threading.Thread(target=work, daemon=True).start()

    def mount(self, device):
        """Mount through udisks (a thread: it can take a moment) and say where it went."""
        def work():
            ok, path, message = False, "", ""
            try:
                run = subprocess.run(["udisksctl", "mount", "-b", device], capture_output=True, text=True, timeout=TOOL_SECONDS)
                found = re.search(r" at (.+?)\.?\s*$", run.stdout.strip())
                if run.returncode == 0 and found:
                    ok, path = True, found.group(1)
                else:
                    text = (run.stderr or run.stdout).strip().splitlines()
                    message = text[-1] if text else "it couldn't be mounted"
            except (OSError, subprocess.SubprocessError) as e:
                message = str(e)
            uri = Gio.File.new_for_path(path).get_uri() if path else ""
            GLib.idle_add(lambda: self.emit(req=None, event="mount", device=device, ok=ok, path=path, uri=uri, message=message)
                          or self.poll(force=True) and GLib.SOURCE_REMOVE)

        threading.Thread(target=work, daemon=True).start()

    def eject(self, mountpoint):
        """Unmount through udisks, then switch the drive off. In a thread: both can take a while."""
        source = next((s for m, s, _ in mounts(open(MOUNTINFO, encoding="utf-8", errors="replace").read()) if m == mountpoint), None)

        def work():
            ok, message = False, ""
            if source is None:
                message = "that drive isn't mounted"
            else:
                run = subprocess.run(["udisksctl", "unmount", "-b", source], capture_output=True, text=True, timeout=TOOL_SECONDS)
                ok = run.returncode == 0
                if not ok:
                    names = holders(mountpoint) if "busy" in (run.stderr + run.stdout).lower() else []
                    message = ("in use by " + ", ".join(names)) if names else (run.stderr or run.stdout).strip().splitlines()[-1:] and \
                        (run.stderr or run.stdout).strip().splitlines()[-1] or "it couldn't be unmounted"
                else:
                    disk = parent_disk(source)
                    if disk and mountpoint.startswith(("/run/media/", "/media/")):
                        subprocess.run(["udisksctl", "power-off", "-b", disk], capture_output=True, text=True, timeout=TOOL_SECONDS)
            GLib.idle_add(lambda: self.emit(req=None, event="eject", path=mountpoint, ok=ok, message=message) or
                          self.poll(force=True) and GLib.SOURCE_REMOVE)

        threading.Thread(target=work, daemon=True).start()
