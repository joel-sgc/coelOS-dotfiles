{ pkgs, lib, ... }:

let
  phosphorFont = import ./quickshell-phosphor-font.nix { inherit pkgs; };

  # The one QML file templated from the active palette at build time
  # (home/theme/default.nix -> home/theme/layers/pal-qml.nix) -- it carries
  # no icon glyphs, so this doesn't touch the "no Nix-time substitution"
  # guarantee below. Everything else in the tree stays a byte-identical copy.
  palQml = pkgs.writeText "Pal.qml" (import ./theme/default.nix).palQml;
  # The "COEL OS" wordmark, recolored for the active theme (home/theme/
  # wordmark.nix) -- a plain rebuild needs this synced the same way as
  # Pal.qml, independent of coel-theme-switch's own instant-switch copy
  # (home/theme-cache.nix), so a fresh install/first rebuild is correct too.
  wordmark = import ./theme/wordmark.nix { inherit pkgs; color = (import ./theme/default.nix).theme.primary; };
  # Every theme's own swatch data (home/theme/all-themes-qml.nix), for the
  # Themes picker modal to preview without touching the live Pal singleton.
  themesQml = pkgs.writeText "Themes.qml" (import ./theme/all-themes-qml.nix { inherit lib; });
  # One generated preview image per theme (home/theme/preview-svg.nix),
  # same "never touches the live Pal singleton" reasoning as Themes.qml.
  previewFiles = lib.mapAttrs (
    name: svg: pkgs.writeText "${name}.svg" svg
  ) (import ./theme/preview-svg.nix { inherit lib; });
  # install, not cp: writeText's store output is read-only (444), and plain
  # cp preserves that mode on a destination it's creating for the first
  # time -- the next sync of that same file then fails outright ("cannot
  # create regular file ... Permission denied"), confirmed live when
  # everforest.svg's first-ever sync left it 444 in the live repo.
  copyPreviews =
    destDir:
    lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: f: "install -m644 ${f} \"${destDir}/${name}.svg\"") previewFiles
    );
  quickshellTree = pkgs.runCommand "quickshell-config" { } ''
    cp -r ${./quickshell} $out
    chmod -R u+w $out
    cp ${palQml} $out/widgets/Pal.qml
    cp ${themesQml} $out/widgets/Themes.qml
    cp ${wordmark} $out/assets/coelos-wordmark.png
    mkdir -p $out/widgets/previews
    ${copyPreviews "$out/widgets/previews"}
  '';
in
{
  # QtQuick/QML-based desktop shell toolkit. User-facing desktop tooling
  # (same category as waybar), not a system service, so it belongs here
  # rather than configuration.nix's environment.systemPackages -- moved
  # from there.
  #
  # ./quickshell/shell.qml is the actual config (a waybar-style top panel
  # -- see sysPanel/); this wires the whole directory to
  # ~/.config/quickshell, quickshell's default config search path, so
  # `quickshell` picks it up with no -p/-c flag needed. Icon glyphs are
  # resolved at QML runtime by sysPanel/Phosphor.js (String.fromCharCode
  # over a codepoint table), never by a Nix-time text-substitution pass --
  # quickshellTree above overlays the one exception (Pal.qml, no icons in
  # it) onto an otherwise-untouched copy of the directory.
  xdg.configFile."quickshell".source = quickshellTree;

  # Hyprland actually launches quickshell with `-c ~/.nixos/home/quickshell`
  # (home/hyprland.nix's restartQuickshell, and hyprland.lua's `-p` for ipc
  # calls) -- the live repo, not the ~/.config/quickshell copy above, so
  # that every other QML file hot-reloads on edit with no rebuild. That
  # means the generated Pal.qml above is never actually read in normal use
  # unless it's also kept in sync at this path -- confirmed live: a theme
  # switch took effect in ~/.config/quickshell but the running panel (and
  # every later rebuild) kept showing the old palette regardless, since it
  # never loads from there at all.
  home.activation.syncLiveQuickshellPal = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    install -m644 ${palQml} "$HOME/.nixos/home/quickshell/widgets/Pal.qml"
    install -m644 ${themesQml} "$HOME/.nixos/home/quickshell/widgets/Themes.qml"
    install -m644 ${wordmark} "$HOME/.nixos/home/quickshell/assets/coelos-wordmark.png"
    mkdir -p "$HOME/.nixos/home/quickshell/widgets/previews"
    ${copyPreviews "$HOME/.nixos/home/quickshell/widgets/previews"}
  '';

  home.packages = [
    pkgs.quickshell

    # QML language server (qmlls) + formatter (qmlformat) for editing
    # quickshell's own QML config -- editor-side recognition wired up in
    # home/fresh.nix. kdePackages.* rather than the plain qt6.* namespace
    # because that's where nixpkgs packages Qt6's tooling (qmlls etc.).
    pkgs.kdePackages.qtdeclarative

    # Panel typography (text) and icon glyphs (Phosphor, see
    # sysPanel/Phosphor.js) -- deliberately separate fonts/mechanisms, not
    # a Nerd Font mono like rofi/ghostty use, per the panel redesign.
    pkgs.jetbrains-mono
    phosphorFont
  ];
}
