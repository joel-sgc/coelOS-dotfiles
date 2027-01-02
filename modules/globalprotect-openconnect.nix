# openconnect backend for the LUC GlobalProtect VPN, replacing the vendored
# PanGPS/PanGPA client. Split into two privilege levels, since openconnect
# needs root for the tun device but not for authenticating to the portal:
#
#   1. Unprivileged: `openconnect --authenticate` does the portal/gateway
#      login (home/globalprotect/openconnect-authenticate.exp, driven by
#      coel-vpn-connect) and writes the session cookie to the invoking
#      user's XDG runtime dir -- never argv, never logged.
#
#   2. Root, on demand: `openconnect-luc@<uid>.service` reads that cookie
#      and makes the tunnel, started/stopped via systemctl by the user
#      wrapper and authorized by the narrow polkit rule below -- no
#      persistent always-on daemon.
#
# The HIP report sent during connection is genuine, queried live from this
# host (see globalprotect/openconnect-hipreport.sh), not vendored
# OPSWAT-based detection inside a sandbox.
{ pkgs, host, ... }:

let
  hipWrapper = pkgs.writeShellApplication {
    name = "coel-openconnect-hipreport";
    runtimeInputs = [
      pkgs.openconnect
      pkgs.iproute2
      pkgs.nftables
      pkgs.systemd
      pkgs.gnused
      pkgs.gawk
      pkgs.coreutils
    ];
    text = builtins.readFile ./globalprotect/openconnect-hipreport.sh;
  };

  lucRun = pkgs.writeShellApplication {
    name = "coel-openconnect-luc-run";
    runtimeInputs = [
      pkgs.openconnect
      pkgs.coreutils
      pkgs.iproute2
    ];
    text =
      "export HIP_WRAPPER=${hipWrapper}/bin/coel-openconnect-hipreport\n"
      + builtins.readFile ./globalprotect/openconnect-luc-run.sh;
  };
in
{
  environment.systemPackages = [
    pkgs.openconnect
    hipWrapper
    lucRun
  ];

  # The portal login for phase 1, used by home/globalprotect.nix.
  services.coel-secrets = {
    user = host.user.name;
    bundles.vpn = {
      use = "Use the ${host.vpn.name} VPN password and sign-in code";
      change = "Change the stored ${host.vpn.name} VPN login";
      items = {
        password = "text";
        code = "totp";
      };
    };
  };

  security.polkit.extraConfig =
    builtins.replaceStrings [ "@user@" "@uid@" ] [ host.user.name (toString host.user.uid) ]
      (builtins.readFile ./globalprotect/openconnect-luc-polkit.js);

  # Instantiated per-uid so the unit name carries no secret, just a number
  # already visible in `id`; the polkit rule checks the literal instance
  # for host.user.uid, not a wildcard, so another uid can't self-authorize.
  systemd.services."openconnect-luc@" = {
    description = "openconnect tunnel to LUC GlobalProtect (uid %i)";
    serviceConfig = {
      Type = "simple";
      ExecStart = "${lucRun}/bin/coel-openconnect-luc-run %i";
      # No Restart=: the cookie is single-use and deleted once read, so a
      # restart would just fail instead of reconnecting -- a fresh
      # coel-vpn-connect run is what actually recovers a dropped tunnel.
      Restart = "no";
    };
  };
}
