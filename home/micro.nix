{ pkgs, lib, ... }:

let
  textMimeTypes = import ./text-mime.nix;

  # Real LSP client (unlike micro's bundled `linter`, which just shells out
  # to external linters). Vendored via fetchFromGitHub instead of micro's
  # own `-plugin install`, which fetches at runtime, non-reproducibly.
  lspPlugin = pkgs.fetchFromGitHub {
    owner = "AndCake";
    repo = "micro-plugin-lsp";
    rev = "v0.6.3";
    hash = "sha256-rZ9Vw9WPGNaJBGHKU40F6cBIYQ1JFtSKPDrheazKkPY=";
  };

  shared = import ./theme/default.nix;
in
{
  programs.micro = {
    enable = true;
    package = pkgs.micro.overrideAttrs (old: {
      postInstall = (old.postInstall or "") + ''
        if [ -f $out/share/applications/micro.desktop ]; then
          substituteInPlace $out/share/applications/micro.desktop \
            --replace "Terminal=true" "Terminal=false" \
            --replace "Exec=micro" "Exec=ghostty -e micro" \
            --replace "MimeType=" "MimeType=${lib.concatStringsSep ";" textMimeTypes};"
        fi
      '';
    });

    settings = {
      autosave = true;
      tabsize = 2;
      # Hand-rolled, not micro's bundled "one-dark" -- that's canonical Atom
      # values, not tal7aouy's tweaked ones (home/theme/palettes/onedark.nix).
      colorscheme = "onedark-tal7aouy";

      # nix=nixd matches the language server already installed system-wide
      # (configuration.nix, for VS Code's nix-ide); the rest are installed
      # below. Extend the same way for other languages: filetype=command.
      "lsp.server" = "nix=nixd,python=pylsp,go=gopls,rust=rust-analyzer,lua=lua-language-server,bash=bash-language-server start,typescript=typescript-language-server --stdio,javascript=typescript-language-server --stdio";
      "lsp.formatOnSave" = false;
    };
  };

  xdg.configFile."micro/plug/lsp".source = lspPlugin;

  # Role structure mirrors micro's bundled one-dark.micro, re-pointed at the
  # active palette (home/theme/layers/micro.nix).
  xdg.configFile."micro/colorschemes/onedark-tal7aouy.micro".text = shared.micro;

  # Extends micro's bundled typescript.yaml: JSX/TSX tags, decorators, newer
  # TS keywords, and fixes the stock `identifier` rule to also match
  # generic-parameterized calls like `useMemo<T>(...)`.
  xdg.configFile."micro/syntax/typescript.yaml".text = builtins.readFile ./micro/typescript.yaml;

  home.packages = [
    pkgs.python3Packages.python-lsp-server # pylsp
    pkgs.gopls
    pkgs.rust-analyzer
    pkgs.lua-language-server
    pkgs.bash-language-server
    pkgs.typescript-language-server
  ];

	xdg.configFile."micro/bindings.json" = {
  	force = true;
  	text = ''
			{
			  "Alt-z": "lua:initlua.toggleWordWrap",
			  "CtrlShiftUp": "SpawnMultiCursorUp",
			  "CtrlShiftDown": "SpawnMultiCursorDown",
			  "\u001b[108;6u": "lua:initlua.selectAllOccurrences",
			  "\u001b[3;5~": "DeleteWordRight",
			  "OldBackspace": "DeleteWordLeft",
			  "Ctrl-f": "Find",
			  "Ctrl-n": "FindNext",
			  "Ctrl-p": "FindPrevious"
			}
	  '';
	};
	
	xdg.configFile."micro/init.lua".text = builtins.readFile ./micro/init.lua;
}
