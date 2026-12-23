{ pkgs, lib, ... }:

# coel-files: the Quickshell file manager (home/quickshell/files-shell.qml) and
# the helper that reads folders for it (modules/files). Dolphin stays the default
# for folders until coel-files has earned it.
let
  helper = pkgs.writeShellScriptBin "coel-files-helper" ''
    export GI_TYPELIB_PATH=${
      lib.makeSearchPath "lib/girepository-1.0" [
        pkgs.glib.out
        pkgs.gobject-introspection
        pkgs.gdk-pixbuf.out
      ]
    }
    # gvfs's GIO modules: without them GIO has no sftp://, smb:// or phones, and nothing here knows
    # about the daemons. (The session has them too, but a window the portal starts may not.)
    export GIO_EXTRA_MODULES=${pkgs.gvfs}/lib/gio/modules''${GIO_EXTRA_MODULES:+:$GIO_EXTRA_MODULES}
    # What the previews, the git marks and dropped web links run: PDF pages, video
    # frames, WebP/HEIC/AVIF pictures, archive listings, git, curl.
    export PATH=${
      lib.makeBinPath [
        pkgs.poppler-utils
        pkgs.ffmpegthumbnailer
        pkgs.ffmpeg
        pkgs.imagemagick
        pkgs.libarchive
        pkgs.git
        pkgs.curl
      ]
    }''${PATH:+:$PATH}
    exec ${pkgs.python3.withPackages (p: [ p.pygobject3 ])}/bin/python3 -I ${../modules/files}/coel_files.py
  '';

  # coel-files [folder | file | URI]: one window per call. A file opens its
  # folder with the file selected. The shell is read from the repo, like the
  # other Quickshell entry points.
  open = pkgs.writeShellScriptBin "coel-files" ''
    target=''${1:-$HOME}
    case $target in
      *://* | "~" | "~/"*) ;;
      *) target=$(${pkgs.coreutils}/bin/realpath -ms -- "$target") ;;
    esac
    COEL_FILES_DIR=$target exec ${pkgs.quickshell}/bin/quickshell -p "$HOME/.nixos/home/quickshell/files-shell.qml"
  '';
in
{
  home.packages = [
    helper
    open
  ];

  xdg.desktopEntries.coel-files = {
    name = "coel Files";
    genericName = "File manager";
    exec = "coel-files %u";
    icon = "system-file-manager";
    categories = [
      "System"
      "FileManager"
    ];
  };
}
