{ config, pkgs, ... }:

{
  home.packages = with pkgs; [
    nodejs
    pnpm
  ];

  home.sessionVariables = {
    PNPM_HOME = "$HOME/.local/share/pnpm";
  };

  home.sessionPath = [
    "$HOME/.local/bin"
    "$HOME/.local/share/pnpm"
    "$HOME/.local/share/pnpm/bin"
  ];

  home.file.".npmrc".text = ''
    global-bin-dir=${config.home.homeDirectory}/.local/bin
    global-dir=${config.home.homeDirectory}/.local/share/pnpm/global
    state-dir=${config.home.homeDirectory}/.local/state/pnpm
    cache-dir=${config.home.homeDirectory}/.cache/pnpm
  '';
}
