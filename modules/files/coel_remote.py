"""Places that are not disks: servers (sftp://, smb://, dav://, ftp://, nfs://...) and phones (mtp://, afc://),
through gvfs. Nothing here is a path: a mount is a URI and everything on it is read through GIO, never
stat-ed or listed as a plain file (gvfs also shows them under /run/user/<uid>/gvfs, which is never used).

Devices, added to the sidebar's list (see coel_devices.py):
  {"kind": "network" | "phone", "gvfs": true, "label", "uri": root of the mount, "scheme", "mounted": bool,
   "state": "mounted" | "stale" | "offline", "total", "free", "removable": bool, "remote": address, "path": ""}
A phone that is plugged in and unlocked but not yet opened is listed with mounted false (its "uri" is where
to mount it).

Requests and events (JSON lines, routed by coel_files.py):
  {"op": "connect-uri", "id": 1, "uri": "sftp://host/path"}
      -> {"event": "ask", "id": 1, "kind": "password", "message", "user", "domain", "flags": {"user", "domain",
          "password", "anonymous", "save"}}         the server wants a login
      -> {"event": "ask", "id": 1, "kind": "question", "message", "choices": [...]}   e.g. "trust this host?"
      -> {"event": "mounted", "id": 1, "uri": the typed one, "root": the mount's root, "ok": bool, "message": ""}
  {"op": "answer", "id": 1, "user", "domain", "password", "anonymous", "save": 0|1|2, "choice": n}   answers an "ask"
  {"op": "answer", "id": 1, "abort": true}
  {"op": "stop-connect", "id": 1}                  give up
  {"op": "unmount", "uri": root, "force": false}   -> {"event": "eject", "path": root, "uri": root, "ok", "message",
                                                       "busy": bool, "apps": [names gvfs gave]}

Nothing in here may wait: it all runs on the helper's one main thread, and a server that has stopped answering
would freeze every listing. Capacity is asked for with async GIO and shown as "stale" when slow.
"""

import time
from urllib.parse import unquote

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

NETWORK_SCHEMES = ("sftp", "ssh", "smb", "cifs", "nfs", "dav", "davs", "ftp", "ftps", "afp", "http", "https", "obex", "onedrive", "google-drive")
PHONE_SCHEMES = ("mtp", "gphoto2", "ptp", "afc")
PROBE_SECONDS = 3
PROBE_AGE = 20  # capacity is asked again after this long


def scheme_of(uri):
    head, sep, _ = uri.partition("://")
    return head.lower() if sep else ""


def kind_of(scheme):
    if scheme in PHONE_SCHEMES:
        return "phone"
    if scheme in NETWORK_SCHEMES:
        return "network"
    return ""


def label_of(name, uri):
    """gvfs calls a mount "sftp on host"; the sidebar is narrow, so just the host (or "share on host")."""
    scheme = scheme_of(uri)
    if scheme in PHONE_SCHEMES and ("SN:" in name or name.lower() in ("", scheme)):
        # a phone that only gives a model code ("TUNA QRD SN:EE1A..."): its maker, from the address
        maker = unquote(address_of(uri).split("/")[0]).split("_")[0]
        return maker + " phone" if maker else "phone"
    if name.lower().startswith(scheme + " on "):
        return name[len(scheme) + 4:]
    return name or address_of(uri)


def address_of(uri):
    """What to show of a root: "host/share" for smb://host/share/."""
    rest = uri.partition("://")[2].rstrip("/")
    return rest.partition("@")[2] if "@" in rest.split("/")[0] else rest


class Capacity:
    """How big and how full a mount is, asked for in the background. Answers (state, total, free)."""

    def __init__(self, changed):
        self.changed, self.cache, self.asking = changed, {}, {}

    def __call__(self, uri):
        now = time.monotonic()
        hit = self.cache.get(uri)
        if uri not in self.asking and (hit is None or now - hit[2] > PROBE_AGE):
            self.asking[uri] = now
            Gio.File.new_for_uri(uri).query_filesystem_info_async(
                "filesystem::size,filesystem::free", GLib.PRIORITY_LOW, None, self.answered, uri)
        started = self.asking.get(uri)
        state = "stale" if started is not None and now - started > PROBE_SECONDS else "mounted"
        return state, hit[0] if hit else None, hit[1] if hit else None

    def answered(self, file, result, uri):
        self.asking.pop(uri, None)
        total = free = None
        try:
            info = file.query_filesystem_info_finish(result)
            if info.has_attribute("filesystem::size"):
                total = info.get_attribute_uint64("filesystem::size")
            if info.has_attribute("filesystem::free"):
                free = info.get_attribute_uint64("filesystem::free")
        except GLib.Error:
            pass
        if self.cache.get(uri, (None, None))[:2] != (total, free):
            self.cache[uri] = (total, free, time.monotonic())
            self.changed()
        else:
            self.cache[uri] = (total, free, time.monotonic())


class Remote:
    def __init__(self, emit, changed):
        self.emit, self.changed = emit, changed
        self.monitor = None
        self.capacity = Capacity(changed)
        self.operations = {}   # id -> (MountOperation, Cancellable)
        self.busy = {}         # uri -> the apps gvfs named, while an unmount is being refused
        GLib.timeout_add(300, self.start)   # after the first paint: the monitors start gvfs daemons

    def start(self):
        try:
            self.monitor = Gio.VolumeMonitor.get()
        except Exception:  # no gvfs here: nothing remote to show
            return GLib.SOURCE_REMOVE
        for name in ("mount-added", "mount-removed", "mount-changed", "volume-added", "volume-removed", "volume-changed"):
            self.monitor.connect(name, lambda *_: self.changed())
        self.changed()
        return GLib.SOURCE_REMOVE

    # ---- what the sidebar lists ----

    def devices(self):
        if self.monitor is None:
            return []
        out = []
        for mount in self.monitor.get_mounts():
            if mount.is_shadowed():   # a phone has two: the daemon's own and the one that stands for it
                continue
            root = mount.get_default_location() or mount.get_root()
            uri = root.get_uri()
            scheme = scheme_of(uri)
            kind = kind_of(scheme)
            if not kind:
                continue
            state, total, free = self.capacity(uri)
            out.append({"kind": kind, "gvfs": True, "label": label_of(mount.get_name(), uri), "uri": uri, "path": "", "scheme": scheme,
                        "remote": address_of(uri), "mounted": True, "state": state, "total": total, "free": free,
                        "removable": mount.can_eject() or mount.can_unmount(), "connectable": False, "device": None,
                        "fstype": scheme, "source": uri})
        for volume in self.monitor.get_volumes():
            if volume.get_mount() is not None:
                continue
            activation = volume.get_activation_root()
            if activation is None:
                continue
            uri = activation.get_uri()
            kind = kind_of(scheme_of(uri))
            if kind:
                out.append({"kind": kind, "gvfs": True, "label": label_of(volume.get_name(), uri), "uri": uri, "path": "", "scheme": scheme_of(uri),
                            "remote": address_of(uri), "mounted": False, "state": "offline", "total": None, "free": None,
                            "removable": True, "connectable": False, "device": None, "fstype": scheme_of(uri), "source": uri})
        return out

    # ---- connecting ----

    def connect(self, ident, uri):
        if ident in self.operations:
            return
        file = Gio.File.new_for_uri(uri)
        operation, cancel = Gio.MountOperation(), Gio.Cancellable()
        operation.connect("ask-password", self.on_password, ident)
        operation.connect("ask-question", self.on_question, ident)
        operation.connect("aborted", lambda op: self.finish(ident, uri, False, "cancelled"))
        self.operations[ident] = (operation, cancel)
        file.mount_enclosing_volume(Gio.MountMountFlags.NONE, operation, cancel, self.mounted, (ident, uri))

    def on_password(self, operation, message, default_user, default_domain, flags, ident):
        self.emit(req=None, event="ask", id=ident, kind="password", message=message, user=default_user or "",
                  domain=default_domain or "",
                  flags={"user": bool(flags & Gio.AskPasswordFlags.NEED_USERNAME), "domain": bool(flags & Gio.AskPasswordFlags.NEED_DOMAIN),
                         "password": bool(flags & Gio.AskPasswordFlags.NEED_PASSWORD),
                         "anonymous": bool(flags & Gio.AskPasswordFlags.ANONYMOUS_SUPPORTED),
                         "save": bool(flags & Gio.AskPasswordFlags.SAVING_SUPPORTED)})

    def on_question(self, operation, message, choices, ident):
        self.emit(req=None, event="ask", id=ident, kind="question", message=message, choices=list(choices or []))

    def answer(self, ident, reply):
        """What the person said to an "ask": hand it to gvfs."""
        pair = self.operations.get(ident)
        if pair is None:
            return
        operation = pair[0]
        if reply.get("abort") is True:
            operation.reply(Gio.MountOperationResult.ABORTED)
            return
        if isinstance(reply.get("choice"), int) and not isinstance(reply.get("choice"), bool):
            operation.set_choice(reply["choice"])
        if isinstance(reply.get("user"), str):
            operation.set_username(reply["user"])
        if isinstance(reply.get("domain"), str):
            operation.set_domain(reply["domain"])
        if isinstance(reply.get("password"), str):
            operation.set_password(reply["password"])
        if isinstance(reply.get("anonymous"), bool):
            operation.set_anonymous(reply["anonymous"])
        if reply.get("save") in (0, 1, 2):
            operation.set_password_save(Gio.PasswordSave(reply["save"]))
        operation.reply(Gio.MountOperationResult.HANDLED)

    def stop(self, ident):
        pair = self.operations.get(ident)
        if pair:
            pair[1].cancel()

    def mounted(self, file, result, data):
        ident, uri = data
        try:
            file.mount_enclosing_volume_finish(result)
        except GLib.Error as error:
            if not error.matches(Gio.io_error_quark(), Gio.IOErrorEnum.ALREADY_MOUNTED):
                cancelled = error.matches(Gio.io_error_quark(), Gio.IOErrorEnum.CANCELLED)
                return self.finish(ident, uri, False, "cancelled" if cancelled else error.message)
        self.finish(ident, uri, True, "")

    def finish(self, ident, uri, ok, message):
        if self.operations.pop(ident, None) is None:
            return   # already reported (an abort also ends in `mounted`)
        root = uri
        if ok:
            try:
                mount = Gio.File.new_for_uri(uri).find_enclosing_mount(None)
                root = (mount.get_default_location() or mount.get_root()).get_uri()
            except GLib.Error:
                pass
        self.emit(req=None, event="mounted", id=ident, uri=uri, root=root, ok=ok, message=message)
        self.changed()

    # ---- leaving ----

    def unmount(self, uri, force=False):
        target = None
        if self.monitor is not None:
            for mount in self.monitor.get_mounts():
                root = (mount.get_default_location() or mount.get_root()).get_uri()
                if root == uri:
                    target = mount
                    break
        if target is None:
            return self.emit(req=None, event="eject", path=uri, uri=uri, ok=False, message="that isn't mounted")
        operation = Gio.MountOperation()
        operation.connect("show-processes", self.on_busy, uri)
        done = lambda mount, result, _: self.unmounted(mount, result, uri)
        flags = Gio.MountUnmountFlags.FORCE if force else Gio.MountUnmountFlags.NONE   # force: only when asked to
        if target.can_eject():
            target.eject_with_operation(flags, operation, None, done, None)
        else:
            target.unmount_with_operation(flags, operation, None, done, None)

    def on_busy(self, operation, message, processes, choices, uri):
        """gvfs says it is in use, with the processes it knows of (often none: it doesn't name its own
        folder under /run/user). Nothing is forced or killed here; the window asks the person."""
        names = []
        for pid in processes or []:
            try:
                with open(f"/proc/{int(pid)}/comm", encoding="utf-8", errors="replace") as handle:
                    names.append(handle.read().strip())
            except (OSError, ValueError):
                pass
        self.busy[uri] = sorted(set(names))
        operation.reply(Gio.MountOperationResult.ABORTED)

    def unmounted(self, mount, result, uri):
        try:
            if mount.can_eject():
                mount.eject_with_operation_finish(result)
            else:
                mount.unmount_with_operation_finish(result)
            ok, message, error_busy = True, "", False
        except GLib.Error as error:
            ok, message = False, error.message
            error_busy = error.matches(Gio.io_error_quark(), Gio.IOErrorEnum.BUSY)
        apps = self.busy.pop(uri, None)
        busy = not ok and (apps is not None or error_busy)
        self.emit(req=None, event="eject", path=uri, uri=uri, ok=ok, message="it is in use" if busy else message,
                  busy=busy, apps=apps or [])
        self.changed()
