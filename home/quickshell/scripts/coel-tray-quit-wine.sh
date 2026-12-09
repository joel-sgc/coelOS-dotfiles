#!/usr/bin/env bash
# SIGTERMs the process behind a StatusNotifierItem that has no D-Bus method
# for quitting itself -- Wine's XEmbed-to-SNI bridge (used by the
# Genshin/HoYoPlay launcher) exposes only Activate/ContextMenu/
# SecondaryActivate/Scroll, no Quit(). Re-finds the item the same way
# coel-tray-contextmenu.sh does (QML only has id/title, not a bus address),
# then asks D-Bus itself who owns that connection and kills that PID.
set -euo pipefail

item_id=$1
item_title=$2

dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=coel-tray-lib.sh
source "$dir/coel-tray-lib.sh"

match=$(coel_tray_find_sni "$item_id" "$item_title") || exit 1
service=${match%% *}

pid=$(busctl --user --timeout=1 call org.freedesktop.DBus /org/freedesktop/DBus \
  org.freedesktop.DBus GetConnectionUnixProcessID s "$service" | grep -o '[0-9]*')
if [ -z "$pid" ]; then
  echo "coel-tray-quit-wine: couldn't resolve a PID for $service" >&2
  exit 1
fi

kill -TERM "$pid"
