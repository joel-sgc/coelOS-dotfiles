{ theme }:

# home/hyprland.nix's translation: the values its hyprland.lua
# @placeholder@ substitutions need, pre-stripped of "#" (hyprland.lua's
# rgb()/rgba() calls want bare hex, not a leading #).
let
  strip = s: builtins.substring 1 (builtins.stringLength s - 1) s;
in
{
  blue = strip theme.blue;
  yellow = strip theme.yellow;
  overlay1 = strip theme.overlay1;
  base = strip theme.base;
  surface2 = strip theme.surface2;
}
