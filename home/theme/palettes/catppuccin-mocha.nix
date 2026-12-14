# Catppuccin Mocha (https://catppuccin.com/palette), the darkest of its four
# flavors. Values are verbatim from the published palette -- unlike
# onedark.nix, every one of the 26 standard slots here has its own real,
# distinct color, so none of them need to repeat another slot's value.
#
# The three slots with no Catppuccin equivalent (track/ring/scrim -- see
# onedark.nix's header comment for what they're for) aren't part of the
# official palette; picked from Mocha's own tones to match the role each
# already plays elsewhere: track and ring are both border/accent greys one
# step apart, scrim is the darkest tone, for a modal backdrop used with alpha.
{
  text = "#cdd6f4";
  subtext1 = "#bac2de";
  subtext0 = "#a6adc8";
  overlay2 = "#9399b2";
  overlay1 = "#7f849c";
  overlay0 = "#6c7086";
  surface2 = "#585b70";
  surface1 = "#45475a";
  surface0 = "#313244";
  base = "#1e1e2e";
  mantle = "#181825";
  crust = "#11111b";

  rosewater = "#f5e0dc";
  flamingo = "#f2cdcd";
  pink = "#f5c2e7";
  mauve = "#cba6f7";
  red = "#f38ba8";
  maroon = "#eba0ac";
  peach = "#fab387";
  yellow = "#f9e2af";
  green = "#a6e3a1";
  teal = "#94e2d5";
  sky = "#89dceb";
  sapphire = "#74c7ec";
  blue = "#89b4fa";
  lavender = "#b4befe";

  track = "#45475a"; # = surface1
  ring = "#6c7086"; # = overlay0
  scrim = "#11111b"; # = crust
  primary = "#cba6f7"; # = mauve, Catppuccin's own flagship accent -- login/lock screen tint, wordmark
}
