{
  pkgs,
  ...
}:

let
  # ROBOTIS's vendor build, fetched and pinned in ./dynamixel-wizard/package.nix
  # (read its header before bumping the version). Settings stay in
  # ~/.config/ROBOTIS, untouched by where the program lives.
  wizard = pkgs.callPackage ./dynamixel-wizard/package.nix { };

  desktopItem = pkgs.makeDesktopItem {
    name = "coel-dynamixel-wizard";
    desktopName = "DYNAMIXEL Wizard 2.0";
    genericName = "Dynamixel Servo Configuration Tool";
    icon = wizard.app.icon;
    exec = "coel-dynamixel-wizard";
    terminal = false;
    categories = [
      "Utility"
      "Engineering"
    ];
  };
in
{
  home.packages = [ wizard ];

  # Written to $XDG_DATA_HOME directly rather than through
  # xdg.desktopEntries -- same reasoning as home/desktop-entries.nix, see
  # that file's header comment.
  home.file.".local/share/applications/coel-dynamixel-wizard.desktop".source =
    "${desktopItem}/share/applications/coel-dynamixel-wizard.desktop";
}
