#!/usr/bin/env bash
# Invokes ContextMenu(x,y) on a StatusNotifierItem that has no DBusMenu
# (Menu=/NO_DBUSMENU) -- the generic fallback for Wine's built-in
# XEmbed-to-SNI tray bridge when there's no hardcoded replacement (see
# TrayDropdown.qml for the Genshin/HoYoPlay launcher's one, which needed
# one because calling this also un-minimizes its main window). Quickshell's
# SystemTrayItem.display() only knows how to render a real DBusMenu and
# silently no-ops otherwise, and doesn't expose ContextMenu to QML at all,
# so this does the D-Bus call directly.
set -euo pipefail

item_id=$1
item_title=$2
x=$3
y=$4

dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=coel-tray-lib.sh
source "$dir/coel-tray-lib.sh"

# Wine/XWayland positions ContextMenu's popup using XWayland's own RandR
# layout (what `xrandr` reports), not Hyprland's live layout -- and
# XWayland doesn't resync that layout when monitors move in Hyprland, so
# the two can disagree (confirmed live: `hyprctl monitors` has the external
# display at a different x/y than `xrandr` does). Passing Hyprland-space
# coordinates straight through lands the menu wherever that stale layout
# puts them, which can be nowhere visible. This re-derives the coordinates
# in XWayland's space: find which Hyprland monitor the click was on, take
# its offset into that monitor, then add that offset to the same-named
# monitor's XWayland origin. Falls back to the original coordinates if
# either side can't be read or the monitor can't be matched in both.
translate_coords() {
  local hx=$1 hy=$2 hypr mon name mx my lx ly xrline xw xh xx xy

  hypr=$(hyprctl monitors -j 2>/dev/null) || { echo "$hx $hy"; return; }
  mon=$(jq -r --argjson x "$hx" --argjson y "$hy" '
    .[] | select(.x <= $x and $x < (.x + .width) and .y <= $y and $y < (.y + .height)) |
    "\(.name) \(.x) \(.y)"
  ' <<<"$hypr" 2>/dev/null | head -n1)
  [ -n "$mon" ] || { echo "$hx $hy"; return; }
  read -r name mx my <<<"$mon"
  lx=$((hx - mx)); ly=$((hy - my))

  xrline=$(xrandr 2>/dev/null | grep -E "^${name} connected" | grep -oP '\d+x\d+\+\d+\+\d+' | head -n1)
  [ -n "$xrline" ] || { echo "$hx $hy"; return; }
  IFS='x+' read -r xw xh xx xy <<<"$xrline"
  echo "$((xx + lx)) $((xy + ly))"
}
read -r x y <<<"$(translate_coords "$x" "$y")"

match=$(coel_tray_find_sni "$item_id" "$item_title") || exit 1
# shellcheck disable=SC2086 -- $match is "service path", deliberately unquoted
busctl --user --timeout=1 call $match org.kde.StatusNotifierItem ContextMenu ii "$x" "$y"
