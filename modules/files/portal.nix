# The file chooser portal backend (coel_portal.py): when an app asks for "Open" /
# "Save as", coel-files opens in picker mode. Returns the package for
# `xdg.portal.extraPortals` (configuration.nix): that is what puts coel.portal where
# xdg-desktop-portal looks for backends (/run/current-system/sw/share/xdg-desktop-portal)
# and registers the D-Bus activation file, the same as gtk's and Hyprland's. A copy in
# the user's profile is NOT found by the portal service.
{ pkgs, lib }:
let
  service = pkgs.writeShellScriptBin "coel-portal" ''
    export GI_TYPELIB_PATH=${
      lib.makeSearchPath "lib/girepository-1.0" [
        pkgs.glib.out
        pkgs.gobject-introspection
      ]
    }
    # coel-files is a user package (home/files.nix); the activated service doesn't have the profile on PATH
    export PATH="/etc/profiles/per-user/$USER/bin:$HOME/.nix-profile/bin:$PATH"
    exec ${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3 -I ${./coel_portal.py}
  '';
in
pkgs.runCommand "coel-portal" { } ''
  mkdir -p $out/bin $out/share/xdg-desktop-portal/portals $out/share/dbus-1/services
  ln -s ${service}/bin/coel-portal $out/bin/coel-portal
  cat > $out/share/xdg-desktop-portal/portals/coel.portal <<'EOF2'
  [portal]
  DBusName=org.freedesktop.impl.portal.desktop.coel
  Interfaces=org.freedesktop.impl.portal.FileChooser;
  UseIn=Hyprland
  EOF2
  cat > $out/share/dbus-1/services/org.freedesktop.impl.portal.desktop.coel.service <<EOF2
  [D-BUS Service]
  Name=org.freedesktop.impl.portal.desktop.coel
  Exec=${service}/bin/coel-portal
  EOF2
''
