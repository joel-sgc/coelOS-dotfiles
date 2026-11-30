# quickshare-direct as pinned in flake.nix, with our fixes: its command line tool
# and the root helper scripts.
{ pkgs, quickshare-direct }:

quickshare-direct.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ import ./patches.nix;
  doCheck = true; # the library's tests, our patches' included

  # The receive helper opens the direct link's interface in our narrow firewalld
  # zone (./default.nix), not in `trusted`.
  postInstall = old.postInstall + ''
    substituteInPlace $out/libexec/quickshare-ap --replace-fail "--zone=trusted" "--zone=quickshare"

    # Joining the phone's link took up to 7 s, nearly all of it waiting to see
    # the network: probe for it by name (a group owner may ignore other probes),
    # and look again after 1 s rather than wpa_supplicant's 5.
    substituteInPlace $out/libexec/quickshare-join \
      --replace-fail "AddNetwork 'a{sv}' 4 " "AddNetwork 'a{sv}' 5 scan_ssid i 1 " \
      --replace-fail "AddNetwork 'a{sv}' 2 " "AddNetwork 'a{sv}' 3 scan_ssid i 1 " \
      --replace-fail '
busctl call $WPAS "$IOBJ" $WPAS.Interface SelectNetwork o "$NOBJ"' '
busctl set-property $WPAS "$IOBJ" $WPAS.Interface ScanInterval i 1 || true
busctl call $WPAS "$IOBJ" $WPAS.Interface SelectNetwork o "$NOBJ"'
  '';
})
