{ theme }:

# modules/tty.nix's translation: kmscon's palette-* roles, picked from the
# shared palette. Same slot assignment as the ghostty layer: 8-15 repeat
# 0-7, with overlay1 as the bright black. The hex->decimal conversion
# kmscon's config format wants stays in tty.nix; this only picks colors.
{
  background = theme.base;
  foreground = theme.subtext1;
  black = theme.base;
  red = theme.red;
  green = theme.green;
  yellow = theme.yellow;
  blue = theme.blue;
  magenta = theme.mauve;
  cyan = theme.teal;
  lightGrey = theme.subtext1;
  darkGrey = theme.overlay1;
  white = theme.subtext1;
}
