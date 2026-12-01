# Copy this folder to hosts/<your hostname>/, add hardware-configuration.nix:
#   nixos-generate-config --show-hardware-config > hosts/<name>/hardware-configuration.nix
# Every option and its default: lib/host.nix.
{
  # The NixOS release you first installed (/etc/nixos/configuration.nix).
  stateVersion = "26.05";

  user = {
    # Your existing account name. A new name gets an account with no password.
    name = "changeme";
    uid = 1000; # `id -u`
    description = "";
  };

  git = {
    name = "";
    email = "";
  };

  region.timeZone = "UTC";

  # features.guest = true;
  # wifiInterface = "wlp1s0";   # needed by miracast and quickshare
  # features = { localsend = true; miracast = true; };
}
