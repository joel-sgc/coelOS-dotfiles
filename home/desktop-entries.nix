{ pkgs, lib, ... }:

let
  # Written directly to $XDG_DATA_HOME/applications, not through
  # home-manager's xdg.desktopEntries: that installs into the profile,
  # just one entry among many in $XDG_DATA_DIRS, and can lose ordering to
  # a package's own shipped .desktop file (confirmed with rofi.desktop
  # beating a Hidden stub meant to mask it). $XDG_DATA_HOME always wins.
  mkDesktopItem =
    id: args:
    pkgs.makeDesktopItem (
      {
        name = id;
        type = "Application";
      }
      // args
    );

  # --- Menu declutter -------------------------------------------------
  # Launcher entries that don't belong: duplicate tools, sub-components
  # better reached through their own umbrella app, GUIs already configured
  # declaratively elsewhere. Find a Desktop ID with e.g.
  # `grep -l '^Name=Cups' /run/current-system/sw/share/applications/*.desktop`.
  hiddenDesktopIds = [
    "cups" # printing config GUI; services.printing is already wired declaratively (configuration.nix), don't need the launcher
    "qt6ct" # Qt theme is wired declaratively (home/qt-theme.nix), don't need the GUI

    "org.kde.kdeconnect.nonplasma" # "KDE Connect Indicator" -- the systray applet, not launched directly
    "org.kde.kdeconnect.sms" # KDE Connect's SMS app specifically; org.kde.kdeconnect.app (the main KDE Connect entry) stays visible
    "nixos-manual"
    "uuctl" # UWSM's dmenu front end for user units; `systemctl --user` does the job
  ];

  hiddenEntries = builtins.listToAttrs (
    map (id: {
      name = id;
      value = mkDesktopItem id {
        desktopName = id; # irrelevant once Hidden, just needs to be present
        extraConfig.Hidden = "true";
      };
    }) hiddenDesktopIds
  );

in
{
  home.file = lib.mapAttrs' (id: item: {
    name = ".local/share/applications/${id}.desktop";
    value.source = "${item}/share/applications/${id}.desktop";
  }) hiddenEntries;

  # AppImages that self-integrate drop a .desktop file plus icons into
  # ~/.local/share and never clean up, so deleting the AppImage leaves a
  # dead launcher behind. On every activation, remove any hand-made entry
  # whose Exec points at a now-missing file under $HOME (plus its icons).
  # Entries from Nix are symlinks and are left alone, as are entries
  # without an absolute Exec path (steam, gwenview).
  home.activation.pruneDeadDesktopEntries = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    apps="$HOME/.local/share/applications"
    if [ -d "$apps" ]; then
      for f in "$apps"/*.desktop; do
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        exe=$(sed -n 's/^Exec=//p' "$f" | head -n 1)
        case "$exe" in
          \"*) exe=''${exe#\"}; exe=''${exe%%\"*} ;;
          *) exe=''${exe%% *} ;;
        esac
        case "$exe" in
          "$HOME"/*) [ -e "$exe" ] && continue ;;
          *) continue ;;
        esac
        icon=$(sed -n 's/^Icon=//p' "$f" | head -n 1)
        $DRY_RUN_CMD rm -f "$f"
        case "$icon" in
          ""|*/*) ;;
          *) $DRY_RUN_CMD rm -f "$HOME"/.local/share/icons/hicolor/*/apps/"$icon".png "$HOME"/.local/share/icons/hicolor/*/apps/"$icon".svg ;;
        esac
        echo "removed dead desktop entry: $(basename "$f")"
      done
    fi
  '';
}
