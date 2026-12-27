{ pkgs, lib, ... }:

let
  restartQuickshell = import ./quickshell-restart.nix { inherit pkgs; };
  bundles = import ./theme/precomputed.nix { inherit pkgs lib; };
  # Same tree home/wallpaper.nix points wallpaperDir at.
  wallpapersRoot = ../assets/wallpapers;

  # writeText's own store-path scanning keeps every bundle a GC root as
  # long as this file is live, so no separate pinning is needed.
  manifest = pkgs.writeText "coel-themes.json" (builtins.toJSON (lib.mapAttrs (_: bundle: "${bundle}") bundles));

  themeSwitch = pkgs.writeShellApplication {
    name = "coel-theme-switch";
    runtimeInputs = [
      pkgs.jq
      pkgs.util-linux
      pkgs.systemd
      restartQuickshell
    ];
    text = ''
      manifest="$HOME/.config/coel/themes.json"
      names() { jq -r 'keys | join(", ")' "$manifest"; }

      name="''${1:-}"
      if [ -z "$name" ]; then
        echo "Usage: coel-theme-switch <name>" >&2
        echo "Available: $(names)" >&2
        exit 1
      fi
      bundle=$(jq -r --arg n "$name" '.[$n] // empty' "$manifest")
      if [ -z "$bundle" ]; then
        echo "coel-theme-switch: unknown theme \"$name\" -- available: $(names)" >&2
        exit 1
      fi

      # Progress for ThemesModal.qml's apply/done sequence -- rewritten
      # whole each step (never appended) so a watcher never sees a
      # half-written line; reset first so a stale file can't read as
      # progress on this switch.
      progress_file="$XDG_RUNTIME_DIR/coel-theme-switch-progress.json"
      progress_steps=()
      mark_step() {
        progress_steps+=("\"$1\"")
        tmp=$(mktemp "$progress_file.XXXXXX")
        { IFS=,; printf '[%s]' "''${progress_steps[*]}"; } > "$tmp"
        mv -f "$tmp" "$progress_file"
      }
      printf '[]' > "$progress_file"

      # --no-apply: its own "apply" would hyprctl-reload before the real
      # hyprland.lua below is in place.
      coel-settings set theme.active "$name" --no-apply

      # Updates the login screen (modules/greeter.nix) with no rebuild or
      # greetd restart -- greeterLauncher re-reads this pointer on every
      # invocation. Persistent, not /run: /run resets on reboot, silently
      # reverting the login screen to the last-rebuilt theme.
      if theme_ptr=$(mktemp /var/lib/qs-greeter/active-theme.XXXXXX 2>/dev/null); then
        printf '%s' "$name" > "$theme_ptr"
        # mktemp defaults to 0600, unreadable by the `greeter` user that
        # actually reads this file.
        chmod 644 "$theme_ptr"
        mv -f "$theme_ptr" /var/lib/qs-greeter/active-theme
      else
        echo "coel-theme-switch: couldn't update the login screen's theme pointer (group membership not active yet?)" >&2
      fi

      # Hyprland launches the panel against the live repo path, not the
      # home-manager-deployed copy.
      install -m644 "$bundle/Pal.qml" "$HOME/.nixos/home/quickshell/widgets/Pal.qml"
      install -m644 "$bundle/wordmark.png" "$HOME/.nixos/home/quickshell/assets/coelos-wordmark.png"
      # The wallpaper has the frame's inner shadow baked in, in the new crust colour.
      coel-set-wallpaper --reapply --instant >/dev/null 2>&1 || true
      (setsid nice -n 19 coel-bake-wallpapers all >/dev/null 2>&1 &)
      rm -rf "$HOME/.cache/quickshell/qmlcache"
      # setsid+disown: coel-restart-quickshell ends in `exec quickshell`,
      # which never exits -- without this it stays attached to whatever
      # ran this script, and a later wait (or ctrl+c) would hang/kill it.
      pidfile="$XDG_RUNTIME_DIR/coel-quickshell.pid"
      old_pid=$(cat "$pidfile" 2>/dev/null || true)
      setsid coel-restart-quickshell </dev/null >/dev/null 2>&1 &
      disown

      # coel-restart-quickshell waits up to ~2s for the old instance to
      # die before relaunching, so poll rather than check once.
      new_pid=""
      for _ in $(seq 1 30); do
        p=$(cat "$pidfile" 2>/dev/null || true)
        if [ -n "$p" ] && [ "$p" != "$old_pid" ] && kill -0 "$p" 2>/dev/null; then
          new_pid="$p"
          break
        fi
        sleep 0.1
      done
      if [ -z "$new_pid" ]; then
        echo "coel-theme-switch: quickshell didn't come back up -- check \$XDG_RUNTIME_DIR/quickshell/by-id/*/log.qslog" >&2
      fi
      mark_step shell

      # Every target below is a home-manager symlink into /nix/store;
      # `mv` replaces the symlink's directory entry itself instead of
      # writing through it into the read-only store target.
      replace() {
        local tmp
        tmp=$(mktemp "$2.XXXXXX")
        install -m644 "$1" "$tmp"
        mv -f "$tmp" "$2"
      }

      # Just the small theme-only module, never the real hyprland.lua.
      replace "$bundle/looks.lua" "$HOME/.config/hypr/looks.lua"
      hyprctl reload 2>/dev/null || true
      mark_step hyprland

      # Ghostty watches its theme file and reloads already-open windows on
      # its own; new windows and reopened ones get it regardless.
      replace "$bundle/ghostty-theme" "$HOME/.config/ghostty/themes/onedark-tal7aouy"
      mark_step ghostty
      # micro/fastfetch/ls/git/bat colors: no live reload exists for any
      # of them -- the files they'll read are only written at the next
      # real rebuild, so there's nothing to do here but say so.
      mark_step micro

      # GTK3's dialog needs the coel_* filechooser tones ahead of the
      # static template (home/gtk-theme.nix's own concatenation order);
      # GTK4 just gets the named colors. Already-open GTK apps only pick
      # this up on their own restart.
      gtk3tmp=$(mktemp "$HOME/.config/gtk-3.0/gtk.css.XXXXXX")
      cat "$bundle/gtk-colors.css" "$bundle/gtk-filechooser-colors.css" "$HOME/.nixos/home/theme/filechooser.css" \
        > "$gtk3tmp"
      mv -f "$gtk3tmp" "$HOME/.config/gtk-3.0/gtk.css"
      replace "$bundle/gtk-colors.css" "$HOME/.config/gtk-4.0/gtk.css"
      systemctl --user try-restart xdg-desktop-portal-gtk.service 2>/dev/null || true
      mark_step gtk

      # Qt6ct reads its config fresh at its own next launch -- no live
      # reload exists for it, but an already-open app keeps its own copy
      # either way, so leaving the new file in place is already correct.
      replace "$bundle/qt-colors.conf" "$HOME/.config/qt6ct/colors/coelos-onedark.conf"
      replace "$bundle/qt.qss" "$HOME/.config/qt6ct/qss/coelos.qss"
      mark_step qt
      # tty (kmscon) colors are baked into a systemd unit's own config and
      # need a privileged restart to pick up -- genuinely rebuild-gated,
      # same as micro/fastfetch above.
      mark_step cli

      # Retargets the pool coel-random-wallpaper draws from; doesn't pick
      # one itself -- ThemesModal.qml's done phase offers that as a choice
      # instead (coel-set-wallpaper), never forced. Not every theme has a
      # wallpaper folder yet.
      wallpapers_src="${wallpapersRoot}/$name"
      if [ -d "$wallpapers_src" ]; then
        ln -sfn "$wallpapers_src" "$HOME/Pictures/wallpapers"
      else
        echo "coel-theme-switch: no wallpapers for \"$name\" yet, leaving the current set in place" >&2
      fi

      # The live (shutdown/reboot) Plymouth splash. /var/lib/coel-plymouth
      # is group-writable by "greeter", so this needs neither rebuild nor root.
      for f in coelos.script bullet.png entry.png lock.png logo.png progress_bar.png progress_box.png; do
        replace "$bundle/plymouth/$f" "/var/lib/coel-plymouth/$f"
      done

      # The boot-time splash (modules/plymouth-boot-sync, eac only) needs
      # a password/fingerprint via pkexec, but the panel restart above
      # drops quickshell's polkit agent registration for ~0.8s -- firing
      # pkexec inside that gap falls back to a text-mode agent that always
      # fails. Wait for polkitd's own re-registered log line instead of
      # guessing a delay. $XDG_SESSION_ID isn't reliably set here, so fall
      # back to loginctl for the session id.
      session_id="''${XDG_SESSION_ID:-}"
      if [ -z "$session_id" ]; then
        while read -r sid uid _ seat _; do
          if [ "$uid" = "$(id -u)" ] && [ "$seat" = "seat0" ]; then session_id="$sid"; break; fi
        done < <(loginctl --no-legend list-sessions 2>/dev/null)
      fi
      timeout 5 journalctl -u polkit -f -n0 2>/dev/null \
        | grep -qm1 "Registered Authentication Agent for unix-session:$session_id .*quickshell" \
        || true
      if [ -x /run/current-system/sw/bin/coel-plymouth-boot-sync ]; then
        if ! /run/current-system/sw/bin/coel-plymouth-boot-sync "$name"; then
          echo "coel-theme-switch: boot-time splash not updated (cancelled, or this system needs a rebuild first)" >&2
        fi
      fi
      mark_step boot

      echo "coel-theme-switch: switched to $name"
    '';
  };
in
{
  xdg.configFile."coel/themes.json".source = manifest;
  home.packages = [ themeSwitch ];
}
