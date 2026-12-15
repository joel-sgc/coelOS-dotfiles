{ pkgs, lib }:

# Builds every available theme's full set of rendered artifacts, not just
# the active one (home/theme/default.nix) -- so switching themes (coel-
# theme-switch, home/theme-cache.nix) means swapping already-built files
# into place, not a Nix rebuild. Each theme's derivation output is just
# plain files; nothing here is deployed on its own, only referenced by the
# manifest in home/theme-cache.nix.
let
  qtFormat = import ./qt-format.nix { inherit lib; };

  paletteDir = ./palettes;
  stripExt = n: builtins.substring 0 (builtins.stringLength n - 4) n;
  availableNames = map stripExt (
    builtins.filter (n: builtins.match ".*\\.nix" n != null) (builtins.attrNames (builtins.readDir paletteDir))
  );

  # home/ghostty.nix hands this same shape to home-manager's own
  # programs.ghostty.themes.<name> option, which renders it in exactly
  # this format internally -- verified against a real build's
  # ~/.config/ghostty/themes/onedark-tal7aouy.
  ghosttyThemeFile =
    g:
    lib.concatLines (
      [
        "background = ${g.background}"
        "cursor-color = ${g.cursorColor}"
        "cursor-text = ${g.cursorText}"
        "foreground = ${g.foreground}"
      ]
      ++ lib.imap0 (i: c: "palette = ${toString i}=${c}") g.palette
      ++ [
        "selection-background = ${g.selectionBackground}"
        "selection-foreground = ${g.selectionForeground}"
      ]
    );

  bundleFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
      gtk = import ./layers/gtk.nix { inherit theme; };
      qt = import ./layers/qt.nix { inherit theme; };
      palQml = import ./layers/pal-qml.nix { inherit theme; };
      ghostty = import ./layers/ghostty.nix { inherit theme; };
      hyprland = import ./layers/hyprland.nix { inherit theme; };
      micro = import ./layers/micro.nix { inherit theme; };
      wordmark = import ./wordmark.nix { inherit pkgs; color = theme.primary; };
      plymouthAssets = import ./plymouth-assets.nix { inherit pkgs lib theme; };

      qssNames = builtins.attrNames qt.qssVars;
      qss = builtins.replaceStrings (map (n: "@${n}@") qssNames) (
        map (n: qt.qssVars.${n}) qssNames
      ) (builtins.readFile ./qt.qss);

      # Just the small theme-only module hyprland.lua requires
      # (home/hyprland/looks.lua) -- not the real ~600-line hyprland.lua,
      # which never changes across a theme switch and so is never touched
      # by it (see looks.lua's own comment for why that split matters).
      looksLua = builtins.replaceStrings
        [ "@blue@" "@yellow@" "@overlay1@" "@base@" "@surface2@" ]
        [ hyprland.blue hyprland.yellow hyprland.overlay1 hyprland.base hyprland.surface2 ]
        (builtins.readFile ../hyprland/looks.lua);
    in
    pkgs.runCommand "coel-theme-${name}" { } ''
      mkdir -p $out
      cp ${pkgs.writeText "Pal.qml" palQml} $out/Pal.qml
      cp ${pkgs.writeText "gtk-colors.css" gtk.colors} $out/gtk-colors.css
      cp ${pkgs.writeText "gtk-filechooser-colors.css" gtk.fileChooserColors} $out/gtk-filechooser-colors.css
      cp ${pkgs.writeText "qt.qss" qss} $out/qt.qss
      cp ${pkgs.writeText "qt-colors.conf" (qtFormat.colorSchemeFile qt)} $out/qt-colors.conf
      cp ${pkgs.writeText "ghostty-theme" (ghosttyThemeFile ghostty)} $out/ghostty-theme
      cp ${pkgs.writeText "micro.colorscheme" micro} $out/micro.colorscheme
      cp ${pkgs.writeText "looks.lua" looksLua} $out/looks.lua
      cp ${wordmark} $out/wordmark.png
      mkdir -p $out/plymouth
      cp ${plymouthAssets}/* $out/plymouth/
      cp ${pkgs.writeText "meta.json" (builtins.toJSON { inherit name; })} $out/meta.json
    '';
in
lib.genAttrs availableNames bundleFor
