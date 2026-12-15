{ pkgs, lib, ... }:

let
  theme = import ./theme/default.nix;

  # Every theme's own subfolder lives under here; coel-theme-switch
  # (home/theme-cache.nix) needs the whole tree to retarget wallpaperDir
  # at runtime.
  wallpapersRoot = ../assets/wallpapers;

  setWallpaper = pkgs.writeShellApplication {
    name = "coel-set-wallpaper";
    runtimeInputs = [ pkgs.coreutils ];
    # Quickshell draws the wallpaper (home/quickshell/Wallpaper.qml). If it
    # isn't up yet, it reads the state file when it starts.
    text = ''
      if [ $# -lt 1 ] || [ ! -f "$1" ]; then
        echo "Usage: coel-set-wallpaper <path-to-image>" >&2
        exit 1
      fi

      state="$XDG_RUNTIME_DIR/coel-wallpaper"
      realpath -- "$1" > "$state.tmp"
      mv "$state.tmp" "$state"
      quickshell ipc -p "$HOME/.nixos/home/quickshell" call wallpaper reload >/dev/null 2>&1 || true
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

  home.packages = [
    setWallpaper
    randomWallpaper
    pkgs.qt6.qtimageformats # webp decoding for Quickshell
  ];
}
