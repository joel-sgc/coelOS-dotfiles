# Launcher entries for this host's apps: fixed-up copies of upstream ones, and
# sub-tools hidden. Written to $XDG_DATA_HOME so they win over the packaged
# files (see home/desktop-entries.nix).
{ pkgs, lib, ... }:

let
  mkDesktopItem =
    id: args:
    pkgs.makeDesktopItem (
      {
        name = id;
        type = "Application";
      }
      // args
    );

  # KiCad's own sub-tools, reachable from the org.kicad.kicad umbrella app.
  hiddenEntries = lib.genAttrs [
    "org.kicad.bitmap2component"
    "org.kicad.eeschema"
    "org.kicad.gerbview"
    "org.kicad.pcbcalculator"
    "org.kicad.pcbnew"
  ] (id: mkDesktopItem id { desktopName = id; extraConfig.Hidden = "true"; });

  # rpi-imager must run as root on Linux and expects to be launched via
  # pkexec (its own strings/policykit annotations confirm this; it
  # re-drops to the invoking user via runuser/pkexec for xdg-open itself).
  # Quickshell's polkit agent already shows the prompt, so no extra polkit
  # rule is needed. Rest of the entry copied verbatim
  # from com.raspberrypi.rpi-imager.desktop, minus zh_CN translations (same
  # convention as the gimp entry below).
  #
  # Split into a wrapper script rather than an inline `sh -c '...'` Exec=
  # line: the Desktop Entry Spec's Exec= quoting grammar can't express a
  # bare `'` plus an unescaped `$` together, both needed for `"$@"`.
  #
  # Deliberately does NOT `exec` into pkexec -- stays a foreground child
  # and waits. A launcher spawns this script through an intermediate forked
  # process that exits right after the real exec, so replacing this
  # script's own process with pkexec (via `exec`) would leave pkexec a
  # grandchild with an already-dead parent, and it refuses with "Refusing
  # to render service to dead parents" before showing the prompt (known
  # pkexec behavior -- see Fedora/GNOME bug 793445). Keeping this script
  # alive gives pkexec a stable parent for its whole run.
  rpiImagerLaunch = pkgs.writeShellApplication {
    name = "coel-rpi-imager-launch";
    text = ''
      # /run/wrappers/bin/pkexec, not a bare "pkexec": that's the real
      # setuid-root wrapper NixOS installs (security.wrappers); PATH could
      # otherwise resolve to a non-setuid copy that can't escalate.
      #
      # env WAYLAND_DISPLAY=wayland-1: rpi-imager relaunches itself as root
      # via pkexec, then reattaches to the caller's display by scanning
      # /run/user/<uid>/ for anything wayland-looking -- and can pick up
      # some other daemon's socket instead of the real compositor
      # socket. Forcing the real value (Hyprland's actual socket
      # name here) skips that broken auto-detection.
      /run/wrappers/bin/pkexec env WAYLAND_DISPLAY=wayland-1 ${pkgs.rpi-imager}/bin/rpi-imager "$@"
    '';
  };

  editedEntries = {
    "com.raspberrypi.rpi-imager" = mkDesktopItem "com.raspberrypi.rpi-imager" {
      desktopName = "Raspberry Pi Imager";
      icon = "rpi-imager";
      exec = "${rpiImagerLaunch}/bin/coel-rpi-imager-launch %u";
      startupNotify = false;
      mimeTypes = [
        "x-scheme-handler/rpi-imager"
        "application/vnd.raspberrypi.imager-manifest+json"
      ];
      categories = [ "Utility" ];
    };

    # Cleaner, deduped metadata than the Flatpak-exported originals;
    # written to $XDG_DATA_HOME like everything else here so it actually
    # takes priority over the Flatpak/package originals in $XDG_DATA_DIRS.
    # Every field is copied verbatim from the original except "gcode" in
    # Keywords, dropped below.
    #
    # WEBKIT_DISABLE_DMABUF_RENDERER=1 replaces an earlier
    # LIBGL_ALWAYS_SOFTWARE=1 workaround for a 100%-reproducible segfault on
    # Slice/Save (OrcaSlicer/OrcaSlicer#14453, #15810, #15930). Root cause
    # (confirmed by the upstream fix's author, OrcaSlicer/OrcaSlicer#15873):
    # Flathub's GNOME Platform//50 runtime update (2026-09-19) bumped
    # WebKitGTK -- used by OrcaSlicer's "Home" tab webview -- to 2.54.0,
    # whose DMA-BUF renderer now runs GL on the main thread. That collides
    # with OrcaSlicer's own wx GL canvas when it renders plate thumbnails
    # off-screen (Save/Slice/G-code thumbnails), which calls glDrawElements
    # with no EBO bound in whatever context is current -- real GPU drivers
    # (radeonsi here) segfault on that, llvmpipe happens not to.
    # LIBGL_ALWAYS_SOFTWARE=1 "fixed" it by forcing software rendering for
    # the *entire app*, which is also why the 3D viewport got so much
    # slower. This instead stops WebKitGTK from touching GL at all, so
    # OrcaSlicer's own canvas never loses its context and stays
    # GPU-accelerated. The real fix (PR #15873, merged 2026-09-24) isn't in
    # a tagged release yet -- Flathub's stable branch is still on 2.4.2 as
    # of this writing -- drop this env var entirely once it is.
    "com.orcaslicer.OrcaSlicer" = mkDesktopItem "com.orcaslicer.OrcaSlicer" {
      desktopName = "OrcaSlicer";
      genericName = "3D Printing Software";
      icon = "com.orcaslicer.OrcaSlicer";
      exec = "flatpak run --env=WEBKIT_DISABLE_DMABUF_RENDERER=1 --branch=stable --arch=x86_64 --command=entrypoint --file-forwarding com.orcaslicer.OrcaSlicer @@u %U @@";
      terminal = false;
      mimeTypes = [
        "model/stl"
        "model/3mf"
        "application/vnd.ms-3mfdocument"
        "application/prs.wavefront-obj"
        "application/x-amf"
        "x-scheme-handler/orcaslicer"
        "model/step"
      ];
      categories = [
        "Graphics"
        "3DGraphics"
        "Engineering"
      ];
      startupNotify = false;
      extraConfig = {
        # "gcode" dropped from here, everything else kept
        Keywords = "3D;Printing;Slicer;slice;3D;printer;convert;stl;obj;amf;SLA";
        StartupWMClass = "orca-slicer";
      };
    };

    # Same reasoning as com.orcaslicer.OrcaSlicer above.
    "com.bambulab.BambuStudio" = mkDesktopItem "com.bambulab.BambuStudio" {
      desktopName = "BambuStudio";
      genericName = "3D Printing Software";
      icon = "com.bambulab.BambuStudio";
      exec = "flatpak run --branch=stable --arch=x86_64 --command=entrypoint --file-forwarding com.bambulab.BambuStudio @@u %U @@";
      terminal = false;
      mimeTypes = [
        "model/stl"
        "model/3mf"
        "application/vnd.ms-3mfdocument"
        "application/prs.wavefront-obj"
        "application/x-amf"
        "x-scheme-handler/bambustudio"
        "model/step"
      ];
      categories = [
        "Graphics"
        "3DGraphics"
        "Engineering"
      ];
      startupNotify = false;
      extraConfig = {
        # "gcode" dropped from here, everything else kept
        Keywords = "3D;Printing;Slicer;slice;3D;printer;convert;stl;obj;amf;SLA";
        StartupWMClass = "bambu-studio";
      };
    };

    # Upstream's untranslated Name is "GNU Image Manipulation Program" --
    # the string "gimp" appears nowhere in Name/GenericName/Categories,
    # only in Keywords/Exec, so app-search-by-name found nothing for
    # "gimp" even though it was installed and working. Adds "GIMP" to
    # Name; rest copied verbatim from the real gimp.desktop.
    "gimp" = mkDesktopItem "gimp" {
      desktopName = "GIMP";
      genericName = "Image Editor";
      icon = "gimp";
      exec = "gimp-3.0 %U";
      terminal = false;
      mimeTypes = [
        "image/x-xcf"
        "application/pdf"
        "application/postscript"
        "application/x-navi-animation"
        "image/avif"
        "image/bmp"
        "image/dds"
        "image/g3-fax"
        "image/gif"
        "image/heif"
        "image/hej2k"
        "image/jp2"
        "image/jpeg"
        "image/jxl"
        "image/openraster"
        "image/png"
        "image/qoi"
        "image/svg+xml"
        "image/tiff"
        "image/vnd.microsoft.icon"
        "image/vnd.wap.wbmp"
        "image/webp"
        "image/x-dcm"
        "image/x-dcx"
        "image/x-exr"
        "image/x-fits"
        "image/x-flic"
        "image/x-icns"
        "image/x-ico"
        "image/x-ilbm"
        "image/x-jp2-codestream"
        "image/x-pcx"
        "image/x-pixmap"
        "image/x-portable-anymap"
        "image/x-psd"
        "image/x-psp"
        "image/x-sgi"
        "image/x-sun-raster"
        "image/x-tga"
        "image/x-wmf"
        "image/x-xbitmap"
        "image/x-xwindowdump"
      ];
      categories = [
        "Graphics"
        "2DGraphics"
        "RasterGraphics"
        "GTK"
      ];
      startupNotify = true;
      extraConfig = {
        TryExec = "gimp-3.0";
        Keywords = "GIMP;graphic;design;illustration;painting;";
        StartupWMClass = "gimp";
      };
    };
  };
  gameEntries = {
    # A non-Steam game: the id belongs to the shortcut added in Steam (to
    # ~/Games/GenshinImpact/HYP.exe), so re-adding it there may change it.
    genshin-impact = mkDesktopItem "genshin-impact" {
      desktopName = "Genshin Impact";
      icon = "${../../../assets/game-icons/genshin-impact.png}";
      exec = "steam steam://rungameid/11838120999679688704";
      categories = [ "Game" ];
    };

    # Same filename epic-sync-shortcuts (../fortnite.nix) would generate; it
    # leaves this one alone because it's a link.
    epic-games-Fortnite = mkDesktopItem "epic-games-Fortnite" {
      desktopName = "Fortnite";
      icon = "${../../../assets/game-icons/fortnite.png}";
      exec = ''epic-games "com.epicgames.launcher://apps/fn:4fe75bbc5a674f4f9b356b5c90567da5:Fortnite?action=launch"'';
      categories = [ "Game" ];
    };
  };

  install = lib.mapAttrs' (id: item: {
    name = ".local/share/applications/${id}.desktop";
    value.source = "${item}/share/applications/${id}.desktop";
  });
in
{
  home.file =
    install (hiddenEntries // editedEntries)
    # force: replace a hand-made or synced file already at that path.
    // lib.mapAttrs (_: file: file // { force = true; }) (install gameEntries);
}
