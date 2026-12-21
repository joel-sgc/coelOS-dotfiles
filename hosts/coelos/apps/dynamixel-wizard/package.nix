# DYNAMIXEL Wizard 2.0, ROBOTIS's own Linux build. Not in nixpkgs, and ROBOTIS
# only ships a Qt Installer Framework online installer, so this fetches the
# archives that installer would download (apps.robotis.com/dxl_wizard2/linux64,
# its Updates.xml lists them) and pins them by hash.
#
# ROBOTIS replaces these files in place on every release: the previous
# version's URLs return 404. When the build fails with a 404 or a hash
# mismatch, set `version` to the one in Updates.xml and refresh the hashes
# (nix-prefetch-url <url>, then nix hash convert --hash-algo sha256 --to sri).
#
# The app bundles its own Qt 6, so only the X11/GL/fontconfig libraries it
# expects from a normal distribution come from the FHS environment.
{
  lib,
  stdenvNoCC,
  fetchurl,
  p7zip,
  buildFHSEnv,
  writeShellScript,
}:

let
  version = "2.20.5.18";
  base = "https://apps.robotis.com/dxl_wizard2/linux64/com.robotis.wizard2/${version}";
  archives = {
    content = "sha256-mGwa/iqg6uquJ2kYlA2fzzG7pP4alVtaQ/hFF8XANNs=";
    lib = "sha256-nQlMZ/o0WSnQvZE5jWGitIHYa/FqWnAtFsnkIbjUMJc=";
    plugins = "sha256-ZN0a+h+cQy/wVKccart5wMPqU66yv3hhnW9hcu5EzUw=";
    doc = "sha256-ZMz4UkGWxeD/gPUIptzaGl7y++GfzdNqEuip3oh/fEE=";
    meshes = "sha256-/0f/lx9Ff3+mgCkKBNlp43SrpmJ4K4KDgL1fBymFaFU=";
    Licenses = "sha256-31k5hfw8ruE6FPn9jRzI2xZ3s5TtfLA0CSECYo/RnhI=";
  };

  app = stdenvNoCC.mkDerivation {
    pname = "dynamixel-wizard2";
    inherit version;
    srcs = lib.mapAttrsToList (
      name: hash:
      fetchurl {
        url = "${base}${name}.7z";
        inherit hash;
      }
    ) archives;
    nativeBuildInputs = [ p7zip ];
    dontUnpack = true;
    dontFixup = true; # patching the binary or its bundled libs is not needed under the FHS env
    installPhase = ''
      mkdir -p $out/opt/dynamixel-wizard
      for s in $srcs; do 7z x -y -o$out/opt/dynamixel-wizard "$s" > /dev/null; done
      chmod +x $out/opt/dynamixel-wizard/DynamixelWizard2
    '';
    passthru.icon = "${app}/opt/dynamixel-wizard/icon.png";
  };
in
(buildFHSEnv {
  name = "coel-dynamixel-wizard";
  targetPkgs =
    pkgs: with pkgs; [
      fontconfig
      freetype
      libGL
      glib
      zlib
      zstd
      udev
      dbus
      openssl
      e2fsprogs # libcom_err, wanted by the bundled Kerberos
      libgpg-error # wanted by the bundled libgcrypt
      libxkbcommon
      libx11
      libxext
      libxrender
      libxi
      libxrandr
      libxcursor
      libxcomposite
      libxtst
      libxcb
      libsm
      libice
    ];
  runScript = writeShellScript "dynamixel-wizard" ''
    dir=${app}/opt/dynamixel-wizard
    export LD_LIBRARY_PATH="$dir/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    exec "$dir/DynamixelWizard2" "$@"
  '';
}).overrideAttrs
  (old: {
    passthru = (old.passthru or { }) // {
      inherit app;
    };
  })
