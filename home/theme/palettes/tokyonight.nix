# Tokyo Night, the "night" variant (folke/tokyonight.nvim), built in the
# source itself as the "storm" variant with three background overrides
# (lua/tokyonight/colors/night.lua: `vim.deepcopy(storm)` + bg/bg_dark/
# bg_dark1 overrides) -- effective values here are night's own overrides
# where it has one, storm's otherwise.
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). Tokyo Night publishes 11 real neutral tones
# against our 12-slot ladder (base/mantle/crust, surface0-2, overlay0-2,
# subtext0/1, text) and only ~8 distinct accent hues against Catppuccin's 14,
# so some slots alias another's value (`rec` below, so that's a reference,
# not a copy) -- same shape of gap onedark.nix has, filled the same way.
rec {
  # ----- neutrals, darkest to lightest -----
  crust = "#0C0E14"; # bg_dark1, night's own override, darkest
  mantle = "#16161e"; # bg_dark, night's own override
  base = "#1a1b26"; # bg, night's own override -- the main app/window background
  surface0 = "#292e42"; # bg_highlight
  surface1 = "#3b4261"; # fg_gutter
  surface2 = "#414868"; # terminal_black -- elevated/container tone; also QML's border/hover accent
  overlay0 = "#545c7e"; # dark3
  overlay1 = "#565f89"; # comment
  overlay2 = "#737aa2"; # dark5
  subtext0 = "#a9b1d6"; # fg_dark
  subtext1 = subtext0; # no finer tier between fg_dark and fg
  text = "#c0caf5"; # fg

  # ----- accents -----
  red = "#f7768e";
  maroon = "#db4b4b"; # red1 -- an explicit second, more saturated red
  peach = "#ff9e64"; # orange
  yellow = "#e0af68";
  green = "#9ece6a";
  teal = "#7dcfff"; # cyan
  sky = teal;
  blue = "#7aa2f7";
  sapphire = "#2ac3de"; # blue1, a cyan-leaning blue distinct from blue
  mauve = "#9d7cd8"; # purple
  pink = "#bb9af7"; # magenta
  flamingo = red;
  rosewater = red;
  lavender = mauve;

  # ----- extras with no Catppuccin equivalent -----
  track = surface1;
  ring = overlay0;
  scrim = crust;
  primary = blue; # Tokyo Night's own signature hue
}
