{ pkgs, lib, ... }:

{
  # micro stays EDITOR/VISUAL (home.nix) -- this is the on-demand heavier
  # editor, not the default. Plain package, not programs.neovim: that module
  # symlinks its own init.lua into ~/.config/nvim, which fights with letting
  # LazyVim's starter own that directory below.
  home.packages = with pkgs; [
    neovim

    # LazyVim runtime deps: treesitter compiles parsers (cc + make), fd/rg
    # back its picker and grep, lazygit is its built-in git UI, unzip is
    # how Mason unpacks LSP server archives.
    gcc
    gnumake
    unzip
    ripgrep
    fd
    lazygit
  ];

  # LazyVim isn't packaged -- it's a starter config that lazy.nvim bootstraps
  # itself from on first run. Cloning is one-off and never touches an
  # existing ~/.config/nvim, so local edits survive rebuilds; the clone's
  # .git is removed so it becomes the user's own, per LazyVim's own install
  # instructions (https://www.lazyvim.org/installation).
  home.activation.lazyvimInstall = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    cfg="$HOME/.config/nvim"
    if [ ! -e "$cfg" ] || [ -z "$(ls -A "$cfg" 2>/dev/null)" ]; then
      echo "neovim: cloning LazyVim starter into $cfg"
      $DRY_RUN_CMD ${pkgs.git}/bin/git clone --depth 1 https://github.com/LazyVim/starter "$cfg"
      $DRY_RUN_CMD rm -rf "$cfg/.git"
    fi
  '';
}
