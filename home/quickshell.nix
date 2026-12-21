{ pkgs, lib, ... }:

let
  phosphorFont = import ./quickshell-phosphor-font.nix { inherit pkgs; };

  # The one QML file templated from the active palette at build time; it
  # carries no icon glyphs, so this doesn't touch the "no Nix-time
  # substitution" guarantee below. Everything else is a byte-identical copy.
  palQml = pkgs.writeText "Pal.qml" (import ./theme/default.nix).palQml;
  # Recolored "COEL OS" wordmark, synced the same way as Pal.qml so a
  # fresh install/first rebuild is correct even before coel-theme-switch runs.
  wordmark = import ./theme/wordmark.nix { inherit pkgs; color = (import ./theme/default.nix).theme.primary; };
  # Every theme's swatch data, for the Themes picker modal to preview
  # without touching the live Pal singleton.
  themesQml = pkgs.writeText "Themes.qml" (import ./theme/all-themes-qml.nix { inherit lib; });
  previewFiles = lib.mapAttrs (
    name: svg: pkgs.writeText "${name}.svg" svg
  ) (import ./theme/preview-svg.nix { inherit lib; });
  # install, not cp: writeText's output is read-only (444), and plain cp
  # preserves that mode on a destination it's creating for the first time,
  # so the next sync of that file fails outright (confirmed live with
  # everforest.svg).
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
  # ./quickshell/shell.qml is the actual config (a waybar-style top panel,
  # see sysPanel/); this wires the whole directory to ~/.config/quickshell,
  # quickshell's default config search path. Icon glyphs are resolved at
  # QML runtime by sysPanel/Phosphor.js, never by Nix-time substitution --
  # quickshellTree overlays the one exception (Pal.qml, no icons in it)
  # onto an otherwise-untouched copy of the directory.
  xdg.configFile."quickshell".source = quickshellTree;

  # Hyprland actually launches quickshell against the live repo path
  # (home/hyprland.nix), not the ~/.config/quickshell copy above, so every
  # other QML file hot-reloads on edit with no rebuild. That means the
  # generated Pal.qml is never read in normal use unless it's also kept in
  # sync here -- confirmed live: a theme switch updated ~/.config/quickshell
  # but the running panel kept showing the old palette regardless.
  home.activation.syncLiveQuickshellPal = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    install -m644 ${palQml} "$HOME/.nixos/home/quickshell/widgets/Pal.qml"
    install -m644 ${themesQml} "$HOME/.nixos/home/quickshell/widgets/Themes.qml"
    install -m644 ${wordmark} "$HOME/.nixos/home/quickshell/assets/coelos-wordmark.png"
    mkdir -p "$HOME/.nixos/home/quickshell/widgets/previews"
    ${copyPreviews "$HOME/.nixos/home/quickshell/widgets/previews"}
  '';

  home.packages = [
    pkgs.quickshell

    # QML language server (qmlls) + formatter for editing quickshell's own
    # config. kdePackages.*, not qt6.*: that's where nixpkgs ships it.
    pkgs.kdePackages.qtdeclarative

    # Panel typography and icon glyphs (Phosphor, sysPanel/Phosphor.js) --
    # deliberately separate, not a Nerd Font mono like rofi/ghostty use.
    pkgs.jetbrains-mono
    phosphorFont
  ];
}
