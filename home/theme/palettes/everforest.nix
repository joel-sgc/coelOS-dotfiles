# Everforest (sainnhe/everforest), dark "medium" contrast -- the project's own
# default variant. Values verbatim from its published palette.md (bg0-bg5,
# bg_dim, fg, red/orange/yellow/green/aqua/blue/purple, grey0-grey2), cross-
# checked against example/Themes.dc.html's own Everforest R() tuple, which
# matches exactly.
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). Everforest only has 7 distinct accent hues (red,
# orange, yellow, green, aqua, blue, purple) against Catppuccin's 14, and 2
# dark background tiers (bg0, bg_dim) against Catppuccin's 3 (base/mantle/
# crust) -- same shape of gap onedark.nix has, filled the same way: a slot
# with no real Everforest analog repeats another slot's value (`rec` below,
# so that's a reference, not a copy). crust borrows the "hard" variant's
# bg_dim (#1e2326, also a real published Everforest color, just from a
# different contrast preset) since medium has no third dark tier of its own.
rec {
  # ----- neutrals, lightest to darkest -----
  text = "#d3c6aa"; # fg
  subtext1 = "#9da9a0"; # grey2
  subtext0 = "#859289"; # grey1
  overlay2 = "#7a8478"; # grey0
  overlay1 = "#56635f"; # bg5
  overlay0 = "#4f585e"; # bg4
  surface2 = "#475258"; # bg3 -- elevated/container tone; also QML's border/hover accent
  surface1 = "#3d484d"; # bg2
  surface0 = "#343f44"; # bg1
  base = "#2d353b"; # bg0, the main app/window background
  mantle = "#232a2e"; # bg_dim: darker than base, for sidebars/popups
  crust = "#1e2326"; # darkest: the "hard" variant's bg_dim, borrowed for a third tier

  # ----- accents -----
  rosewater = red;
  flamingo = red;
  pink = mauve;
  red = "#e67e80";
  maroon = red; # Everforest ships one red, not a separate error tone like onedark's coral/coral-error split
  peach = "#e69875"; # orange
  yellow = "#dbbc7f";
  green = "#a7c080";
  teal = "#83c092"; # aqua
  sky = teal;
  sapphire = blue;
  blue = "#7fbbb3";
  lavender = mauve; # no light blue-purple of its own; groups with the purple family instead
  mauve = "#d699b6"; # purple

  # ----- extras with no Catppuccin equivalent -----
  track = surface1; # progress bar / usage bar track
  ring = overlay0; # misc border ring
  scrim = crust; # modal backdrop overlay (used with alpha)
  primary = green; # the theme's signature hue -- login/lock screen tint, wordmark
}
