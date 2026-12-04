"""coel's xdg-desktop-portal backend for file choosers (org.freedesktop.impl.portal.FileChooser).

Apps ask the portal for a file ("Open", "Save as"...); the portal asks this service, which
opens coel Files in picker mode and gives the answer back. One window per request, in its
own process, so a stuck picker can't take anything else down.

The window is started as `$COEL_PICKER_CMD [folder]` (default: coel-files) with the request
as JSON in COEL_FILES_PICK; it writes its answer to the file named in the request and exits:

  request  {"mode": "open" | "folder" | "save" | "savefiles", "title", "accept", "multiple",
            "folder": uri | "", "name": str, "names": [str],
            "filters": [{"name", "rules": [["glob", "*.[pP][nN][gG]"] | ["mime", "image/*"]], "also": [subtypes]}],
            "filter": index | -1, "result": path}
  answer   {"uris": [...], "filter": index | -1}        (nothing written: cancelled)

Response codes to the portal: 0 chosen, 1 cancelled (the window closed without an answer),
2 anything else (it crashed, was killed, or what it wrote makes no sense). The portal's
`choices` (extra drop-downs and check boxes) are not shown; their defaults are returned.
"""

import json
import os
import shutil
import signal
import sys
import tempfile
from urllib.parse import unquote, urlparse

import warnings

import gi

# PyGObject marks the calls this service needs (register_object, unix_signal_add) as deprecated
# for newer replacements that older versions lack; the warnings would only fill the journal.
warnings.simplefilter("ignore")
gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

BUS_NAME = "org.freedesktop.impl.portal.desktop.coel"
OBJECT = "/org/freedesktop/portal/desktop"
IDLE_SECONDS = int(os.environ.get("COEL_PORTAL_IDLE", "60"))  # quit when nothing has been asked for this long
MAX_FILTERS, MAX_RULES, MAX_NAMES = 64, 64, 1000

INTERFACES = Gio.DBusNodeInfo.new_for_xml("""
<node>
  <interface name="org.freedesktop.impl.portal.FileChooser">
    <method name="OpenFile">
      <arg type="o" name="handle" direction="in"/><arg type="s" name="app_id" direction="in"/>
      <arg type="s" name="parent_window" direction="in"/><arg type="s" name="title" direction="in"/>
      <arg type="a{sv}" name="options" direction="in"/>
      <arg type="u" name="response" direction="out"/><arg type="a{sv}" name="results" direction="out"/>
    </method>
    <method name="SaveFile">
      <arg type="o" name="handle" direction="in"/><arg type="s" name="app_id" direction="in"/>
      <arg type="s" name="parent_window" direction="in"/><arg type="s" name="title" direction="in"/>
      <arg type="a{sv}" name="options" direction="in"/>
      <arg type="u" name="response" direction="out"/><arg type="a{sv}" name="results" direction="out"/>
    </method>
    <method name="SaveFiles">
      <arg type="o" name="handle" direction="in"/><arg type="s" name="app_id" direction="in"/>
      <arg type="s" name="parent_window" direction="in"/><arg type="s" name="title" direction="in"/>
      <arg type="a{sv}" name="options" direction="in"/>
      <arg type="u" name="response" direction="out"/><arg type="a{sv}" name="results" direction="out"/>
    </method>
  </interface>
  <interface name="org.freedesktop.impl.portal.Request">
    <method name="Close"/>
  </interface>
</node>
""")


# ----- turning the portal's options into the picker's request -----

def bytes_path(value):
    """A path the portal sends as a NUL-terminated byte array."""
    if not isinstance(value, (bytes, bytearray, list, tuple)):
        return ""
    raw = bytes(value).rstrip(b"\0")
    path = os.fsdecode(raw)
    return path if path.startswith("/") and "\0" not in path else ""


def safe_name(name):
    """One file name, or "" when it is not one."""
    if not isinstance(name, str) or "\0" in name or "/" in name or name in ("", ".", ".."):
        return ""
    return name


def read_filters(options):
    """[(name, [(kind, pattern)])] from the portal's `filters`, and the index of `current_filter`."""
    filters = []
    for entry in (options.get("filters") or [])[:MAX_FILTERS]:
        try:
            name, rules = entry
            filters.append((str(name), [(int(k), str(p)) for k, p in list(rules)[:MAX_RULES] if int(k) in (0, 1)]))
        except (TypeError, ValueError):
            continue
    current = options.get("current_filter")
    chosen = -1
    if current:
        try:
            name, rules = current
            want = (str(name), [(int(k), str(p)) for k, p in rules])
            if want in filters:
                chosen = filters.index(want)
            else:
                filters.append(want)
                chosen = len(filters) - 1
        except (TypeError, ValueError):
            pass
    elif filters:
        chosen = 0
    return filters, chosen


def subtypes(rules):
    """The registered types that are also what the MIME rules ask for, as GTK's chooser counts them:
    text/plain takes .md and .py, application/zip takes .docx. (Wildcards and "any file" are the
    window's own business.)"""
    wanted = [p for k, p in rules if k == 1 and "*" not in p and p != "application/octet-stream"]
    if not wanted:
        return []
    return sorted(t for t in Gio.content_types_get_registered()
                  if any(t != w and Gio.content_type_is_a(t, w) for w in wanted))[:1000]


def filter_for_window(name, rules):
    out = {"name": name, "rules": [["glob" if k == 0 else "mime", p] for k, p in rules]}
    also = subtypes(rules)
    if also:
        out["also"] = also
    return out


def make_request(kind, title, options, result_path):
    """The picker's request for a call to OpenFile / SaveFile / SaveFiles."""
    filters, chosen = read_filters(options)
    request = {
        "title": title if isinstance(title, str) else "",
        "accept": options.get("accept_label") if isinstance(options.get("accept_label"), str) else "",
        "multiple": options.get("multiple") is True,
        "folder": "", "name": "", "names": [],
        "filters": [filter_for_window(n, rules) for n, rules in filters],
        "filter": chosen,
        "result": result_path,
    }
    request["accept"] = request["accept"].replace("_", "")  # GTK-style mnemonics: "_Open"
    folder = bytes_path(options.get("current_folder"))
    if kind == "OpenFile":
        request["mode"] = "folder" if options.get("directory") is True else "open"
    elif kind == "SaveFile":
        request["mode"] = "save"
        name = safe_name(options.get("current_name"))
        current = bytes_path(options.get("current_file"))
        if current:
            folder = folder or os.path.dirname(current)
            name = name or safe_name(os.path.basename(current))
        request["name"] = name
    else:
        request["mode"] = "savefiles"
        files = options.get("files") or []
        names = [safe_name(os.path.basename(bytes_path(f))) for f in list(files)[:MAX_NAMES]]
        request["names"] = [n for n in names if n]
    if folder:
        request["folder"] = folder
    return request


def local_uri(uri, resolve=None):
    """A file:// URI for what was chosen, or "" when it has none. Apps asking a portal for a file can only
    open local paths; a place gvfs mounted (sftp://, smb://, an MTP phone) has one under
    /run/user/<uid>/gvfs, which GIO knows as the file's path."""
    parsed = urlparse(uri)
    if "\0" in uri:
        return ""
    if parsed.scheme == "file":
        return uri if unquote(parsed.path).startswith("/") else ""
    if resolve is None:
        resolve = lambda u: Gio.File.new_for_uri(u).get_path()
    try:
        path = resolve(uri)
    except Exception:
        return ""
    return Gio.File.new_for_path(path).get_uri() if path and path.startswith("/") else ""


def read_answer(path, request, resolve=None):
    """(response code, results dict) from what the window wrote; None for a bad answer."""
    try:
        with open(path, encoding="utf-8") as handle:
            answer = json.load(handle)
    except FileNotFoundError:
        return 1, {}
    except (OSError, ValueError):
        return None
    uris = answer.get("uris") if isinstance(answer, dict) else None
    if not isinstance(uris, list) or not uris or not all(isinstance(u, str) for u in uris):
        return None
    uris = [local_uri(u, resolve) for u in uris]
    if not all(uris):
        return None
    results = {"uris": GLib.Variant("as", uris)}
    index = answer.get("filter")
    if isinstance(index, int) and 0 <= index < len(request["filters"]):
        chosen = request["filters"][index]
        results["current_filter"] = GLib.Variant(
            "(sa(us))", (chosen["name"], [(0 if kind == "glob" else 1, pattern) for kind, pattern in chosen["rules"]]))
    return 0, results


def default_choices(options):
    """What the portal's extra controls would have said untouched: [(id, initial value)]."""
    out = []
    for entry in options.get("choices") or []:
        try:
            out.append((str(entry[0]), str(entry[3])))
        except (IndexError, TypeError):
            continue
    return out


# ----- the service -----

class Pending:
    def __init__(self, invocation, request, folder, directory, process):
        self.invocation, self.request, self.folder, self.process = invocation, request, folder, process
        self.directory = directory
        self.closed = False
        self.registration = None


class Portal:
    def __init__(self, connection):
        self.connection = connection
        self.pending = {}
        self.idle = 0
        self.loop = None
        self.arm_idle()
        info = INTERFACES.lookup_interface("org.freedesktop.impl.portal.FileChooser")
        self.chooser = connection.register_object(OBJECT, info, self.on_call, None, None)

    # idle quit: D-Bus activation starts us again
    def arm_idle(self):
        if self.idle:
            GLib.source_remove(self.idle)
        self.idle = GLib.timeout_add_seconds(IDLE_SECONDS, self.on_idle) if IDLE_SECONDS > 0 else 0

    def on_idle(self):
        if self.pending:
            return True
        if self.loop:
            self.loop.quit()
        self.idle = 0
        return False

    def on_call(self, connection, sender, path, interface, method, params, invocation):
        if method not in ("OpenFile", "SaveFile", "SaveFiles"):
            return invocation.return_dbus_error("org.freedesktop.DBus.Error.UnknownMethod", method)
        try:
            handle, _app, _parent, title, options = params.unpack()
            self.start(method, handle, title, options, invocation)
        except Exception as error:  # a bad request must not take the service down
            print("coel-portal: " + method + ": " + repr(error), file=sys.stderr)
            invocation.return_value(GLib.Variant("(ua{sv})", (2, {})))

    def start(self, method, handle, title, options, invocation):
        self.arm_idle()
        scratch = tempfile.mkdtemp(prefix="coel-pick-", dir=os.environ.get("XDG_RUNTIME_DIR") or None)
        result_path = os.path.join(scratch, "answer.json")
        request = make_request(method, title, options, result_path)
        command = (os.environ.get("COEL_PICKER_CMD") or "coel-files").split() + ([request["folder"]] if request["folder"] else [])
        launcher = Gio.SubprocessLauncher.new(Gio.SubprocessFlags.NONE)
        launcher.setenv("COEL_FILES_PICK", json.dumps(request), True)
        try:
            process = launcher.spawnv(command)
        except GLib.Error as error:
            shutil.rmtree(scratch, ignore_errors=True)
            print("coel-portal: could not start the picker: " + error.message, file=sys.stderr)
            return invocation.return_value(GLib.Variant("(ua{sv})", (2, {})))
        pending = Pending(invocation, request, scratch, options.get("directory") is True, process)
        pending.options = options
        pending.handle = handle
        self.pending[handle] = pending
        info = INTERFACES.lookup_interface("org.freedesktop.impl.portal.Request")
        try:  # the portal asks to cancel by calling Close on this object
            pending.registration = self.connection.register_object(handle, info, self.on_request_call, None, None)
        except GLib.Error:
            pending.registration = None
        process.wait_async(None, self.on_exit, handle)

    def on_request_call(self, connection, sender, path, interface, method, params, invocation):
        invocation.return_value(None)
        pending = self.pending.get(path)
        if pending and not pending.closed:
            pending.closed = True
            pending.process.force_exit()

    def on_exit(self, process, result, handle):
        pending = self.pending.pop(handle, None)
        if pending is None:
            return
        try:
            process.wait_finish(result)
            ok = process.get_if_exited() and process.get_exit_status() == 0
        except GLib.Error:
            ok = False
        if pending.closed:
            code, results = 2, {}
        else:
            answer = read_answer(os.path.join(pending.folder, "answer.json"), pending.request)
            if answer is None:
                code, results = 2, {}
            elif answer[0] == 1 and not ok:
                code, results = 2, {}   # no answer and not a clean exit: it died
            else:
                code, results = answer
        if code == 0:
            results["choices"] = GLib.Variant("a(ss)", default_choices(pending.options))
        shutil.rmtree(pending.folder, ignore_errors=True)
        if pending.registration:
            self.connection.unregister_object(pending.registration)
        pending.invocation.return_value(GLib.Variant("(ua{sv})", (code, results)))
        self.arm_idle()


def main():
    loop = GLib.MainLoop()
    state = {}

    def acquired(connection, name):
        state["portal"] = Portal(connection)
        state["portal"].loop = loop

    def lost(connection, name):
        print("coel-portal: could not own " + name, file=sys.stderr)
        loop.quit()

    Gio.bus_own_name(Gio.BusType.SESSION, BUS_NAME, Gio.BusNameOwnerFlags.NONE, acquired, None, lost)
    for sig in (signal.SIGINT, signal.SIGTERM):
        GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, sig, lambda: loop.quit() or False)
    loop.run()


if __name__ == "__main__":
    main()
