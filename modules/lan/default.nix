# Network map (super+shift+N): arp-scan finds devices, coel_lan.py keeps names
# and the last scan for the shell (home/quickshell/lan/). Design:
# example/Network Scan.dc.html.
{ pkgs, ... }:

let
  python = "${pkgs.python3}/bin/python3 -I ${./coel_lan.py}";

  helper = pkgs.writeShellScriptBin "coel-lan" ''
    export PATH=${
      pkgs.lib.makeBinPath [
        pkgs.iproute2
        pkgs.networkmanager
        pkgs.avahi
        pkgs.iputils
      ]
    }:$PATH
    export COEL_ARP_SCAN=/run/wrappers/bin/coel-arp-scan
    exec ${python} "$@"
  '';
in
{
  environment.systemPackages = [ helper ];

  # Raw sockets without root or a password prompt. arp-scan only sends ARP
  # requests on the interface it is given.
  security.wrappers.coel-arp-scan = {
    source = "${pkgs.arp-scan}/bin/arp-scan";
    capabilities = "cap_net_raw+ep";
    owner = "root";
    group = "root";
  };
}
