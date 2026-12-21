{
  config,
  pkgs,
  lib,
  ...
}:

let
  shared = import ./theme/default.nix;
  inherit (shared) theme;
  inherit (shared.qt) qssVars;
  qtFormat = import ./theme/qt-format.nix { inherit lib; };

  colorSchemePath = "${config.xdg.configHome}/qt6ct/colors/coelos-onedark.conf";
  styleSheetPath = "${config.xdg.configHome}/qt6ct/qss/coelos.qss";

  qssNames = builtins.attrNames qssVars;
  styleSheet = builtins.replaceStrings (map (n: "@${n}@") qssNames) (
    map (n: qssVars.${n}) qssNames
  ) (builtins.readFile ./theme/qt.qss);

  # KDE apps (Dolphin) colour their views from kdeglobals, not the Qt palette.
  rgb =
    hex:
    lib.concatMapStringsSep "," (
      i: toString (lib.fromHexString (builtins.substring i 2 hex))
    ) [ 1 3 5 ];
  kdeColors = background: foreground: {
    BackgroundNormal = rgb background;
    BackgroundAlternate = rgb background;
    ForegroundNormal = rgb foreground;
    ForegroundInactive = rgb theme.overlay2;
    ForegroundActive = rgb theme.blue;
    ForegroundLink = rgb theme.blue;
    ForegroundVisited = rgb theme.mauve;
    ForegroundNegative = rgb theme.maroon;
    ForegroundNeutral = rgb theme.yellow;
    ForegroundPositive = rgb theme.green;
    DecorationFocus = rgb theme.blue;
    DecorationHover = rgb theme.blue;
  };
  kdeGlobals =
    lib.genAttrs [ "View" "Window" "Header" "Complementary" "Tooltip" ] (_: kdeColors theme.base theme.subtext1)
    // {
      Button = kdeColors theme.surface1 theme.subtext1;
      Selection = kdeColors theme.track theme.blue // {
        ForegroundInactive = rgb theme.subtext1;
      };
    };
  # Set key by key: KDE apps write their own settings into the same file.
  writeKdeGlobals =
    let
      write = group: key: value: ''
        run ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kdeglobals --group "${group}" --key ${key} "${value}"
      '';
    in
    lib.concatStrings (
      lib.mapAttrsToList (
        name: keys: lib.concatStrings (lib.mapAttrsToList (write "Colors:${name}") keys)
      ) kdeGlobals
    )
    + write "Icons" "Theme" "Papirus-Dark";
in
{
  # qt6ct provides both the config GUI and the Qt6 platform-theme plugin
  # (QT_QPA_PLATFORMTHEME=qt6ct, set in home/hyprland.nix) that reads
  # qt6ct.conf -- without it, Qt6 apps (Dolphin, hyprland-share-picker)
  # render in plain light defaults.
  #
  # QT_QPA_PLATFORMTHEME alone isn't enough for KDE Frameworks apps: their
  # Nix wrapper bakes in a QT_PLUGIN_PATH that never includes this
  # package's plugin. home/hyprland.nix's own QT_PLUGIN_PATH (pointed at
  # the home-manager profile's merged plugin dir) is what makes it
  # discoverable.
  #
  # Papirus-Dark (named in qt6ct.conf below) is installed by
  # home/gtk-theme.nix along with the GTK settings.
  home.packages = [
    pkgs.kdePackages.qt6ct
  ];

  home.activation.kdeColors = lib.hm.dag.entryAfter [ "writeBoundary" ] writeKdeGlobals;

  xdg.configFile = {
    "qt6ct/qt6ct.conf".text = ''
      [Appearance]
      style=Fusion
      icon_theme=Papirus-Dark
      custom_palette=true
      color_scheme_path=${colorSchemePath}

      [Fonts]
      general="JetBrains Mono,9,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"
      fixed="JetBrains Mono,9,-1,5,400,0,0,0,0,0,0,0,0,0,0,1"

      [Interface]
      stylesheets=${styleSheetPath}
    '';

    # force: coel-theme-switch overwrites both at runtime, which would
    # otherwise break the next rebuild ("existing file is in the way").
    "qt6ct/qss/coelos.qss" = {
      text = styleSheet;
      force = true;
    };

    "qt6ct/colors/coelos-onedark.conf" = {
      text = qtFormat.colorSchemeFile shared.qt;
      force = true;
    };
  };
}
