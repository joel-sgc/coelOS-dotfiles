#!/usr/bin/env bash
#
# Recolors the CoelOS Plymouth boot-splash assets (lock/entry/bullet/
# progress bar+box, and the logo) to new target colors, while preserving
# each file's exact alpha channel (shape/edge antialiasing). These are
# flat single-color glyphs, not gradient-shaded art -- all their "detail"
# lives in alpha, not RGB variation (confirmed by inspecting their
# histograms), so a plain flat recolor-preserving-alpha reproduces the
# original look exactly, just in a new color.
#
# A manual preview tool only -- modules/boot-splash.nix already does this
# same recolor, from the same source assets, automatically on every
# `nixos-rebuild switch`, driven by settings.toml's active theme. This
# script exists for previewing an arbitrary one-off palette (not
# necessarily one of home/theme/palettes/*.nix) without a rebuild; it
# overwrites assets/plymouth-theme/ in place, so `git diff`/`git checkout
# --` it afterward if you don't want to commit the preview.
#
# Usage: recolor-plymouth-theme.sh [--logo COLOR] [--accent COLOR] [--track COLOR]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
THEME="$SCRIPT_DIR/../home/theme/default.nix"

# primary, not blue: the theme's signature hue (see home/theme/palettes/*
# "primary" slot) -- matches modules/boot-splash.nix and modules/
# greeter.nix's own cageSplash, so a preview here looks like the real thing.
LOGO_COLOR="$(nix eval --raw -f "$THEME" theme.primary)" # logo.png fill
ACCENT_COLOR="$(nix eval --raw -f "$THEME" theme.yellow)" # bullet / entry / lock / progress_bar fill
TRACK_COLOR="$(nix eval --raw -f "$THEME" theme.surface2)" # progress_box fill -- deliberately
                         # different from ACCENT_COLOR, otherwise the growing
                         # progress_bar blends into its own track and the fill
                         # animation stops being visible

# The one real directory modules/boot-splash.nix's themePackages actually
# builds from.
TARGET_DIR="$SCRIPT_DIR/../assets/plymouth-theme"

usage() {
  cat <<EOF
Usage: $(basename "$0") [--logo COLOR] [--accent COLOR] [--track COLOR]

Recolors the Plymouth theme assets in:
  $TARGET_DIR

  --logo COLOR    logo.png fill (default: $LOGO_COLOR)
  --accent COLOR  bullet/entry/lock/progress_bar fill (default: $ACCENT_COLOR)
  --track COLOR   progress_box fill -- keep distinct from --accent, or the
                  progress bar will blend into its own track (default: $TRACK_COLOR)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --logo) LOGO_COLOR="$2"; shift 2 ;;
    --accent) ACCENT_COLOR="$2"; shift 2 ;;
    --track) TRACK_COLOR="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

command -v magick >/dev/null || { echo "ImageMagick's 'magick' not found in PATH" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Recolors a single flat-color PNG in place, keeping its alpha channel
# byte-for-byte identical to the source.
recolor_flat() {
  local f="$1" color="$2" path="$TARGET_DIR/$f.png" dim
  dim="$(identify -format '%wx%h' "$path")"
  magick "$path" -alpha extract "$WORK/alpha.png"
  magick -size "$dim" xc:"$color" "$WORK/solid.png"
  magick "$WORK/solid.png" "$WORK/alpha.png" -alpha off -compose CopyOpacity -composite "$path"
}

for f in bullet entry lock progress_bar; do
  recolor_flat "$f" "$ACCENT_COLOR"
done
recolor_flat progress_box "$TRACK_COLOR"
recolor_flat logo "$LOGO_COLOR"

echo "Recolored Plymouth theme assets in $TARGET_DIR:"
echo "  logo:   $LOGO_COLOR"
echo "  accent: $ACCENT_COLOR (bullet/entry/lock/progress_bar)"
echo "  track:  $TRACK_COLOR (progress_box)"
echo
echo "This is a preview only -- modules/boot-splash.nix recolors the same"
echo "source assets automatically on every rebuild, from settings.toml's"
echo "active theme. 'git checkout -- assets/plymouth-theme' to discard this."
