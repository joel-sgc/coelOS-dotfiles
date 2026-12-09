# AirPlay sender: mirror the screen (and audio) to AirPlay receivers, via doubletake (package.nix).
#
# No daemon: discovery is mDNS-only (avahi), like modules/gcast. `coel-airplay` starts the engine as a
# transient user service per cast. See README.md for status, the known aspect-ratio bug, and the
# FairPlay legal note.
{ config, lib, pkgs, ... }:

let
  cfg = config.services.airplay;

  doubletake = pkgs.callPackage ./package.nix { };

  python = pkgs.python3;

  engine = pkgs.writeShellScript "airplay-source" ''
    export PYTHONPATH=${../castlib}''${PYTHONPATH:+:$PYTHONPATH}
    exec ${python}/bin/python3 ${./engine}/airplay_engine.py "$@"
  '';

  ctl = pkgs.writeShellScriptBin "coel-airplay" ''
    export AIRPLAY_ENGINE_DIR=${./engine}
    export AIRPLAY_ENGINE=${engine}
    export AIRPLAY_DOUBLETAKE=${doubletake}/bin/doubletake
    export AIRPLAY_SYSTEMD_RUN=${pkgs.systemd}/bin/systemd-run
    export AIRPLAY_SYSTEMCTL=${pkgs.systemd}/bin/systemctl
    export AIRPLAY_JOURNALCTL=${pkgs.systemd}/bin/journalctl
    export PATH=${lib.makeBinPath [ pkgs.avahi ]}:$PATH
    exec ${python}/bin/python3 ${./ctl/airplay_ctl.py} "$@"
  '';
in
{
  options.services.airplay = {
    enable = lib.mkEnableOption "casting the screen to AirPlay receivers (coel-airplay)";
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.services.avahi.enable;
        message = "services.airplay needs services.avahi.enable = true (receiver discovery uses mDNS).";
      }
    ];

    environment.systemPackages = [ ctl ];
  };
}
