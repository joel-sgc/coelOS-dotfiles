{
  config,
  pkgs,
  lib,
  ...
}:

let
  theme = import ./theme/onedark.nix;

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

  # libadwaita named colours, read by GTK4/libadwaita apps and by adw-gtk3.
  # Blue+yellow are the primary duo (as in the Hyprland border gradient), green
  # is secondary, and error/destructive use theme.error, not theme.red (the
  # emphasis colour).
  colors = ''
    @define-color accent_color ${theme.blue};
    @define-color accent_fg_color ${theme.bg};
    @define-color accent_bg_color ${theme.blue};

    @define-color success_color ${theme.green};
    @define-color success_bg_color ${theme.green};
    @define-color success_fg_color ${theme.bg};
    @define-color warning_color ${theme.yellow};
    @define-color warning_bg_color ${theme.yellow};
    @define-color warning_fg_color ${theme.bg};
    @define-color error_color ${theme.error};
    @define-color error_bg_color ${theme.error};
    @define-color error_fg_color ${theme.bg};
    @define-color destructive_color ${theme.error};
    @define-color destructive_bg_color ${theme.error};
    @define-color destructive_fg_color ${theme.bg};

    @define-color window_bg_color ${theme.bg};
    @define-color window_fg_color ${theme.fg};
    @define-color headerbar_bg_color ${theme.bg};
    @define-color headerbar_fg_color ${theme.fg};
    @define-color popover_bg_color ${theme.bg};
    @define-color popover_fg_color ${theme.fg};
    @define-color view_bg_color ${theme.surface};
    @define-color view_fg_color ${theme.fg};
    @define-color card_bg_color ${theme.surface};
    @define-color card_fg_color ${theme.fg};
    @define-color sidebar_bg_color @window_bg_color;
    @define-color sidebar_fg_color @window_fg_color;
    @define-color sidebar_border_color @window_bg_color;
    @define-color sidebar_backdrop_color @window_bg_color;
    @define-color dialog_bg_color ${theme.bg};
    @define-color dialog_fg_color ${theme.fg};
  '';
in
{
  # Icons, font and window buttons for GTK apps. The cursor comes from
  # home/cursor.nix, the Qt side of the same icon theme from home/qt-theme.nix.
  # Colours are the gtk.css overrides below.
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

    "gtk-3.0/gtk.css" = {
      text = colors + builtins.readFile ./theme/filechooser.css;
      # The file dialog's process only reads this at startup.
      onChange = "${pkgs.systemd}/bin/systemctl --user try-restart xdg-desktop-portal-gtk.service || true";
    };
    "gtk-4.0/gtk.css".text = colors;
  };

  # Qt theming lives in home/qt-theme.nix (qt6ct); the GTK overrides above
  # cover GTK apps.

  home.packages = [ themeTest ];
}
