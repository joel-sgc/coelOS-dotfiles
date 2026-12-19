# Catppuccin Macchiato (https://catppuccin.com/palette), the second-darkest
# of its four flavors. Values verbatim from the official palette (catppuccin/
# palette's palette.json) -- every slot has its own real, distinct color, so
# none need to repeat another slot's value.
#
# The three slots with no Catppuccin equivalent (track/ring/scrim -- see
# onedark.nix's header comment for what they're for) aren't part of the
# official palette; picked the same way catppuccin-mocha.nix did, from
# Macchiato's own tones matching the role each already plays elsewhere.
{
  text = "#cad3f5";
  subtext1 = "#b8c0e0";
  subtext0 = "#a5adcb";
  overlay2 = "#939ab7";
  overlay1 = "#8087a2";
  overlay0 = "#6e738d";
  surface2 = "#5b6078";
  surface1 = "#494d64";
  surface0 = "#363a4f";
  base = "#24273a";
  mantle = "#1e2030";
  crust = "#181926";

  rosewater = "#f4dbd6";
  flamingo = "#f0c6c6";
  pink = "#f5bde6";
  mauve = "#c6a0f6";
  red = "#ed8796";
  maroon = "#ee99a0";
  peach = "#f5a97f";
  yellow = "#eed49f";
  green = "#a6da95";
  teal = "#8bd5ca";
  sky = "#91d7e3";
  sapphire = "#7dc4e4";
  blue = "#8aadf4";
  lavender = "#b7bdf8";

  track = "#494d64"; # = surface1
  ring = "#6e738d"; # = overlay0
  scrim = "#181926"; # = crust
  primary = "#c6a0f6"; # = mauve, Catppuccin's own flagship accent
}
