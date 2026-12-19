# Rosé Pine (rosepinetheme.com), the "main" (default, darkest) variant --
# not Moon, not the light Dawn variant. Values verbatim from rose-pine/
# palette's own published CSS custom properties.
#
# Field names follow Catppuccin's published slot vocabulary (see onedark.nix's
# header comment for why). Rosé Pine has no tier darker than base, and no
# distinct green or blue hue of its own (confirmed against example/
# Themes.dc.html's own Rosé Pine tuple, which makes the exact same two
# substitutions: green -> pine, blue -> foam) -- every slot with no further
# real tier repeats the nearest one (`rec` below, so that's a reference,
# not a copy), rather than inventing an unpublished shade.
rec {
  # ----- neutrals, darkest to lightest -----
  base = "#191724";
  mantle = base; # no tier darker than base is published
  crust = base;
  surface0 = "#1f1d2e"; # surface
  surface1 = "#26233a"; # overlay
  surface2 = "#403d52"; # highlightMed -- elevated/container tone; also QML's border/hover accent
  overlay0 = "#524f67"; # highlightHigh
  overlay1 = "#6e6a86"; # muted
  overlay2 = "#908caa"; # subtle
  subtext0 = overlay2; # no finer tier between subtle and text
  subtext1 = overlay2;
  text = "#e0def4";

  # ----- accents -----
  red = "#eb6f92"; # love
  maroon = red; # Rosé Pine ships one red, not a separate error tone
  peach = "#ebbcba"; # rose -- closest to an orange of its own
  yellow = "#f6c177"; # gold
  green = "#31748f"; # pine -- Rosé Pine has no green; the same substitution its own listed palette uses
  teal = "#9ccfd8"; # foam
  sky = teal;
  blue = teal; # Rosé Pine has no blue either; foam substitutes, same as green/pine above
  sapphire = blue;
  mauve = "#c4a7e7"; # iris
  pink = mauve;
  flamingo = red;
  rosewater = peach;
  lavender = mauve;

  # ----- extras with no Catppuccin equivalent -----
  track = surface1;
  ring = overlay0;
  scrim = crust;
  primary = mauve; # iris, Rosé Pine's own signature hue
}
