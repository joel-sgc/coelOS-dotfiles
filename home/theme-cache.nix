{ pkgs, lib, ... }:

let
  restartQuickshell = import ./quickshell-restart.nix { inherit pkgs; };
  bundles = import ./theme/precomputed.nix { inherit pkgs lib; };

  # Every theme's store path, as a real Nix reference (not a runtime
  # lookup) -- writeText scans its own text for store-path substrings and
  # registers them as references, so as long as this file stays part of
  # the live home-manager generation, every bundle it names is protected
  # from garbage collection too. That's what makes a plain JSON manifest
  # enough: no separate pinning/gc-root step needed.
  manifest = pkgs.writeText "coel-themes.json" (builtins.toJSON (lib.mapAttrs (_: bundle: "${bundle}") bundles));

  themeSwitch = pkgs.writeShellApplication {
    name = "coel-theme-switch";
    runtimeInputs = [
      pkgs.jq
      pkgs.util-linux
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

      # Persisted for the next real rebuild (home/theme/default.nix falls
      # back to this too); --no-apply since its own "apply" would run
      # `hyprctl reload` before the real hyprland.lua below is in place.
      coel-settings set theme.active "$name" --no-apply

      # Updates the login screen (VT1, modules/greeter.nix) with no rebuild
      # and no greetd restart: greeterLauncher re-reads this pointer fresh
      # every time it's invoked (at boot, and after every logout), and
      # looks the name up in its own pregenerated manifest of every theme's
      # already-built bundle. /run/qs-greeter is group-writable by
      # "greeter" (configuration.nix adds this user to it) -- if that
      # membership hasn't taken effect in this shell yet (needs a fresh
      # login after first being added), this one write fails without
      # aborting the rest of the switch.
      if theme_ptr=$(mktemp /run/qs-greeter/active-theme.XXXXXX 2>/dev/null); then
        printf '%s' "$name" > "$theme_ptr"
        # mktemp's default mode is 0600, owner-only -- confirmed live that
        # left the pointer unreadable by the `greeter` system user
        # (modules/greeter.nix's launcher loop runs as it), so every read
        # silently came back empty (2>/dev/null) and it just kept falling
        # back to activeBundle forever, looking exactly like the switch
        # had no effect at all.
        chmod 644 "$theme_ptr"
        mv -f "$theme_ptr" /run/qs-greeter/active-theme
      else
        echo "coel-theme-switch: couldn't update the login screen's theme pointer (group membership not active yet?)" >&2
      fi

      # Hyprland always launches the panel against the live repo path
      # (home/hyprland.nix), not the home-manager-deployed copy, so that's
      # the one that actually matters.
      install -m644 "$bundle/Pal.qml" "$HOME/.nixos/home/quickshell/widgets/Pal.qml"
      # SessionIntro.qml/PowerMenu.qml load this from the live panel process
      # (restarted below) and AuthCard.qml's lock screen spawns fresh each
      # time, so both pick this up without any extra reload step.
      install -m644 "$bundle/wordmark.png" "$HOME/.nixos/home/quickshell/assets/coelos-wordmark.png"
      # Same cache home/hyprland.nix's clearQuickshellQmlCache empties on
      # every rebuild, for the same reason: a stale compiled-QML entry for
      # Pal.qml can survive a content change otherwise. The panel's own
      # restart already sets QML_DISABLE_DISK_CACHE=1 (quickshell-restart.nix)
      # so doesn't strictly need this, but the lock screen's separate
      # process (scripts/coel-hub.py) is the one this really protects.
      rm -rf "$HOME/.cache/quickshell/qmlcache"
      # coel-restart-quickshell ends with `exec quickshell`, a process that
      # never exits on its own -- a plain `&` only backgrounds it *within
      # this script's own job table*, so it stays in this shell's session
      # and process group. Confirmed live: that leaves quickshell attached
      # to whatever terminal ran coel-theme-switch, a later `wait` here
      # blocks forever waiting for a daemon that never finishes, and
      # Ctrl+C on the stuck switch command kills quickshell along with it.
      # `setsid` gives it its own session so none of that reaches it, and
      # `disown` drops it from this shell's job table so there's nothing
      # left to (and nothing here does) wait for.
      pidfile="$XDG_RUNTIME_DIR/coel-quickshell.pid"
      old_pid=$(cat "$pidfile" 2>/dev/null || true)
      setsid coel-restart-quickshell </dev/null >/dev/null 2>&1 &
      disown

      # Confirm it actually came back, rather than assuming -- this exact
      # restart step has silently failed twice already this session (once
      # from set -e aborting on an already-dead PID, once from the
      # detachment bug above), both times with no error and no panel.
      # coel-restart-quickshell itself waits up to ~2s for the old
      # instance to die before relaunching, so poll rather than check once.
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

      # Every target below this point is normally a home-manager-managed
      # symlink into an immutable /nix/store path (confirmed live --
      # ~/.config/gtk-3.0/gtk.css etc. are real symlinks there, not plain
      # files). `rename()` replaces a symlink's own directory entry
      # directly rather than following it (unlike `install`/`>`, which
      # would try to write through the symlink into the read-only store
      # target and fail), and writing to a temp file first means the
      # destination path is never briefly missing -- confirmed live that
      # mattered for hyprland.lua (see looks.lua's comment), so it's used
      # everywhere here rather than just there. The next real rebuild
      # re-links each path back to the (by-then-matching) store path.
      replace() {
        local tmp
        tmp=$(mktemp "$2.XXXXXX")
        install -m644 "$1" "$tmp"
        mv -f "$tmp" "$2"
      }

      # Ghostty watches its theme file and reloads already-open windows on
      # its own; new windows and reopened ones get it regardless.
      replace "$bundle/ghostty-theme" "$HOME/.config/ghostty/themes/onedark-tal7aouy"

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

      # Qt6ct, micro, fastfetch, tty and the boot splash all read their
      # config fresh at their own next launch/boot -- no live reload
      # exists for any of them, so just leaving the right files in place
      # (done by the next real rebuild) is already correct; no action
      # needed here.
      replace "$bundle/qt-colors.conf" "$HOME/.config/qt6ct/colors/coelos-onedark.conf"
      replace "$bundle/qt.qss" "$HOME/.config/qt6ct/qss/coelos.qss"

      # Just the small theme-only module hyprland.lua requires -- never
      # the real hyprland.lua itself, which doesn't change across a theme
      # switch. hyprctl reload re-requires it fresh either way.
      replace "$bundle/looks.lua" "$HOME/.config/hypr/looks.lua"
      hyprctl reload 2>/dev/null || true

      echo "coel-theme-switch: switched to $name"
    '';
  };
in
{
  xdg.configFile."coel/themes.json".source = manifest;
  home.packages = [ themeSwitch ];
}
