# coel-airdrop (bridge/), built against the flake's Owly sources.
{
  rustPlatform,
  runCommand,
  owly,
}:

rustPlatform.buildRustPackage {
  pname = "coel-airdrop";
  version = "0.1.0";

  # Cargo.toml's path dependencies expect Owly beside the crate.
  src = runCommand "coel-airdrop-src" { } ''
    mkdir $out
    cp -r ${./bridge} $out/bridge
    cp -r ${owly} $out/owly
  '';
  sourceRoot = "coel-airdrop-src/bridge";
  cargoLock.lockFile = ./bridge/Cargo.lock;

  meta.mainProgram = "coel-airdrop";
}
