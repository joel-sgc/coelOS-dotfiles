# coel-secrets (service/), built with the library it shares with modules/bitwarden-unlock (guard/).
{ rustPlatform, lib }:

rustPlatform.buildRustPackage {
  pname = "coel-secrets";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./guard
      ./service
    ];
  };
  sourceRoot = "source/service";
  cargoLock.lockFile = ./service/Cargo.lock;

  # The library's own tests.
  postCheck = "cargo test --offline -p coel-guard";

  meta.mainProgram = "coel-secrets";
}
