# AirDrop: Owly's radio service (owlyd) and the `owly` CLI, plus coel-airdrop,
# the AirDrop backend of coel-share (modules/share). See README.md.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.services.airdrop;
  bridge = pkgs.callPackage ./bridge.nix { owly = inputs.owly; };
in
{
  imports = [
    inputs.owly.nixosModules.default
    ../share
  ];

  options.services.airdrop.enable = lib.mkEnableOption "AirDrop sending and receiving (Owly)";

  config = lib.mkIf cfg.enable {
    services.coel-share = {
      enable = true;
      backends.airdrop = [
        "${bridge}/bin/coel-airdrop"
        "--name"
        "CoelOS"
      ];
    };

    services.owly = {
      enable = true;
      openFirewall = false; # the zone below does the job
    };

    # The firewalld backend rejects any networking.firewall.interfaces entry,
    # and Owly's module creates an empty awdl0 one even with openFirewall off.
    # This also silently drops anyone else's entry: use firewalld zones.
    networking.firewall.interfaces = lib.mkForce { };

    # Only exists on awdl0, so only while an AirDrop session is up. The zone
    # replaces the default one there, hence mDNS has to be listed again.
    services.firewalld.zones.owly = {
      interfaces = [ "awdl0" ];
      ports = [
        {
          protocol = "tcp";
          port = 8771; # coel-airdrop and `owly receive`
        }
        {
          protocol = "udp";
          port = 5353; # mDNS: the sender looks us up
        }
      ];
    };
  };
}
