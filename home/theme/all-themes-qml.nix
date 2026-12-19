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
    "maroon"
    "peach"
    "yellow"
    "green"
    "teal"
    "blue"
    "mauve"
  ];

  # Display name and attribution shown in the switcher -- not derived from
  # the id, since "onedark" -> "One Dark" needs a human to say so. Extend
  # this when a new palette file is added. family/variant are forward
  # looking: every palette today is its own single-variant family, but the
  # switcher groups by family so a future Catppuccin Mocha/Macchiato/Frappé
  # split just needs new palette files, no UI change.
  meta = {
    onedark = {
      displayName = "One Dark";
      by = "tal7aouy's VS Code theme";
    };
    catppuccin-mocha = {
      displayName = "Catppuccin Mocha";
      by = "catppuccin.com";
    };
    everforest = {
      displayName = "Everforest";
      by = "sainnhe/everforest";
    };
    catppuccin-macchiato = {
      displayName = "Catppuccin Macchiato";
      by = "catppuccin.com";
    };
    catppuccin-frappe = {
      displayName = "Catppuccin Frappé";
      by = "catppuccin.com";
    };
    tokyonight = {
      displayName = "Tokyo Night";
      by = "folke/tokyonight.nvim";
    };
    dracula = {
      displayName = "Dracula";
      by = "draculatheme.com";
    };
    gruvbox = {
      displayName = "Gruvbox";
      by = "morhetz/gruvbox";
    };
    nord = {
      displayName = "Nord";
      by = "nordtheme.com";
    };
    rosepine = {
      displayName = "Rosé Pine";
      by = "rosepinetheme.com";
    };
  };
  metaFor = name: meta.${name} or { displayName = name; by = ""; };

  entryFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
      m = metaFor name;
    in
    "    { name: \"${name}\", family: \"${name}\", familyName: \"${m.displayName}\", variant: \"\", by: \"${m.by}\", "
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
