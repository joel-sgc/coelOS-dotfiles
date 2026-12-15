{ lib, ... }:

let
  shared = import ./theme/default.nix;
  inherit (shared) ghostty;
in
{
  programs.ghostty = {
    enable = true;

    # Ghostty's bundled "Atom One Dark" is the canonical Atom palette, not
    # tal7aouy's tweaked values (bg #21252b vs this file's #282c34, green
    # #98c379 vs #89ca78, purple #c678dd vs #d55fde, cyan #56b6c2 vs
    # #2bbac5) -- close family, not an exact match, so hand-rolled from the
    # real values instead (home/theme/layers/ghostty.nix). ANSI slots
    # assigned by conventional role; 8-15 repeat 0-7 like ghostty's own
    # bundled themes do.
    themes.onedark-tal7aouy = {
      background = ghostty.background;
      foreground = ghostty.foreground;
      "cursor-color" = ghostty.cursorColor;
      "cursor-text" = ghostty.cursorText;
      "selection-background" = ghostty.selectionBackground;
      "selection-foreground" = ghostty.selectionForeground;

      palette = lib.imap0 (i: c: "${toString i}=${c}") ghostty.palette;
    };

    settings = {
      theme = "onedark-tal7aouy";
      "font-family" = "FiraCode Nerd Font Mono";
      "font-size" = 10;
      keybind = [
        "ctrl+t=new_tab"
        # Unbound rather than pointed at ghostty's own tab actions:
        # `unbind` sends the key straight through to whatever's running
        # instead of ghostty consuming it. Fresh's keymap (home/fresh.nix)
        # binds all three to its own tab/buffer actions, so these do tab
        # navigation in Fresh while it's open, and fall through to zsh's
        # own readline behavior (ctrl+w = delete word backward) otherwise.
        "ctrl+w=unbind"
        "ctrl+tab=unbind"
        "ctrl+shift+tab=unbind"
      ];
    };
  };

  # coel-theme-switch overwrites this at runtime; force avoids "existing
  # file is in the way" on the next rebuild.
  xdg.configFile."ghostty/themes/onedark-tal7aouy".force = true;
}
