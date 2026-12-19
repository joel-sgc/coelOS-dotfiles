# Gruvbox (morhetz/gruvbox), dark background, medium contrast (the
# project's own default: `g:gruvbox_contrast_dark` unset/"medium"). Values
# verbatim from colors/gruvbox.vim's own s:gb table -- the "bright_*" accent
# group (the one actually used for a dark background; "faded_*" is for the
# light theme).
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). dark0_hard/dark0/dark0_soft are three alternate
# *contrast presets* for the same bg0 role in Gruvbox's own design (pick one),
# not a tiered ladder -- reused here as one anyway, since they're real
# published values that happen to form a clean, usable gradient. No tier
# exists below dark0_hard, so mantle/crust alias it rather than inventing an
# unpublished shade (`rec` below, so every alias is a reference, not a copy).
rec {
  # ----- neutrals, darkest to lightest -----
  base = "#282828"; # dark0, the real medium-contrast background
  mantle = "#1d2021"; # dark0_hard
  crust = mantle; # no tier darker than dark0_hard is published
  surface0 = "#32302f"; # dark0_soft
  surface1 = "#3c3836"; # dark1
  surface2 = "#504945"; # dark2 -- elevated/container tone; also QML's border/hover accent
  overlay0 = "#665c54"; # dark3
  overlay1 = "#7c6f64"; # dark4
  overlay2 = "#928374"; # gray
  subtext0 = overlay2; # no finer tier between gray and fg1/fg0
  subtext1 = "#ebdbb2"; # fg1, Gruvbox's own normal dark-theme foreground
  text = "#fbf1c7"; # fg0, brighter still

  # ----- accents -----
  red = "#fb4934"; # bright_red
  maroon = "#cc241d"; # neutral_red, an explicit second, less saturated red
  peach = "#fe8019"; # bright_orange
  yellow = "#fabd2f"; # bright_yellow
  green = "#b8bb26"; # bright_green
  teal = "#8ec07c"; # bright_aqua
  sky = teal;
  blue = "#83a598"; # bright_blue
  sapphire = blue;
  mauve = "#d3869b"; # bright_purple
  pink = mauve;
  flamingo = red;
  rosewater = red;
  lavender = mauve;

  # ----- extras with no Catppuccin equivalent -----
  track = surface1;
  ring = overlay0;
  scrim = crust;
  primary = peach; # Gruvbox's own best-known accent (its branding orange)
}
