{ theme }:

# home/ghostty.nix's translation: ghostty's theme fields and 16-slot ANSI
# palette, picked from the shared palette. Slots 8-15 repeat 0-7, same as
# ghostty's own bundled themes -- no separate "bright" accents exist here.
{
  background = theme.base;
  foreground = theme.subtext1;
  cursorColor = theme.blue;
  cursorText = theme.base;
  selectionBackground = theme.surface2;
  selectionForeground = theme.subtext1;

  palette = [
    theme.base
    theme.red
    theme.green
    theme.yellow
    theme.blue
    theme.mauve
    theme.teal
    theme.subtext1
    theme.overlay1
    theme.red
    theme.green
    theme.yellow
    theme.blue
    theme.mauve
    theme.teal
    theme.subtext1
  ];
}
