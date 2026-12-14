# Recolors home/quickshell/assets/coelos-wordmark.png from a theme's blue.
# Same technique modules/boot-splash.nix already uses for the Plymouth
# logo: the PNG is flat (2 colors -- transparent and one solid fill, real
# detail lives in the alpha channel), so extract the alpha, flood a new
# layer with the target color, recomposite.
#
# This asset was baked once from One Dark's own blue (#61AFEF) and never
# touched since -- confirmed live, after two full theme switches (every
# other themed surface: the gradient, the selected-user pill border, the
# password input, all correctly Pal-bound) this wordmark alone stayed One
# Dark blue, because nothing in the theme pipeline ever recolored it.
# Used by SessionIntro.qml, Greeter.qml, AuthCard.qml and PowerMenu.qml.
{ pkgs, color }:
let
  src = ../quickshell/assets/coelos-wordmark.png;
in
pkgs.runCommand "coelos-wordmark.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
  dim=$(identify -format '%wx%h' ${src})
  magick ${src} -alpha extract alpha.png
  magick -size "$dim" xc:"${color}" solid.png
  magick solid.png alpha.png -alpha off -compose CopyOpacity -composite $out
''
