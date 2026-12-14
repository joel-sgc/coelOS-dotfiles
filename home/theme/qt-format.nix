{ lib }:

# qt6ct's QPalette color-scheme serialization -- shared by home/qt-theme.nix
# (the active theme's deployed colors.conf) and home/theme/precomputed.nix
# (every theme's precomputed bundle), so both render the exact same format.
rec {
  # QPalette color roles in colorScheme = "#ff" + hex, matching qt6ct's
  # own #AARRGGBB format (verified against a real bundled scheme,
  # colors/darker.conf, shipped by the qt6ct package itself).
  argb = hex: "#ff" + (lib.removePrefix "#" hex);

  # Order is QPalette::ColorRole's own declared order (Qt6's qpalette.h),
  # which is what qt6ct iterates when reading/writing these lists. This
  # build predates Qt 6.6's added `Accent` role (qt6ct's own shipped scheme
  # files only have 21 entries, not 22), so it's left out here too.
  roles = [
    "WindowText"
    "Button"
    "Light"
    "Midlight"
    "Dark"
    "Mid"
    "Text"
    "BrightText"
    "ButtonText"
    "Base"
    "Window"
    "Shadow"
    "Highlight"
    "HighlightedText"
    "Link"
    "LinkVisited"
    "AlternateBase"
    "NoRole"
    "ToolTipBase"
    "ToolTipText"
    "PlaceholderText"
  ];

  renderRow = set: lib.concatStringsSep ", " (map (r: argb set.${r}) roles);

  # The full [ColorScheme] file qt6ct reads, given a qt.nix layer's
  # { active, disabledOverrides }.
  colorSchemeFile =
    qt:
    let
      inherit (qt) active;
      disabled = active // qt.disabledOverrides;
    in
    ''
      [ColorScheme]
      active_colors=${renderRow active}
      disabled_colors=${renderRow disabled}
      inactive_colors=${renderRow active}
    '';
}
