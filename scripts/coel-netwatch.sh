#!/usr/bin/env bash
# Runs "$@" each time NetworkManager comes back as a new process.
#
#   gdbus monitor --system --dest org.freedesktop.NetworkManager ... | coel-netwatch.sh CMD...
#
# Quickshell 0.3.0 connects to NetworkManager once: after a restart (a rebuild
# that changes its settings) the panel shows "no signal, no networks" until the
# shell restarts. home/hyprland.nix runs this to do that.
#
# SETTLE: seconds NetworkManager gets to list its devices before CMD runs.
name=org.freedesktop.NetworkManager
last=

while read -r line; do
  case $line in
    "The name $name does not have an owner")
      # Down when we started: whoever appears next is new to the shell.
      last=${last:--}
      ;;
    "The name $name is owned by "*)
      owner=${line##* }
      if [ -n "$last" ] && [ "$owner" != "$last" ]; then
        sleep "${SETTLE:-2}"
        "$@" || echo "coel-netwatch: $1 failed" >&2
      fi
      last=$owner
      ;;
  esac
done
