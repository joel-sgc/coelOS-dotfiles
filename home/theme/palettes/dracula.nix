# Dracula (draculatheme.com), the "Dracula" (dark) variant. Values verbatim
# from dracula/dracula-theme's own published table (Background, Current
# Line/Selection, Foreground, Comment, Cyan, Green, Orange, Pink, Purple,
# Red, Yellow) -- its spec page transposes Current Line and Comment versus
# the project's own README; the README's values are the ones that match
# the well-known canonical palette, so those are what's used here.
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). Dracula publishes only 2 real neutral tones
# (Background, Current Line/Selection) against our 12-slot ladder, and no
# blue at all -- its own ports commonly substitute Purple for a "blue" slot,
# since Purple is Dracula's main cool/cold accent; that's what blue does
# here too. Every slot with no real analog repeats another slot's value
# (`rec` below, so that's a reference, not a copy), rather than inventing an
# unpublished shade.
rec {
  # ----- neutrals -----
  base = "#282a36"; # Background, the main app/window background
  mantle = base; # Dracula publishes no tier darker than Background
  crust = base;
  surface0 = "#44475a"; # Current Line / Selection -- the one published "elevated" tone
  surface1 = surface0;
  surface2 = surface0;
  overlay0 = surface0;
  overlay1 = "#6272a4"; # Comment -- the de facto default foreground almost everywhere in this config
  overlay2 = overlay1;
  subtext0 = overlay1;
  subtext1 = overlay1;
  text = "#f8f8f2"; # Foreground

  # ----- accents -----
  red = "#ff5555";
  maroon = red; # Dracula ships one red, not a separate error tone
  peach = "#ffb86c"; # Orange
  yellow = "#f1fa8c";
  green = "#50fa7b";
  teal = "#8be9fd"; # Cyan
  sky = teal;
  mauve = "#bd93f9"; # Purple, Dracula's own signature cool accent
  blue = mauve; # no real blue in Dracula's published palette; Purple substitutes, as its own community ports commonly do
  sapphire = blue;
  pink = "#ff79c6";
  flamingo = pink;
  rosewater = pink;
  lavender = mauve;

  # ----- extras with no Catppuccin equivalent -----
  track = surface0;
  ring = overlay0;
  scrim = base;
  primary = mauve; # Dracula's own signature hue -- login/lock screen tint, wordmark
}
