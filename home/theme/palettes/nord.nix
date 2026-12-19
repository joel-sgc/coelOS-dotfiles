# Nord (nordtheme.com). Values verbatim from the official "Colors and
# Palettes" page (nord0 through nord15, in four named groups: Polar Night,
# Snow Storm, Frost, Aurora).
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). Nord publishes only 4 real dark neutral tones
# (nord0-3) and 3 real light ones (nord4-6) against our 12-slot ladder, and
# 5 accent hues (nord11-15) plus 4 Frost blues/teals (nord7-10) against
# Catppuccin's 14 -- every slot with no further real tier repeats the
# nearest one (`rec` below, so that's a reference, not a copy), rather than
# inventing an unpublished shade.
rec {
  # ----- neutrals, darkest to lightest (Polar Night, then Snow Storm) -----
  base = "#2e3440"; # nord0 -- "origin color of the palette", background on dark designs
  mantle = base; # no tier darker than nord0 is published
  crust = base;
  surface0 = "#3b4252"; # nord1 -- elevated UI (status bars, panels, buttons)
  surface1 = surface0;
  surface2 = "#434c5e"; # nord2 -- active line, selection, text highlight
  overlay0 = surface2;
  overlay1 = "#4c566a"; # nord3 -- brightest Polar Night shade; comments, indent guides
  overlay2 = overlay1;
  subtext0 = "#d8dee9"; # nord4 -- variables, constants, attributes, fields
  subtext1 = "#e5e9f0"; # nord5 -- active line/selection on bright designs
  text = "#eceff4"; # nord6 -- plain text and brackets on dark designs

  # ----- accents -----
  red = "#bf616a"; # nord11
  maroon = red; # Nord ships one red, not a separate error tone
  peach = "#d08770"; # nord12, orange
  yellow = "#ebcb8b"; # nord13
  green = "#a3be8c"; # nord14
  teal = "#88c0d0"; # nord8, Frost cyan -- Nord's own documented "primary accent"
  sky = "#8fbcbb"; # nord7, Frost green/teal
  blue = "#81a1c1"; # nord9, Frost blue
  sapphire = "#5e81ac"; # nord10, deep Frost blue
  mauve = "#b48ead"; # nord15, purple
  pink = mauve;
  flamingo = red;
  rosewater = red;
  lavender = mauve;

  # ----- extras with no Catppuccin equivalent -----
  track = surface1;
  ring = overlay0;
  scrim = crust;
  primary = teal; # nord8, Nord's own documented "primary accent"
}
