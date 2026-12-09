"""Hyprland's Screenshare manager (0.55.4) crashes the whole compositor when it tries to wrap a
direct-scanout DRM buffer in a GL renderbuffer while a screencast session is active (hit live by
modules/airplay; the same xdg-desktop-portal-hyprland path is shared by gcast/miracast's "portal"
source, so they are equally exposed). Disabling render:direct_scanout for the lifetime of the
capture avoids that code path entirely, at the cost of a little compositing overhead only while
actively casting. No-op outside Hyprland (or if hyprctl isn't on PATH, as in the test sandbox).
"""

import json
import subprocess

OPTION = "render:direct_scanout"


def _hyprctl(args):
    try:
        return subprocess.run(["hyprctl"] + args, capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None


def get_direct_scanout():
    r = _hyprctl(["-j", "getoption", OPTION])
    if r is None or r.returncode != 0:
        return None
    try:
        return bool(json.loads(r.stdout)["int"])
    except (ValueError, KeyError, TypeError):
        return None


def set_direct_scanout(value):
    _hyprctl(["keyword", OPTION, "1" if value else "0"])


class DirectScanoutGuard:
    """Disables direct_scanout on enter, restores whatever it was on exit. Safe to use even when
    not running Hyprland: get_direct_scanout() returns None and both methods become no-ops."""

    def __enter__(self):
        self._prev = get_direct_scanout()
        if self._prev is True:
            set_direct_scanout(False)
        return self

    def __exit__(self, *exc_info):
        if self._prev is True:
            set_direct_scanout(True)
        return False
