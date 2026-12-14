# Central theme resolver. Every consumer (home/gtk-theme.nix, home/qt-theme.nix,
# home/ghostty.nix, home/hyprland.nix, home/hypridle.nix, home/micro.nix,
# modules/tty.nix, home/fastfetch.nix, home/swayimg.nix, modules/greeter.nix)
# imports this instead of a palette file directly, and gets both the raw
# palette (`theme`) and every consumer-specific translation (`gtk`, `qt`,
# `palQml`, `ghostty`, `hyprland`, `hypridle`, `micro`, `tty`, `fastfetch`) --
# the "translation layers" in ./layers/, each a pure `{ theme }:` function
# that picks/arranges palette slots into the shape its one consumer needs.
# Consumers still own how that shape gets written to an actual file --
# layers only decide which colors go where.
#
# The active palette name comes from settings.toml's [theme] table, not a
# hardcoded import, so switching themes is a one-line settings.toml edit
# (see its own comment on why this is one of the few settings.toml keys
# that still needs a rebuild to take effect: these colors are baked into
# static files by Nix at build time, not re-read by a running service).
# A missing file, missing [theme] table, or a name that doesn't match any
# file in ./palettes/ all fall back to "onedark" -- same "default + warn,
# never break" rule the settings.toml Python/Lua readers already follow
# (see home/settings/coel_settings.py's idle_resolve for the precedent).
let
  settingsPath = ../../settings.toml;
  settings = if builtins.pathExists settingsPath then builtins.fromTOML (builtins.readFile settingsPath) else { };
  requested = settings.theme.active or "onedark";

  paletteDir = ./palettes;
  stripExt = n: builtins.substring 0 (builtins.stringLength n - 4) n;
  availableNames = map stripExt (
    builtins.filter (n: builtins.match ".*\\.nix" n != null) (builtins.attrNames (builtins.readDir paletteDir))
  );

  activeName =
    if builtins.elem requested availableNames then
      requested
    else
      builtins.trace
        "home/theme: settings.toml [theme].active is ${builtins.toJSON requested}, not one of ${builtins.toJSON availableNames} -- falling back to \"onedark\""
        "onedark";

  theme = import (paletteDir + "/${activeName}.nix");
in
{
  inherit theme activeName availableNames;

  gtk = import ./layers/gtk.nix { inherit theme; };
  qt = import ./layers/qt.nix { inherit theme; };
  palQml = import ./layers/pal-qml.nix { inherit theme; };
  ghostty = import ./layers/ghostty.nix { inherit theme; };
  hyprland = import ./layers/hyprland.nix { inherit theme; };
  hypridle = import ./layers/hypridle.nix { inherit theme; };
  micro = import ./layers/micro.nix { inherit theme; };
  tty = import ./layers/tty.nix { inherit theme; };
  fastfetch = import ./layers/fastfetch.nix { inherit theme; };
}
