{ pkgs, ... }:

# The image viewer (the default for pictures: home/mimeapps.nix). swayimg rather than imv because it
# turns photos the way the camera says (EXIF orientation); imv 5 shows them as stored.
let
  theme = (import ./theme/default.nix).theme;
in
{
  home.packages = [ pkgs.swayimg ];

  # Only what differs from swayimg's defaults.
  xdg.configFile."swayimg/config".text = ''
    [general]
    app_id = swayimg

    [viewer]
    # the One Dark background instead of a see-through window
    window = ${theme.base}ff

    [list]
    # opening one picture lists its folder, so the arrow keys move between pictures
    all = yes
    order = numeric

    [keys.viewer]
    # as imv had them: left and right change picture (shift pans instead)
    Left = prev_file
    Right = next_file
    Shift+Left = step_left 10
    Shift+Right = step_right 10
    # the default deletes the file from disk with rm, without asking: not from a viewer
    Shift+Delete = none

    [keys.gallery]
    Shift+Delete = none
  '';
}
