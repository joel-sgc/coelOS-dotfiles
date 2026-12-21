# Central theme resolver. Consumers import this instead of a palette file
# directly, and get both the raw palette (`theme`) and consumer-specific
# translations (`gtk`, `qt`, `palQml`, ...) -- pure `{ theme }:` functions
# in ./layers/ that pick/arrange palette slots into the shape each consumer
# needs. Consumers still own how that shape gets written to an actual file.
#
# The active palette name comes from settings.toml's [theme] table, so
# switching themes is a one-line edit -- but still rebuild-gated, since
# these colors are baked into static files at build time, not re-read by a
# running service. Falls back to "onedark" on a missing file/table/name,
# same "default + warn, never break" rule as coel_settings.py's idle_resolve.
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
