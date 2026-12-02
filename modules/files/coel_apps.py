"""Which apps can open a file, and how to start one (see coel_files.py).

  {"event": "apps", "req": n, "mime": ..., "apps": [{"id", "name", "terminal", "default"}]}
  {"event": "launch", "req": n, "argv": [...]}          what to run (the window starts it)

The window starts the program itself, so it lives and dies with the window's own
session and not with this helper. A program that needs a terminal is wrapped in the
terminal command the window gives; everything else goes through `gio launch`, which
fills in the file arguments the desktop entry asks for.
"""

import os

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

try:  # newer GLib moves the desktop-entry classes
    gi.require_version("GioUnix", "2.0")
    from gi.repository import GioUnix  # noqa: E402
    DesktopAppInfo = GioUnix.DesktopAppInfo
except (ValueError, ImportError):
    DesktopAppInfo = Gio.DesktopAppInfo


def entry(app, default_id):
    return {"id": app.get_id(), "name": app.get_name(), "terminal": bool(isinstance(app, DesktopAppInfo) and
            app.get_boolean("Terminal")), "default": app.get_id() == default_id}


def list_apps(mime, everything):
    """Apps that handle `mime` (or every app that can be shown), the default first."""
    default = Gio.AppInfo.get_default_for_type(mime, False) if mime else None
    default_id = default.get_id() if default else None
    found = Gio.AppInfo.get_all() if everything else Gio.AppInfo.get_all_for_type(mime)
    seen, out = set(), []
    for app in found:
        if not app.get_id() or app.get_id() in seen or not app.should_show():
            continue
        seen.add(app.get_id())
        out.append(entry(app, default_id))
    out.sort(key=lambda a: (not a["default"], a["name"].casefold()))
    return out


def expand(argv, uris):
    """The desktop entry's Exec arguments with its file placeholders filled in."""
    paths = [p for p in (Gio.File.new_for_uri(u).get_path() for u in uris) if p]
    out = []
    for arg in argv:
        if arg in ("%f", "%u"):
            out += (paths if arg == "%f" else uris)[:1]
        elif arg in ("%F", "%U"):
            out += paths if arg == "%F" else uris
        elif arg in ("%i", "%c", "%k"):
            continue
        else:
            out.append(arg.replace("%%", "%"))
    return out


def command(app_id, uris, terminal):
    try:
        app = DesktopAppInfo.new(app_id)
    except TypeError:  # PyGObject raises where C returns NULL
        app = None
    if app is None:
        raise ValueError("that app isn't installed")
    if not app.get_boolean("Terminal"):
        return ["gio", "launch", app.get_filename(), *uris]
    return [*terminal, *expand(GLib.shell_parse_argv(app.get_commandline())[1], uris)]
