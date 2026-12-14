{ theme }:

# home/hypridle.nix's translation: hyprlock's background/input-field colors,
# pre-stripped of "#" (hyprlock's rgb()/rgba() want bare hex).
let
  strip = s: builtins.substring 1 (builtins.stringLength s - 1) s;
in
{
  background = strip theme.base;
  outer = strip theme.blue;
  inner = strip theme.base;
  font = strip theme.subtext1;
}
