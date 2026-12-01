import Quickshell

import "./files"

// ===== FILES (entry) =====
// coel-files (home/files.nix): the file manager, its own Quickshell process per
// window so nothing in it can take the desktop shell down. A normal window that
// Hyprland tiles. Design: example/Files*.dc.html; state: files/Browser.qml.
ShellRoot {
  FilesWindow {}
}
