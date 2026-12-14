# tal7aouy's "theme" VS Code extension (github.com/tal7aouy/theme), a personal
# One-Dark-family variant -- values verbatim from its real source
# (extension/src/utils/colors.ts + Theme.json's editor.background/
# button.background), not the canonical Atom One Dark (ghostty's bundled
# "Atom One Dark" and micro's bundled "one-dark.micro" are both that
# canonical variant, confirmed measurably different: e.g. bg #21252b/#21252C
# vs this file's #282c34, purple #c678dd vs #d55fde, green #98c379 vs
# #89ca78).
#
# Field names follow Catppuccin's published slot vocabulary
# (https://catppuccin.com/palette), not because this is a Catppuccin flavor
# (it isn't -- the hex values are One Dark's), but so every consumer speaks
# the same vocabulary a future second palette (Dracula, actual Catppuccin,
# ...) can also fill in. Catppuccin defines 14 accent slots and 12 neutral
# slots; One Dark only has 8 distinct accent hues and 6 distinct neutral
# tiers, so slots with no real analog here just repeat another slot's value
# (`rec` below, so that's a reference, not a copy -- no drift possible). Three
# slots (track/ring/scrim) aren't part of Catppuccin's vocabulary at all;
# they're kept because this UI specifically needs them (progress-bar track,
# border ring, modal backdrop) and Catppuccin has no equivalent role.
#
# Slots that must stay visually distinct from their immediate neighbor for a
# theme to stay legible here: surface0/surface1/surface2 from each other and
# from base (card backgrounds vs. their borders/hover state), and
# mantle/crust from base (sidebars/popups need to read as "behind" the main
# surface). Repeating values elsewhere (accents, overlay/subtext tiers) is
# fine and expected for sparser palettes.
rec {
  # ----- neutrals, lightest to darkest -----
  text = "#d7dae0"; # primary reading text (brighter than subtext1; little used here, mostly notification summaries)
  subtext1 = "#abb2bf"; # the de facto default foreground almost everywhere in this config
  subtext0 = "#9da5b4";
  overlay2 = "#7f848e";
  overlay1 = "#5c6370"; # "comment" in tal7aouy's own naming
  overlay0 = "#4b5263";
  surface2 = "#404754"; # button.background -- elevated/container tone; also QML's border/hover accent
  surface1 = "#2f343e";
  surface0 = "#2c313c";
  base = "#282c34"; # the main app/window background
  mantle = "#21252b"; # darker than base: sidebars, popups
  crust = "#1e2127"; # darkest: text inputs

  # ----- accents -----
  rosewater = red;
  flamingo = red;
  pink = mauve;
  red = "#ef596f"; # coral -- their signature "variable" color
  maroon = "#f44747"; # explicit "error" role in their own colors.ts, distinct from coral
  peach = "#d19a66"; # whiskey
  yellow = "#e5c07b"; # chalky
  green = "#89ca78";
  teal = "#2bbac5"; # fountainBlue
  sky = teal;
  sapphire = blue;
  blue = "#61afef"; # malibu
  lavender = "#74b6fb"; # a lighter blue; no onedark equivalent, used for hover/focus states
  mauve = "#d55fde";

  # ----- extras with no Catppuccin equivalent -----
  track = "#353b45"; # progress bar / usage bar track
  ring = "#6b7385"; # misc border ring
  scrim = "#181a1f"; # modal backdrop overlay (used with alpha)
  primary = blue; # the theme's signature hue -- login/lock screen tint, wordmark
}
