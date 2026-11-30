{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-localsend;
  port = 53317; # the protocol's, TCP and (for discovery) UDP
in
{
  imports = [ ../share ];

  options.services.coel-localsend = {
    enable = lib.mkEnableOption "LocalSend in the share menu";
    name = lib.mkOption {
      type = lib.types.str;
      default = config.networking.hostName;
      description = "What other devices see this computer as.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.coel-share = {
      enable = true;
      backends.localsend = [
        "${pkgs.python3}/bin/python3"
        "-I"
        "${./coel_localsend.py}"
        "--name"
        cfg.name
        "--openssl"
        "${pkgs.openssl}/bin/openssl"
        "--ip"
        "${pkgs.iproute2}/bin/ip"
      ] ++ lib.optionals config.services.tailscale.enable [
        "--tailscale"
        "${config.services.tailscale.package}/bin/tailscale"
      ];
    };

    # Open on every network; something listens only while the share menu is
    # searching, this computer is visible, or a transfer runs.
    networking.firewall.allowedTCPPorts = [ port ];
    networking.firewall.allowedUDPPorts = [ port ];
  };
}
