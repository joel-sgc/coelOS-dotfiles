{
  inputs,
  host,
  lib,
  pkgs,
  pkgs-unstable,
  ...
}:

{
  ##############################################################################
  # Identity
  ##############################################################################

  home.username = host.user.name;
  home.homeDirectory = "/home/${host.user.name}";
  home.stateVersion = host.stateVersion;

  programs.home-manager.enable = true;

  ##############################################################################
  # Module Imports
  ##############################################################################

  imports = [
    # Programs
    ./home/zsh.nix
    ./home/micro.nix
    ./home/neovim.nix
    ./home/quickshell.nix
    ./home/gcal-sync.nix
    ./home/ghostty.nix
    ./home/development.nix
    ./home/zen-browser.nix
    ./home/agents.nix
    ./home/chromium.nix
    ./home/mimeapps.nix
    ./home/hyprland.nix
    ./home/settings.nix
    ./home/hypridle.nix
    ./home/wallpaper.nix
    ./home/gtk-theme.nix
    ./home/theme-cache.nix
    ./home/files.nix
    ./home/fastfetch.nix
    ./home/clipboard.nix
    ./home/os-commands.nix
    ./home/desktop-entries.nix
    ./home/udiskie.nix
    ./home/poweralertd.nix
    ./home/bluetooth-agent.nix
    ./home/qt-theme.nix
    ./home/cursor.nix

    # Services / integrations
    ./home/keyring.nix
    ./home/flatpak.nix
    inputs.nix-flatpak.homeManagerModules.nix-flatpak
  ]
  ++ lib.optional host.features.vpn ./home/globalprotect.nix
  ++ lib.optional host.features.serverMount ./home/server-mount.nix;

  ##############################################################################
  # Services
  ##############################################################################

  programs.direnv = {
    enable = true;
    enableZshIntegration = true; # Automatically hooks into Zsh
    nix-direnv.enable = true; # Heavily speeds up evaluation through caching
  };

  ##############################################################################
  # Packages every host gets; apps of your choosing go in hosts/<name>/apps.nix
  ##############################################################################

  home.packages = with pkgs; [
    # Clipboard (Wayland + X11)
    wl-clipboard
    xclip

    # CLI / shell tools
    eza
    starship
    # pkgs-unstable: nixos-26.05's claude-code lags the fast-moving upstream
    # releases (e.g. missed the 2.1.239 dark-ansi expanded-message contrast
    # fix for a while). Behind coel-ask-screen (Super+A); run `claude` once
    # to sign in.
    pkgs-unstable.claude-code

    # Fonts
    nerd-fonts.fira-code # rofi + ghostty (home/os-commands.nix, home/ghostty.nix)
    noto-fonts-color-emoji # without this, coel-emoji-picker has nothing to actually render

    # Networking
    sshfs

    # Hyprland session utilities (media keys, notifications)
    playerctl
    libnotify

    imagemagick
  ];

  ##############################################################################
  # Session Variables
  ##############################################################################

  home.sessionVariables = {
    TERMINAL = "ghostty";
    EDITOR = "micro";
    VISUAL = "micro";

    # Makes Electron apps and Firefox-based browsers render natively on
    # Wayland instead of XWayland, which has no real fractional-scaling
    # support -- at the monitor's 1.17 scale factor it looks pixelated.
    NIXOS_OZONE_WL = "1";
    MOZ_ENABLE_WAYLAND = "1";

    # nixpkgs.config.allowUnfree in configuration.nix only applies to the
    # pkgs instance NixOS builds; plain `nix build/shell/run nixpkgs#...`
    # instantiates a fresh nixpkgs and never sees it (flakes intentionally
    # ignore ~/.config/nixpkgs/config.nix). This env var is the escape hatch.
    NIXPKGS_ALLOW_UNFREE = "1";
  };
}
