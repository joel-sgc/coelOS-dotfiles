# Shared by coel-tray-*.sh: finds a StatusNotifierItem's D-Bus service name
# by matching id+title against StatusNotifierWatcher's registered list,
# since QML's SystemTrayItem only exposes those two (not the item's actual
# bus address). Echoes "service path" on stdout for a single unambiguous
# match; on stderr and a non-zero return if none match or more than one
# does, rather than risk acting on the wrong item.
coel_tray_find_sni() {
  local item_id=$1 item_title=$2 raw entries entry service path got_id got_title match=""

  prop() {
    busctl --user --timeout=1 get-property "$1" "$2" org.kde.StatusNotifierItem "$3" 2>/dev/null \
      | grep -o '"[^"]*"' | tr -d '"'
  }

  raw=$(busctl --user --timeout=1 get-property org.kde.StatusNotifierWatcher \
    /StatusNotifierWatcher org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems) || return 1
  mapfile -t entries < <(grep -o '"[^"]*"' <<<"$raw" | tr -d '"')

  for entry in "${entries[@]}"; do
    service=${entry%%/*}
    path=/${entry#*/}
    got_id=$(prop "$service" "$path" Id) || continue
    got_title=$(prop "$service" "$path" Title) || continue
    [ "$got_id" = "$item_id" ] && [ "$got_title" = "$item_title" ] || continue
    if [ -n "$match" ]; then
      echo "coel-tray: multiple items match id=$item_id title=$item_title, refusing to guess" >&2
      return 1
    fi
    match="$service $path"
  done

  if [ -z "$match" ]; then
    echo "coel-tray: no StatusNotifierItem matches id=$item_id title=$item_title" >&2
    return 1
  fi
  echo "$match"
}
