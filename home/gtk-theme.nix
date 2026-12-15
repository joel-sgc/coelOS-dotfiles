{
  config,
  pkgs,
  lib,
  ...
}:

let
  shared = import ./theme/default.nix;
  inherit (shared) gtk;

  # Walks through every surface this theme touches so a palette change can be
  # sanity-checked in one go instead of hunting down each app by hand.
  themeTest = pkgs.writeShellApplication {
    name = "coel-theme-test";
    runtimeInputs = [
      pkgs.libnotify
      pkgs.hyprlock
      pkgs.rofi
    ];
    text = builtins.readFile ./theme/theme-test.sh;
  };

  # GTK's old settings.ini files are written by KDE and friends as plain files;
  # force replaces them instead of failing the activation.
  replace = { force = true; };
in
{
  # Icons, font and window buttons for GTK apps. The cursor comes from
  # home/cursor.nix, the Qt side of the same icon theme from home/qt-theme.nix.
  # Colours are the gtk.css overrides below (home/theme/layers/gtk.nix).
  gtk = {
    enable = true;
    # GTK3 only: stock Adwaita hardcodes its colours, adw-gtk3 takes the ones
    # defined above. It also replaces any GTK_THEME variable, so don't set one.
    theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };
    gtk4.theme = null; # libadwaita has this look already
    # Folder tint is fixed at build time (a named palette; "blue" is closest to
    # theme.blue).
    iconTheme = {
      name = "Papirus-Dark";
      package = pkgs.papirus-icon-theme.override { color = "blue"; };
    };
    font = {
      name = "Noto Sans";
      size = 10;
    };
    gtk2.force = true;
    gtk3.extraConfig = {
      gtk-application-prefer-dark-theme = true;
      gtk-decoration-layout = "icon:minimize,maximize,close";
    };
    # libadwaita takes dark mode from color-scheme (below), not settings.ini.
    gtk4.extraConfig.gtk-decoration-layout = "icon:minimize,maximize,close";
  };
  dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";

  # GTK reads these paths itself on every app launch.
  xdg.configFile = {
    "gtk-3.0/settings.ini" = replace;
    "gtk-4.0/settings.ini" = replace;

    # force: coel-theme-switch overwrites both at runtime, which would
    # otherwise break the next rebuild ("existing file is in the way").
    "gtk-3.0/gtk.css" = {
      text = gtk.colors + gtk.fileChooserColors + builtins.readFile ./theme/filechooser.css;
      # The file dialog's process only reads this at startup.
      onChange = "${pkgs.systemd}/bin/systemctl --user try-restart xdg-desktop-portal-gtk.service || true";
      force = true;
    };
    "gtk-4.0/gtk.css" = {
      text = gtk.colors;
      force = true;
    };
  };

  # Qt theming lives in home/qt-theme.nix (qt6ct); the GTK overrides above
  # cover GTK apps.

  home.packages = [ themeTest ];
}
