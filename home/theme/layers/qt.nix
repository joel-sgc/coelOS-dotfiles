{ theme }:

# home/qt-theme.nix's translation: which palette slot each QPalette color
# role and qt.qss placeholder reads from. The actual qt6ct file formats
# (argb/rgb serialization, the role list, the qss substitution mechanics,
# kdeglobals writing) stay in qt-theme.nix -- this only picks colors.
{
  active = {
    WindowText = theme.subtext1;
    Button = theme.surface2;
    Light = theme.surface2;
    Midlight = theme.surface2;
    Dark = theme.base;
    Mid = theme.overlay1;
    Text = theme.subtext1;
    BrightText = theme.subtext1;
    ButtonText = theme.subtext1;
    Base = theme.base;
    Window = theme.base;
    Shadow = theme.base;
    Highlight = theme.track;
    HighlightedText = theme.blue;
    Link = theme.blue;
    LinkVisited = theme.mauve;
    AlternateBase = theme.surface2;
    NoRole = theme.subtext1;
    ToolTipBase = theme.surface2;
    ToolTipText = theme.subtext1;
    PlaceholderText = theme.overlay1;
  };

  # Same as active, just dimmed on the roles that actually read as
  # "disabled" in a real UI (text/highlight-ish roles) -- structural/base
  # roles (Base, Window, Button, ...) stay the same so disabled widgets
  # don't get a different background, only greyed-out content.
  disabledOverrides = {
    WindowText = theme.overlay1;
    Text = theme.overlay1;
    ButtonText = theme.overlay1;
    Highlight = theme.overlay1;
    HighlightedText = theme.overlay1;
    Link = theme.overlay1;
    LinkVisited = theme.overlay1;
    NoRole = theme.overlay1;
    ToolTipText = theme.overlay1;
    PlaceholderText = theme.overlay1;
  };

  # Names qt.qss's @name@ placeholders can use.
  qssVars = {
    inherit (theme)
      base
      crust
      surface0
      surface1
      surface2
      track
      overlay1
      subtext1
      blue
      ;
  };
}
