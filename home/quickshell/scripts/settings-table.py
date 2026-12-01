#!/usr/bin/env python3
"""Print one table of settings.toml as JSON (QML can't read TOML).

    settings-table.py modes      -> {"class": {...}, ...}

A missing or broken file prints {} so callers fall back to their defaults.
"""
import json
import os
import socket
import sys
import tomllib

# The shared file with this machine's layered over it, as coel-settings and
# hyprland/settings.lua read them.
paths = [os.path.expanduser(os.environ.get("COEL_SETTINGS", "~/.nixos/settings.toml"))]
if "COEL_HOST_SETTINGS" in os.environ:
    paths.append(os.path.expanduser(os.environ["COEL_HOST_SETTINGS"]))
elif "COEL_SETTINGS" not in os.environ:
    paths.append(os.path.expanduser("~/.nixos/hosts/%s/settings.toml" % socket.gethostname()))


def merge(base, over):
    out = dict(base)
    for k, v in over.items():
        out[k] = merge(out[k], v) if isinstance(v, dict) and isinstance(out.get(k), dict) else v
    return out


data = {}
for path in paths:
    try:
        with open(path, "rb") as f:
            data = merge(data, tomllib.load(f))
    except FileNotFoundError:
        pass
    except (OSError, tomllib.TOMLDecodeError) as e:
        print("settings-table: %s: %s" % (path, e), file=sys.stderr)
for key in (sys.argv[1].split(".") if len(sys.argv) > 1 else []):
    data = data.get(key, {}) if isinstance(data, dict) else {}
print(json.dumps(data))
