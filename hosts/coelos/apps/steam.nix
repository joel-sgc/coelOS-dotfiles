{ ... }:

# Per-game Steam workarounds, declared instead of clicked into Steam's UI.
# steam-config-nix (flake input) writes them into Steam's own config the
# next time Steam is closed -- Steam rewrites its config from memory on
# exit, so anything written while it's running is discarded. Steam itself
# is enabled in ../apps.nix; this file is only the per-game layer.
#
# To add a game: find its App ID (the number in its store page URL, e.g.
# store.steampowered.com/app/1091500/ -> "1091500") and add an entry under
# `apps`. Full docs and every option:
#   https://different-name.github.io/steam-config-nix/docs/
#
# Things a game entry can carry (all optional, combine freely):
#   compatTool     a Proton build: pkgs.proton-ge-bin, or a name Steam
#                  already has, like "proton_experimental"
#   dllOverrides   Wine DLL overrides, e.g. the winhttp one BepInEx needs
#   env / args     environment variables / extra game arguments
#   winetricks     Windows runtimes installed into the game's prefix
#   files          drop mod files into the game folder or Proton prefix
#   rawLaunchOptions  a classic "VAR=1 %command% -flag" string, as-is
#
# Caveat: anything set by hand in a game's Steam launch-options field gets
# overwritten once the game has an entry here, so move it into
# rawLaunchOptions first.
{
  programs.steam.config = {
    enable = true;

    apps = {
      # `enable = false` keeps a template inert but still type-checked on
      # every rebuild, so it can't rot. Copy one, change the App ID/name,
      # flip `enable` on.

      # A game that needs a specific Proton build.
      "413150" = {
        enable = true;
        name = "Stardew Valley";
        # compatTool = pkgs.proton-ge-bin;
        # Switching Proton builds doesn't reset the game's prefix; delete it
        # to regenerate (saves inside go with it).
      };

      # A game that needs a mod loader (BepInEx): the loader DLL needs
      # telling to prefer the game folder's copy.
      # "1966720" = {
      #   enable = false;
      #   name = "Lethal Company";
      #   dllOverrides.winhttp = "n,b";
      #   # Mod files declared per path, relative to the install folder:
      #   #   files.game.place."BepInEx/plugins/SomeMod.dll".source =
      #   #     ./steam/lethal-company/SomeMod.dll;
      #   # A directory source copies recursively and merges. Use
      #   # `mode = "seed"` on config files the game or you edit in place.
      # };
    };
  };
}
