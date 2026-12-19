# Catppuccin Frappé (https://catppuccin.com/palette), the second-lightest
# (i.e. least dark) of its four flavors. Values verbatim from the official
# palette (catppuccin/palette's palette.json) -- every slot has its own
# real, distinct color, so none need to repeat another slot's value.
#
# The three slots with no Catppuccin equivalent (track/ring/scrim -- see
# onedark.nix's header comment for what they're for) aren't part of the
# official palette; picked the same way catppuccin-mocha.nix did, from
# Frappé's own tones matching the role each already plays elsewhere.
{
  text = "#c6d0f5";
  subtext1 = "#b5bfe2";
  subtext0 = "#a5adce";
  overlay2 = "#949cbb";
  overlay1 = "#838ba7";
  overlay0 = "#737994";
  surface2 = "#626880";
  surface1 = "#51576d";
  surface0 = "#414559";
  base = "#303446";
  mantle = "#292c3c";
  crust = "#232634";

  rosewater = "#f2d5cf";
  flamingo = "#eebebe";
  pink = "#f4b8e4";
  mauve = "#ca9ee6";
  red = "#e78284";
  maroon = "#ea999c";
  peach = "#ef9f76";
  yellow = "#e5c890";
  green = "#a6d189";
  teal = "#81c8be";
  sky = "#99d1db";
  sapphire = "#85c1dc";
  blue = "#8caaee";
  lavender = "#babbf1";

  track = "#51576d"; # = surface1
  ring = "#737994"; # = overlay0
  scrim = "#232634"; # = crust
  primary = "#ca9ee6"; # = mauve, Catppuccin's own flagship accent
}
