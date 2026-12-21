# coel-share: the hub daemon behind the shell's share UI. Share networks plug in
# as backends (see README.md); each backend's module registers its command here.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-share;
  settings = pkgs.writeText "coel-share.json" (builtins.toJSON { inherit (cfg) backends; });
in
{
  options.services.coel-share = {
    enable = lib.mkEnableOption "the file sharing hub (coel-shared)";

    backends = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      description = ''
        Share backends by network name (airdrop, quickshare, localsend): the
        command that starts each one. coel-shared appends `--dir DIR`, where the
        backend puts what it receives.
      '';
    };

    idleTimeout = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 120;
      description = ''
        Seconds of idle() (share panel closed, nothing visible to others, no
        transfer or prompt in progress) before the hub stops itself; the
        socket (coel-share.socket) starts a fresh one on the next connection.
        0 disables this and leaves the hub running once started, same as
        before this option existed.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Started by the shell's first connection.
    systemd.user.sockets.coel-share = {
      description = "File sharing hub socket";
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = "%t/coel-share.sock";
        SocketMode = "0600";
      };
    };

    systemd.user.services.coel-share = {
      description = "File sharing hub";
      requires = [ "coel-share.socket" ];
      # wl-paste and wl-copy for the clipboard; coel-pick-file is in the user's profile.
      path = [
        pkgs.wl-clipboard
        pkgs.networkmanager
        pkgs.util-linux # rfkill, for a backend switching Bluetooth on
        "/etc/profiles/per-user/%u"
      ];
      serviceConfig = {
        ExecStart = "${pkgs.python3}/bin/python3 -I ${./coel_shared.py} --config ${settings} --idle-timeout ${toString cfg.idleTimeout}";
        Restart = "on-failure";
        # Backends get time to hand the radio back.
        TimeoutStopSec = 40;
      };
    };
  };
}
