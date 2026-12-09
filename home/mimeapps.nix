{ lib, pkgs, ... }:

let
  zen = "zen.desktop";
  # swayimg.nix sets it up: it lists the whole folder, so the arrow keys move between pictures.
  imageViewer = "swayimg.desktop";
  vlc = "vlc.desktop";

  # Formats the viewer doesn't claim; the browser keeps them.
  browserImages = [
    "image/apng"
    "image/vnd.microsoft.icon"
    "image/x-icon"
  ];

  # Zen's own .desktop file only declares html/http(s), but GIO and xdg-mime
  # both honor a default listed in mimeapps.list even when the app doesn't
  # declare the type, so no desktop-entry override is needed to make its
  # entries here stick.
  images = [
    "image/png"
    "image/jpeg"
    "image/gif"
    "image/webp"
    "image/avif"
    "image/svg+xml"
    "image/bmp"
    "image/jxl"
    "image/tiff"
  ];

  videos = [
    "video/mp4"
    "video/webm"
    "video/ogg"
    "video/x-matroska"
    "video/quicktime"
    "video/mpeg"
    "video/x-msvideo"
    "video/3gpp"
  ];

  # Named so that nothing which merely declares them (Quick Share's "send"
  # entry did) becomes the default.
  audio = [
    "audio/mpeg"
    "audio/mp4"
    "audio/x-m4a"
    "audio/aac"
    "audio/flac"
    "audio/x-flac"
    "audio/ogg"
    "audio/x-vorbis+ogg"
    "audio/opus"
    "audio/x-opus+ogg"
    "audio/wav"
    "audio/x-wav"
    "audio/vnd.wave"
    "audio/webm"
    "audio/x-matroska"
    "audio/x-aiff"
    "audio/x-ms-wma"
  ];

  # Plain-text-ish types open in micro in a Ghostty window (micro.desktop, see
  # home/micro.nix). The list is shared with that file.
  textTypes = import ./text-mime.nix;

  # Firefox's built-in pdf.js viewer.
  documents = [
    "application/pdf"
  ];
in
{
  # The default viewers have to be installed wherever these defaults are.
  imports = [ ./swayimg.nix ];
  home.packages = [
    pkgs.vlc
  ];

  xdg.mimeApps = {
    enable = true;

    defaultApplications = lib.genAttrs (browserImages ++ documents) (_: [ zen ])
    // lib.genAttrs images (_: [ imageViewer ])
    // lib.genAttrs (videos ++ audio) (_: [ vlc ])
    // lib.genAttrs textTypes (_: [ "micro.desktop" ])
    // {
      # Ported from the previous unmanaged ~/.config/mimeapps.list (Zen
      # had registered itself as the browser there). Must be carried over:
      # this file replaces that one outright.
      "text/html" = [ zen ];
      "application/xhtml+xml" = [ zen ];
      "application/x-extension-htm" = [ zen ];
      "application/x-extension-html" = [ zen ];
      "application/x-extension-shtml" = [ zen ];
      "application/x-extension-xht" = [ zen ];
      "application/x-extension-xhtml" = [ zen ];
      # Via home/chromium.nix's router: a webapp's hosts open in its window,
      # everything else falls through to Zen.
      "x-scheme-handler/http" = [ "coel-url-router.desktop" ];
      "x-scheme-handler/https" = [ "coel-url-router.desktop" ];
      "x-scheme-handler/chrome" = [ zen ];
    };
  };

  # The existing ~/.config/mimeapps.list is a plain file Zen/KDE apps wrote, not
  # something home-manager owns, and activation refuses to clobber those.
  # Everything in it that mattered is reproduced above. force also covers
  # the future: KDE's "Open With" replaces this symlink with a regular file
  # when it saves a choice, and this puts the declared version back on the
  # next activation instead of failing.
  xdg.configFile."mimeapps.list".force = true;
}
