{
  pkgs,
  lib,
  config,
  ...
}:

let
  theme = import ./theme/default.nix;

  # Every theme's own subfolder lives under here; coel-theme-switch
  # (home/theme-cache.nix) needs the whole tree to retarget wallpaperDir
  # at runtime.
  wallpapersRoot = ../assets/wallpapers;

  # Wallpapers get the screen frame's inner shadow baked in (one picture per
  # monitor size) instead of Quickshell drawing it live: the shadow is static
  # and as live windows it cost ~100 MB. Baked pictures are cached, never
  # recomputed once they exist:
  #   assets/wallpapers/.shadow-cache/<w>x<h>@<scale>-<crust>/<name>-<hash>.png
  # (git-ignored; ~/Pictures/wallpapers-shadowed points at it; outside the repo,
  # e.g. the guest account, it lives in ~/.cache/coel-wallpaper instead).
  # The numbers below mirror home/quickshell/Border.qml (barHeight -
  # borderWidth, borderWidth, radius); the shadow itself is blur 18, offset 6,
  # 35% of the palette's crust.
  bakeWallpapers = pkgs.writeShellApplication {
    name = "coel-bake-wallpapers";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
      pkgs.gawk
      pkgs.gnused
      pkgs.jq
      pkgs.imagemagick
      pkgs.hyprland
    ];
    text = ''
      # coel-bake-wallpapers path <image> <w> <h> <scale>   print the baked file, baking it if missing
      # coel-bake-wallpapers all [--crust #rrggbb]          bake the whole pool for every known monitor size
      if [ -d "$HOME/.nixos/assets/wallpapers" ] && [ -w "$HOME/.nixos/assets/wallpapers" ]; then
        cache="$HOME/.nixos/assets/wallpapers/.shadow-cache"
      else
        cache="''${XDG_CACHE_HOME:-$HOME/.cache}/coel-wallpaper"
      fi
      mkdir -p "$cache"

      crust=""
      if [ "''${1:-}" = all ] && [ "''${2:-}" = --crust ]; then crust=''${3:-}; fi
      if [ -z "$crust" ]; then
        crust=$(sed -n 's/.*color crust: *"\(#[0-9a-fA-F]*\)".*/\1/p' "$HOME/.nixos/home/quickshell/widgets/Pal.qml" 2>/dev/null || true)
      fi
      crust=''${crust:-#1e2127}

      # Where baked pictures for one monitor size live.
      sizedir() { echo "$cache/$1x$2@$3-''${crust#\#}"; }

      shadow() { # w h scale -> path of the transparent shadow layer for this size
        local w=$1 h=$2 f vh b r sigma offy tmp
        f="$(sizedir "$w" "$h" "$3")/.shadow.png"
        if [ ! -f "$f" ]; then
          mkdir -p "$(dirname "$f")"
          read -r vh b r sigma offy < <(awk -v h="$h" -v s="$3" \
            'BEGIN { printf "%d %d %d %.2f %d", h-32*s, 4*s, 16*s, 9*s, 6*s }')
          tmp=$(mktemp -d "$cache/tmp.XXXXXX")
          {
            magick -size "''${w}x$vh" xc:black -fill white \
              -draw "roundrectangle $b,$b $((w - b - 1)),$((vh - b - 1)) $r,$r" "$tmp/m.png"
            # Silhouette of everything outside the cutout, shifted down and
            # blurred, kept only inside the cutout: a canvas inner shadow.
            magick "$tmp/m.png" \( +clone -negate -roll "+0+$offy" -blur "0x$sigma" \) \
              -compose multiply -composite -evaluate multiply 0.35 "$tmp/a.png"
            magick -size "''${w}x$vh" "xc:$crust" "$tmp/a.png" -alpha off \
              -compose CopyOpacity -composite "$tmp/s.png"
          } 2>/dev/null
          mv -f "$tmp/s.png" "$f"
          rm -rf "$tmp"
        fi
        echo "$f"
      }

      bakedpath() { # image w h scale -> where its baked picture lives
        local base hash
        base=$(basename "$1")
        hash=$(sha256sum "$1" | cut -c1-8)
        echo "$(sizedir "$2" "$3" "$4")/''${base%.*}-$hash.png"
      }

      bake() { # image w h scale -> baked path (existing or freshly made)
        local img=$1 w=$2 h=$3 out sh tmp top
        out=$(bakedpath "$img" "$w" "$h" "$4")
        if [ ! -f "$out" ]; then
          sh=$(shadow "$w" "$h" "$4")
          top=$(awk -v s="$4" 'BEGIN { printf "%d", 32*s }')
          tmp=$(mktemp "$cache/out.XXXXXX.png")
          magick "''${img}[0]" -resize "''${w}x''${h}^" -gravity center -extent "''${w}x$h" \
            "$sh" -gravity northwest -geometry "+0+$top" -compose over -composite \
            -define png:compression-level=1 "$tmp" 2>/dev/null
          mv -f "$tmp" "$out"
        fi
        # Remember the size so a rebuild can bake for it without a session.
        grep -qxF "$w $h $4" "$cache/.sizes" 2>/dev/null || echo "$w $h $4" >> "$cache/.sizes"
        echo "$out"
      }

      case "''${1:-}" in
        path)
          bake "$2" "$3" "$4" "$5"
          ;;
        all)
          pool="$HOME/Pictures/wallpapers"
          sizes=$( { cat "$cache/.sizes" 2>/dev/null || true
                     hyprctl -j monitors 2>/dev/null | jq -r '.[] | "\(.width) \(.height) \(.scale)"' || true; } | sort -u)
          [ -n "$sizes" ] || exit 0
          self=$(readlink -f "$0")
          # Both sizes of one image, several images at once. Skips what exists.
          while read -r w h scale; do
            find -L "$pool" -path '*/.git' -prune -o -type f \
              \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) -print0 |
              xargs -0 -r -P 6 -I{} "$self" path {} "$w" "$h" "$scale" >/dev/null
          done <<< "$sizes"
          ;;
        *)
          echo "Usage: coel-bake-wallpapers path <image> <w> <h> <scale> | all [--crust #rrggbb]" >&2
          exit 1
          ;;
      esac
    '';
  };

  setWallpaper = pkgs.writeShellApplication {
    name = "coel-set-wallpaper";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
      pkgs.hyprland
      pkgs.awww
      bakeWallpapers
    ];
    # awww-daemon (service below) draws the wallpaper and does the swap
    # transition.
    #   --instant   skip the transition (the login pick)
    #   --reapply   redo the current wallpaper (monitor or theme change)
    # The state file is still written: Overview.qml reads it for thumbnails.
    text = ''
      img="" instant=0 reapply=0
      for a in "$@"; do
        case "$a" in
          --instant) instant=1 ;;
          --reapply) reapply=1 ;;
          *) img="$a" ;;
        esac
      done

      state="$XDG_RUNTIME_DIR/coel-wallpaper"
      if [ "$reapply" = 1 ]; then
        [ -f "$state" ] || exit 0
        img=$(cat "$state")
      fi
      if [ -z "$img" ] || [ ! -f "$img" ]; then
        echo "Usage: coel-set-wallpaper <path-to-image> [--instant] | --reapply" >&2
        exit 1
      fi
      if [ "$reapply" = 0 ]; then
        realpath -- "$img" > "$state.tmp"
        mv "$state.tmp" "$state"
        img=$(cat "$state")
      fi

      # The login pick can run before the daemon's socket exists.
      for _ in $(seq 100); do
        awww query >/dev/null 2>&1 && break
        sleep 0.1
      done

      if [ "$instant" = 1 ]; then
        trans=(--transition-type none)
      else
        trans=(--transition-type grow --transition-pos center
          --transition-duration 0.75 --transition-fps 60 --transition-bezier ".22,1,.36,1")
      fi

      # One baked picture per monitor (already cached, or made now), in parallel.
      tmpd=$(mktemp -d)
      names=()
      while read -r name w h scale; do
        i=''${#names[@]}
        names+=("$name")
        { coel-bake-wallpapers path "$img" "$w" "$h" "$scale" 2>/dev/null || echo "$img"; } > "$tmpd/$i" &
      done < <(hyprctl -j monitors 2>/dev/null | jq -r '.[] | "\(.name) \(.width) \(.height) \(.scale)"' || true)
      wait

      for i in "''${!names[@]}"; do
        awww img "$(cat "$tmpd/$i")" -o "''${names[$i]}" "''${trans[@]}"
      done
      rm -rf "$tmpd"

      # No Hyprland to ask: plain wallpaper on every output.
      if [ "''${#names[@]}" = 0 ]; then
        awww img "$img" "''${trans[@]}"
      fi
    '';
  };

  # Symlinked from the vendored set in assets/wallpapers rather than
  # referenced by its ~/.nixos checkout path directly, so the picker below
  # still works even if the repo ever moves.
  wallpaperDir = "Pictures/wallpapers";

  activeWallpapers = wallpapersRoot + "/${theme.activeName}";
  # Not every theme has its own folder yet -- fall back to the whole
  # vendored tree rather than failing the build.
  wallpaperSource =
    if builtins.pathExists activeWallpapers then
      activeWallpapers
    else
      builtins.trace
        "home/wallpaper: no wallpapers for theme \"${theme.activeName}\" yet -- falling back to the whole vendored set"
        wallpapersRoot;

  randomWallpaper = pkgs.writeShellApplication {
    name = "coel-random-wallpaper";
    runtimeInputs = [
      pkgs.findutils
      pkgs.coreutils
      setWallpaper
    ];
    text =
      "WALLPAPER_DIR_REL=${lib.escapeShellArg wallpaperDir}\n"
      + builtins.readFile ./wallpaper/random-wallpaper.sh;
  };
in
{
  # `coel-random-wallpaper` picks from whichever folder this points at;
  # coel-theme-switch retargets it at runtime (force avoids "existing
  # file is in the way" on the next rebuild).
  home.file.${wallpaperDir} = {
    source = wallpaperSource;
    force = true;
  };

  # The baked pictures, browsable next to the originals.
  home.file."Pictures/wallpapers-shadowed".source =
    config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.nixos/assets/wallpapers/.shadow-cache";

  # Fill the cache for every known monitor size on each rebuild; only
  # pictures that aren't cached yet are computed. Not fatal.
  home.activation.bakeWallpapers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    run ${lib.getExe bakeWallpapers} all --crust ${theme.theme.crust} || true
  '';

  home.packages = [
    setWallpaper
    bakeWallpapers
    randomWallpaper
    pkgs.qt6.qtimageformats # webp decoding for Quickshell
    pkgs.awww
  ];

  # Draws the wallpaper on the Background layer (replaces Quickshell's own
  # Wallpaper.qml, which held two full-screen decoded images per monitor).
  # Default (argb) format: `-f bgr` is rejected by Hyprland ("Format invalid").
  systemd.user.services.awww-daemon = {
    Unit = {
      Description = "awww wallpaper daemon";
      ConditionEnvironment = "WAYLAND_DISPLAY";
      After = [ config.wayland.systemd.target ];
      PartOf = [ config.wayland.systemd.target ];
    };
    Service = {
      ExecStart = "${pkgs.awww}/bin/awww-daemon";
      Restart = "on-failure";
      RestartSec = 1;
    };
    Install.WantedBy = [ config.wayland.systemd.target ];
  };
}
