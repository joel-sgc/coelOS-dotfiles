{ lib }:

# Renders one small SVG mockup per theme (bar + card + terminal block, a
# simplified stand-in for example/Themes.dc.html's richer live-desktop
# preview) for the Themes picker modal (home/quickshell/launcher/
# ThemesModal.qml) to show instead of swatch dots. Generated, not a live
# render: it never touches the Pal singleton, so browsing never recolors
# the real desktop (same reasoning as home/theme/all-themes-qml.nix).
# Qt/QtQuick's Image element loads SVG natively, so no rasterizing step or
# new build dependency is needed.
let
  paletteDir = ./palettes;
  stripExt = n: builtins.substring 0 (builtins.stringLength n - 4) n;
  availableNames = map stripExt (
    builtins.filter (n: builtins.match ".*\\.nix" n != null) (builtins.attrNames (builtins.readDir paletteDir))
  );

  svgFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
    in
    ''
      <svg xmlns="http://www.w3.org/2000/svg" width="240" height="150" viewBox="0 0 240 150">
        <rect width="240" height="150" fill="${theme.base}"/>
        <rect x="0" y="0" width="240" height="14" fill="${theme.mantle}"/>
        <circle cx="10" cy="7" r="3" fill="${theme.blue}"/>
        <circle cx="20" cy="7" r="3" fill="${theme.green}"/>
        <circle cx="30" cy="7" r="3" fill="${theme.yellow}"/>
        <rect x="14" y="26" width="212" height="54" rx="6" fill="${theme.surface2}"/>
        <rect x="24" y="36" width="60" height="6" rx="3" fill="${theme.red}"/>
        <rect x="24" y="48" width="90" height="6" rx="3" fill="${theme.subtext1}"/>
        <rect x="24" y="60" width="40" height="6" rx="3" fill="${theme.teal}"/>
        <rect x="14" y="90" width="212" height="48" rx="6" fill="${theme.mantle}"/>
        <rect x="24" y="100" width="70" height="5" rx="2" fill="${theme.mauve}"/>
        <rect x="24" y="110" width="110" height="5" rx="2" fill="${theme.text}"/>
        <rect x="24" y="120" width="50" height="5" rx="2" fill="${theme.peach}"/>
      </svg>
    '';
in
lib.genAttrs availableNames svgFor
