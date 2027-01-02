# coel-bitwarden-unlock (bridge/), built against the flake's bwphone sources.
{
  rustPlatform,
  runCommand,
  bwphone,
}:

rustPlatform.buildRustPackage {
  pname = "coel-bitwarden-unlock";
  version = "0.1.0";

  # Cargo.toml's path dependencies expect these beside the crate.
  src = runCommand "coel-bitwarden-unlock-src" { } ''
    mkdir $out
    cp -r ${./bridge} $out/bridge
    cp -r ${../secrets/guard} $out/guard
    cp -r ${bwphone} $out/bwphone
  '';
  sourceRoot = "coel-bitwarden-unlock-src/bridge";
  cargoLock.lockFile = ./bridge/Cargo.lock;

  meta.mainProgram = "coel-bitwarden-unlock";
}
