# StremioWT (watch parties): a prebuilt .NET single file, so it is run in an FHS
# sandbox rather than patched (patchelf corrupts the bundle). The sandbox also
# puts Chromium in /usr/bin, one of the few fixed paths the app searches; it
# can't drive stremio-linux-shell, so it opens Stremio Web there instead.
# Its in-app updater can't write to the store: bump version and hash here.
{ pkgs, ... }:

let
  version = "4.2.1";

  # fetchurl's `executable` would change what the hash covers, so chmod after:
  # this way the hash stays the one upstream publishes.
  download = pkgs.fetchurl {
    url = "https://github.com/ilysay/stremio-watch-together/releases/download/v${version}/StremioWT-linux-x64";
    sha256 = "4a808f34d7611c9e597537569fcac584b0219d8dd63c0a1b61f51a7a655cec18";
  };
  binary = pkgs.runCommand "StremioWT-${version}" { } "install -m755 ${download} $out";

  # Upstream's install.sh runs the streaming server as a user service; here it
  # lives only as long as the app, and only if Stremio isn't already serving.
  stremio = pkgs.stremio-linux-shell.override { mpv = pkgs.mpv-unwrapped; };

  launch = pkgs.writeShellScript "stremiowt-launch" ''
    up() { curl -sf -m 1 -o /dev/null http://127.0.0.1:11470/settings; }
    if ! up; then
      mkdir -p "$HOME/.local/share/StremioWT"
      FFMPEG_BIN=/usr/bin/ffmpeg FFPROBE_BIN=/usr/bin/ffprobe \
        node ${stremio}/libexec/stremio/server.js \
        >"$HOME/.local/share/StremioWT/server.log" 2>&1 &
      server=$!
      trap 'kill "$server" 2>/dev/null' EXIT
      for _ in $(seq 20); do up && break; sleep 0.25; done
    fi
    ${binary} "$@"
  '';

  # AIOStreams is plain http on the LAN (the Fire TV can't use Tailscale DNS),
  # which Stremio Web, being https, may not call. Its requests come from a
  # worker, which Chromium's "Insecure content" site setting doesn't cover.
  chromium = pkgs.chromium.override {
    commandLineArgs = "--unsafely-treat-insecure-origin-as-secure=http://192.168.0.12:3000";
  };

  stremiowt = pkgs.buildFHSEnv {
    name = "stremiowt";
    targetPkgs =
      p: [ chromium ]
      ++ (with p; [
        curl
        ffmpeg
        nodejs

        # The app itself (.NET + Avalonia)
        fontconfig
        icu
        openssl
        stdenv.cc.cc.lib
        zlib
        libice
        libsm
        libx11
        libxcursor
        libxi
        libxrandr
      ]);
    runScript = launch;
  };

  desktopItem = pkgs.makeDesktopItem {
    name = "stremiowt";
    desktopName = "StremioWT";
    genericName = "Stremio Watch Together";
    icon = "com.stremio.Stremio";
    exec = "${stremiowt}/bin/stremiowt %u";
    mimeTypes = [ "x-scheme-handler/stremiowt" ];
    categories = [
      "AudioVideo"
      "Video"
    ];
  };
in
{
  home.packages = [ stremiowt ];

  # Written to $XDG_DATA_HOME directly, see home/desktop-entries.nix.
  home.file.".local/share/applications/stremiowt.desktop".source =
    "${desktopItem}/share/applications/stremiowt.desktop";

  # stremiowt://join/... invite links
  xdg.mimeApps.defaultApplications."x-scheme-handler/stremiowt" = [ "stremiowt.desktop" ];
}
