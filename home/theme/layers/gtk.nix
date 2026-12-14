{ theme }:

# home/gtk-theme.nix's GTK/libadwaita translation: which palette slot each
# named GTK color role and filechooser.css "coel_*" token reads from.
{
  # libadwaita named colours, read by GTK4/libadwaita apps and by adw-gtk3.
  # Blue+yellow are the primary duo (as in the Hyprland border gradient), green
  # is secondary, and error/destructive use theme.maroon, not theme.red (the
  # emphasis colour).
  colors = ''
    @define-color accent_color ${theme.blue};
    @define-color accent_fg_color ${theme.base};
    @define-color accent_bg_color ${theme.blue};

    @define-color success_color ${theme.green};
    @define-color success_bg_color ${theme.green};
    @define-color success_fg_color ${theme.base};
    @define-color warning_color ${theme.yellow};
    @define-color warning_bg_color ${theme.yellow};
    @define-color warning_fg_color ${theme.base};
    @define-color error_color ${theme.maroon};
    @define-color error_bg_color ${theme.maroon};
    @define-color error_fg_color ${theme.base};
    @define-color destructive_color ${theme.maroon};
    @define-color destructive_bg_color ${theme.maroon};
    @define-color destructive_fg_color ${theme.base};

    @define-color window_bg_color ${theme.base};
    @define-color window_fg_color ${theme.subtext1};
    @define-color headerbar_bg_color ${theme.base};
    @define-color headerbar_fg_color ${theme.subtext1};
    @define-color popover_bg_color ${theme.base};
    @define-color popover_fg_color ${theme.subtext1};
    @define-color view_bg_color ${theme.surface2};
    @define-color view_fg_color ${theme.subtext1};
    @define-color card_bg_color ${theme.surface2};
    @define-color card_fg_color ${theme.subtext1};
    @define-color sidebar_bg_color @window_bg_color;
    @define-color sidebar_fg_color @window_fg_color;
    @define-color sidebar_border_color @window_bg_color;
    @define-color sidebar_backdrop_color @window_bg_color;
    @define-color dialog_bg_color ${theme.base};
    @define-color dialog_fg_color ${theme.subtext1};
  '';

  # The GTK3 file-chooser dressing (home/theme/filechooser.css) needs a few
  # more tones than the libadwaita names above cover; same palette, just
  # under the "coel_*" names that file already references.
  fileChooserColors = ''
    @define-color coel_base ${theme.base};
    @define-color coel_crust ${theme.crust};
    @define-color coel_surface1 ${theme.surface1};
    @define-color coel_track ${theme.track};
    @define-color coel_surface2 ${theme.surface2};
    @define-color coel_overlay1 ${theme.overlay1};
    @define-color coel_overlay2 ${theme.overlay2};
  '';
}
