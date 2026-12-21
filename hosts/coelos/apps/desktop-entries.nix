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

  # rpi-imager must run as root on Linux and expects pkexec; Quickshell's
  # polkit agent already shows the prompt, so no extra polkit rule needed.
  #
  # A wrapper script rather than an inline `sh -c '...'` Exec= line: the
  # Desktop Entry Spec's quoting grammar can't express both a bare `'` and
  # an unescaped `$` ("$@") together.
  #
  # Deliberately does NOT `exec` into pkexec -- stays a foreground child.
  # Launchers spawn this through an intermediate forked process that exits
  # right after the real exec, so replacing this script's own process would
  # leave pkexec a grandchild with an already-dead parent, and it refuses
  # with "Refusing to render service to dead parents" (Fedora/GNOME bug
  # 793445). Staying alive gives pkexec a stable parent for its whole run.
  rpiImagerLaunch = pkgs.writeShellApplication {
    name = "coel-rpi-imager-launch";
    text = ''
      # /run/wrappers/bin/pkexec, not a bare "pkexec": the real setuid-root
      # wrapper NixOS installs; PATH could resolve to a non-setuid copy.
      #
      # rpi-imager reattaches to the caller's Wayland display by scanning
      # /run/user/<uid>/ and can pick up the wrong socket; force the real
      # one to skip that broken auto-detection.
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

    # Cleaner, deduped metadata than the Flatpak-exported original.
    #
    # WEBKIT_DISABLE_DMABUF_RENDERER=1 replaces an earlier
    # LIBGL_ALWAYS_SOFTWARE=1 workaround for a 100%-reproducible segfault on
    # Slice/Save (OrcaSlicer/OrcaSlicer#14453, #15810, #15930). Cause:
    # Flathub's WebKitGTK 2.54.0 runs GL on the main thread, colliding with
    # OrcaSlicer's own wx GL canvas when it renders plate thumbnails
    # off-screen, segfaulting real GPU drivers (confirmed by the upstream
    # fix's author, OrcaSlicer/OrcaSlicer#15873). This stops WebKitGTK from
    # touching GL at all instead of forcing software rendering for the
    # whole app. Drop this env var once PR #15873 reaches Flathub's stable
    # branch (still 2.4.2 as of this writing).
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
