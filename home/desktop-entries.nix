{ pkgs, lib, ... }:

let
  # Every entry here is written directly to $XDG_DATA_HOME/applications,
  # not through home-manager's xdg.desktopEntries option -- that module
  # installs via home.packages into the home-manager profile, which is just
  # one entry among many in $XDG_DATA_DIRS and can lose ordering to a
  # package's own shipped .desktop file (confirmed with rofi's own
  # rofi.desktop beating a Hidden stub meant to mask it). $XDG_DATA_HOME is
  # the desktop-entry spec's one true "user override" location -- every
  # consumer checks it first, unconditionally, so an entry placed here
  # always wins.
  #
  # mkDesktopItem below is just pkgs.makeDesktopItem -- the same builder
  # home-manager's own module uses -- so entry generation itself is
  # unchanged; only the install location is.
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
  # Entries for apps every host has; per-app ones are in hosts/<name>/.
  # A running list of launcher entries that don't belong -- duplicate
  # tools, sub-components better reached through their own umbrella app,
  # or GUIs already configured declaratively elsewhere. Grows as more
  # turn up; add the Desktop ID (the filename without ".desktop", found
  # with e.g. `grep -l '^Name=Cups' /run/current-system/sw/share/applications/*.desktop`)
  # to the list below.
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

  # AppImages that integrate themselves (or get integrated by a helper) drop a
  # .desktop file plus icons into ~/.local/share and never clean up after
  # themselves, so deleting the AppImage leaves a dead launcher behind. On every
  # activation, remove any such hand-made entry whose Exec points at a file
  # under $HOME that no longer exists (plus its per-user icons). Entries from
  # Nix are symlinks and entries without an absolute Exec path (steam, gwenview)
  # are left alone.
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
