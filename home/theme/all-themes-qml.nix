{ lib }:

# Renders home/quickshell/widgets/Themes.qml: every theme's own swatch data
# (not just the active one, unlike home/theme/default.nix), for the Themes
# picker modal (home/quickshell/launcher/ThemesModal.qml) to preview without
# touching the real Pal singleton. Wired into the build in
# home/quickshell.nix, next to Pal.qml's own generation.
let
  paletteDir = ./palettes;
  stripExt = n: builtins.substring 0 (builtins.stringLength n - 4) n;
  availableNames = map stripExt (
    builtins.filter (n: builtins.match ".*\\.nix" n != null) (builtins.attrNames (builtins.readDir paletteDir))
  );

  # Backgrounds, both foreground tiers, and the accents -- skipping the
  # slots sparse palettes usually just repeat (rosewater/flamingo/pink/
  # sky/sapphire/lavender).
  fields = [
    "base"
    "mantle"
    "surface2"
    "subtext1"
    "text"
    "red"
    "peach"
    "yellow"
    "green"
    "teal"
    "blue"
    "mauve"
  ];

  entryFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
    in
    "    { name: \"${name}\", "
    + lib.concatStringsSep ", " (map (f: "${f}: \"${theme.${f}}\"") fields)
    + " }";
in
''
pragma Singleton
import Quickshell
import QtQuick

// Every theme's own swatch data, generated from home/theme/palettes/ --
// edit the palettes there, not here. ThemesModal.qml previews from this
// directly (never Pal.*), so browsing never touches the live palette.
Singleton {
  readonly property var all: [
${lib.concatStringsSep ",\n" (map entryFor availableNames)}
  ]
}
''
