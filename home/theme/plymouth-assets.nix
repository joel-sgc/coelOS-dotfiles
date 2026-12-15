# Recolors assets/plymouth-theme's PNGs + coelos.script for one theme --
# same alpha-extraction PNG technique as home/theme/wordmark.nix. Shared by
# modules/boot-splash.nix (the active theme only, for the initrd-embedded
# package and to seed the live directory) and home/theme/precomputed.nix
# (every theme, so coel-theme-switch can swap the live directory without a
# rebuild). coelos.plymouth itself isn't produced here -- its ImageDir/
# ScriptFile/ConsoleLogBackgroundColor differ by *consumer* (the initrd's
# self-contained copy vs. the live, externally-redirected one), not by
# theme, so each caller in modules/boot-splash.nix templates its own.
{ pkgs, lib, theme }:
let
  src = ../../assets/plymouth-theme;
  strip = lib.removePrefix "#";
  byte = hex: i: toString (lib.fromHexString (builtins.substring i 2 (strip hex)));
  baseR = byte theme.base 0;
  baseG = byte theme.base 2;
  baseB = byte theme.base 4;
in
pkgs.runCommand "coelos-plymouth-assets" { nativeBuildInputs = [ pkgs.imagemagick pkgs.gawk ]; } ''
  mkdir -p $out
  cp ${src}/coelos.script $out/
  cp ${src}/*.png $out/
  chmod -R u+w $out
  cd $out

  # Window.SetBackground{Top,Bottom}Color want 0-1 floats, 3 decimal places
  # to match the file's existing precision.
  rf=$(awk "BEGIN{printf \"%.3f\", ${baseR}/255}")
  gf=$(awk "BEGIN{printf \"%.3f\", ${baseG}/255}")
  bf=$(awk "BEGIN{printf \"%.3f\", ${baseB}/255}")
  sed -i "s@^Window.SetBackgroundTopColor(.*);@Window.SetBackgroundTopColor($rf, $gf, $bf);@" coelos.script
  sed -i "s@^Window.SetBackgroundBottomColor(.*);@Window.SetBackgroundBottomColor($rf, $gf, $bf);@" coelos.script

  # These PNGs are flat single-color shapes -- all their real detail
  # (antialiasing, rounded corners) lives in the alpha channel, not RGB
  # variation (same technique as home/theme/wordmark.nix).
  recolor() {
    local f="$1" color="$2" dim
    dim=$(identify -format '%wx%h' "$f")
    magick "$f" -alpha extract _alpha.png
    magick -size "$dim" xc:"$color" _solid.png
    magick _solid.png _alpha.png -alpha off -compose CopyOpacity -composite "$f"
    rm -f _alpha.png _solid.png
  }
  for f in bullet.png entry.png lock.png progress_bar.png; do
    recolor "$f" "${theme.yellow}"
  done
  recolor progress_box.png "${theme.surface2}"
  # primary, not blue: the theme's signature hue (see home/theme/wordmark.nix).
  recolor logo.png "${theme.primary}"
''
