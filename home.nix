{
  inputs,
  host,
  lib,
  pkgs,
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
    ./home/quickshell.nix
    ./home/gcal-sync.nix
    ./home/ghostty.nix
    ./home/development.nix
    ./home/zen-browser.nix
    ./home/chromium.nix
    ./home/mimeapps.nix
    ./home/hyprland.nix
    ./home/settings.nix
    ./home/hypridle.nix
    ./home/wallpaper.nix
    ./home/theme.nix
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
    claude-code # behind coel-ask-screen (Super+A); run `claude` once to sign in

    # Fonts
    nerd-fonts.fira-code # rofi + ghostty (home/os-commands.nix, home/ghostty.nix)
    noto-fonts-color-emoji # without this, coel-emoji-picker has nothing to actually render

    # Casting to TVs / smart screens (Miracast over Wi-Fi Direct, Chromecast).
    # Needs services.avahi and the firewall port in configuration.nix.
    gnome-network-displays

    # Networking
    sshfs

    # Hyprland session utilities (media keys, notifications)
    playerctl
    libnotify

    # General utility -- cross-referenced against a couple of well-known
    # Hyprland rices' package lists (JaKooLit, HyDE), both include it as a
    # baseline dependency
    imagemagick
  ];

  ##############################################################################
  # Session Variables
  ##############################################################################

  home.sessionVariables = {
    TERMINAL = "ghostty";
    EDITOR = "micro";
    VISUAL = "micro";
    GTK_THEME = "Adwaita:dark";

    # Makes Electron apps (VS Code) and Firefox-based browsers (Zen) render
    # natively on Wayland instead of falling back to XWayland. Matters more
    # than usual here since XWayland has no real fractional-scaling support
    # -- at the monitor's 1.17 scale factor, XWayland-rendered apps look
    # pixelated. Benefits Hyprland (Wayland-native), so
    # this is global rather than Hyprland-only.
    NIXOS_OZONE_WL = "1";
    MOZ_ENABLE_WAYLAND = "1";

    # nixpkgs.config.allowUnfree in configuration.nix only applies to the
    # pkgs instance NixOS builds for this flake — plain `nix build/shell/run
    # nixpkgs#...` instantiates a fresh nixpkgs straight from the registry
    # and never sees it. This env var is the actual designed escape hatch for
    # that case (flakes intentionally ignore ~/.config/nixpkgs/config.nix).
    NIXPKGS_ALLOW_UNFREE = "1";
  };
}
