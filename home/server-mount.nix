{ pkgs, lib, config, host, ... }:

let
  fusermount = "/run/wrappers/bin/fusermount3";
  # The server is mounted in the RAM-backed runtime dir; ~/server is only a
  # symlink to it, so when the server is down ~/server dangles instead of
  # letting writes build up a ghost copy on real disk (the old real-directory
  # version did exactly that).
  uid = toString host.user.uid;
  mountPoint = "/run/user/${uid}/server";

  # Removes a stray directory/files left at the mount point, but only when
  # `mountpoint` confirms nothing is mounted there (exit 32); any other
  # result, e.g. a dead mount, leaves it alone.
  cleanMountPoint = pkgs.writeShellScript "server-mount-clean" ''
    m="$XDG_RUNTIME_DIR/server"
    ${fusermount} -uz "$m" 2>/dev/null
    ${pkgs.coreutils}/bin/timeout 5 ${pkgs.util-linux}/bin/mountpoint -q "$m" 2>/dev/null
    if [ $? -eq 32 ]; then
      ${pkgs.findutils}/bin/find "$m" -mindepth 1 -delete 2>/dev/null
      ${pkgs.coreutils}/bin/rmdir "$m" 2>/dev/null
    fi
    exit 0
  '';
in
{
  # ~/server -> the mount point is made by the service below directly,
  # rather than by home-manager: its links go through a store path, and
  # sandboxed Flatpak apps can't follow a link into /nix. Those apps also
  # need the mount point itself shared (services.flatpak.overrides, apps.nix).

  # One-off migration: ~/server used to be a real directory, which a
  # symlink can't replace. Any old directory is moved aside first, never
  # deleted -- one with files in it (a ghost copy from writes made while
  # the server was unreachable) becomes ~/server.offline-copy.
  home.activation.serverMountMigrate = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
    d="$HOME/server"
    ${fusermount} -uz "$d" 2>/dev/null || true
    if [ -d "$d" ] && [ ! -L "$d" ]; then
      if ! $DRY_RUN_CMD ${pkgs.coreutils}/bin/rmdir "$d" 2>/dev/null; then
        dest="$HOME/server.offline-copy"
        [ -e "$dest" ] && dest="$dest.$(date +%Y%m%d-%H%M%S)"
        echo "server-mount: moving the old ~/server directory (it has files in it) to $dest"
        $DRY_RUN_CMD ${pkgs.coreutils}/bin/mv "$d" "$dest"
      fi
    fi
  '';

  # Files (home/quickshell/files) lists the server in its sidebar whether or not it is mounted,
  # and can ask for a reconnect: this is what it reads (modules/files/coel_devices.py).
  xdg.configFile."coel/network-places.json".text = builtins.toJSON [
    {
      label = "server";
      path = "~/server";
      remote = host.serverMount.remote;
      connect = [ "systemctl" "--user" "restart" "server-mount.service" ];
    }
  ];

  # Background user service instead of an fstab x-systemd.automount entry:
  # that version left an empty autofs directory in $HOME even when the
  # server was down, and anything that stat()ed it blocked on the mount
  # attempt. Failures just retry every 30s in the background.
  systemd.user.services.server-mount = {
    Unit = {
      Description = "sshfs mount of the personal server (~/server)";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "simple";
      ExecStartPre = [
        # Clear any stale/dead mount and stray files, then make the mount point.
        "${cleanMountPoint}"
        "${pkgs.coreutils}/bin/mkdir -p %t/server"
        # -n: replace the link itself, never create one inside a directory.
        "${pkgs.coreutils}/bin/ln -sfn %t/server %h/server"
      ];
      # -f keeps sshfs in the foreground so systemd tracks it; it exits when
      # the connection dies (ServerAlive*), which triggers the restart.
      ExecStart = lib.concatStringsSep " " [
        "${pkgs.sshfs}/bin/sshfs -f ${host.serverMount.remote} %t/server"
        "-o IdentityFile=%h/.ssh/${host.serverMount.identityFile},IdentitiesOnly=yes"
        "-o StrictHostKeyChecking=accept-new,BatchMode=yes"
        "-o ConnectTimeout=10,ServerAliveInterval=15,ServerAliveCountMax=3"
        "-o allow_other,idmap=user"
      ];
      ExecStopPost = [ "${cleanMountPoint}" ];
      Restart = "always";
      RestartSec = 30;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
