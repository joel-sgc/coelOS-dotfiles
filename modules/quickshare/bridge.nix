# coel-quickshare (bridge/), built against the patched quickshare-direct library.
{
  applyPatches,
  rustPlatform,
  runCommand,
  pkg-config,
  protobuf,
  dbus,
  quickshare-direct,
}:

let
  lib = applyPatches {
    name = "quickshare-direct-lib";
    src = "${quickshare-direct}/core_lib";
    patches = import ./patches.nix;
  };
in
rustPlatform.buildRustPackage {
  pname = "coel-quickshare";
  version = "0.1.0";

  # Cargo.toml's path dependency expects the library beside the crate.
  src = runCommand "coel-quickshare-src" { } ''
    mkdir $out
    cp -r ${./bridge} $out/bridge
    cp -r ${lib} $out/lib
  '';
  sourceRoot = "coel-quickshare-src/bridge";
  cargoLock = {
    lockFile = ./bridge/Cargo.lock;
    allowBuiltinFetchGit = true; # the library's mdns-sd and sys_metrics
  };

  nativeBuildInputs = [
    pkg-config
    protobuf
  ];
  buildInputs = [ dbus ];

  meta.mainProgram = "coel-quickshare";
}
