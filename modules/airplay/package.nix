# doubletake: an AirPlay 2 sender (screen mirror + audio) for Linux. Embeds Apple's FairPlay
# tables/keys to interoperate with real receivers -- a legal grey area, chosen deliberately
# (see README.md). Recipe recovered from a proven-working build (github.com/omarroth/doubletake
# v0.7.0, tested against a real Roku Express this session): don't re-derive the hashes below.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
  pkg-config,
  makeWrapper,
  gst_all_1,
  pipewire,
  pulseaudio,
}:

let
  # gst_all_1.gstreamer's bare attribute resolves to its "bin" output (CLI tools only, no plugin
  # .so's); lib.getLib forces the "out" output that actually has lib/gstreamer-1.0 (same pitfall
  # modules/gcast/default.nix already works around).
  gstPlugins = with gst_all_1; [
    (lib.getLib gstreamer)
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
    pipewire
  ];
in
buildGoModule rec {
  pname = "doubletake";
  version = "0.7.0";

  src = fetchFromGitHub {
    owner = "omarroth";
    repo = "doubletake";
    rev = "v${version}";
    hash = "sha256-X2fQQxiel4IYOGaRNG0cS6XwXAzZkJ72tu0q6hlHVhU=";
  };

  vendorHash = "sha256-XOUpy/2uNOSMgAmxc7ZcjXWKn90Owswm+buAoZSaE54=";

  subPackages = [ "cmd/doubletake" ];

  nativeBuildInputs = [
    pkg-config
    makeWrapper
  ];

  buildInputs = with gst_all_1; [
    gstreamer
    gst-plugins-base
    gst-plugins-good
    gst-plugins-bad
    gst-plugins-ugly
    gst-libav
  ];

  postInstall = ''
    wrapProgram $out/bin/doubletake \
      --prefix PATH : ${lib.makeBinPath [ pulseaudio pipewire gst_all_1.gstreamer.bin ]} \
      --set GST_PLUGIN_SYSTEM_PATH_1_0 ${lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}
  '';

  meta = {
    description = "AirPlay 2 sender: mirror the screen (and audio) to AirPlay receivers";
    homepage = "https://github.com/omarroth/doubletake";
    license = [
      lib.licenses.lgpl3Plus
      lib.licenses.gpl3Plus
    ];
    mainProgram = "doubletake";
    platforms = lib.platforms.linux;
  };
}
