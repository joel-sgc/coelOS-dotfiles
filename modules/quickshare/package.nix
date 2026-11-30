# quickshare-direct as pinned in flake.nix, with our fixes. `cargo test` runs as
# part of the build (flake check `quickshare`).
{ pkgs, quickshare-direct }:

quickshare-direct.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
  # SECURITY: don't drop this one without checking upstream sanitises file names.
  patches = (old.patches or [ ]) ++ [ ./safe-filenames.patch ];
  doCheck = true;

  # The receive helper opens the direct link's interface in our narrow firewalld
  # zone (./trial.nix), not in `trusted`.
  postInstall = old.postInstall + ''
    substituteInPlace $out/libexec/quickshare-ap --replace-fail "--zone=trusted" "--zone=quickshare"
  '';
})
