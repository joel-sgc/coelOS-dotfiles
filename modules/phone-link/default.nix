# The phone launcher's link to this laptop (coel-launcher, the Devices card). The phone logs in over
# SSH with its own key, and that key is tied to one command, coel-phone.sh: status, lock, ring, clip.
# It cannot get a shell, forward ports or run anything else. Put the phone key's public half in
# hosts/<name>/host.nix as `phone.sshKeys`; empty (the default) leaves all of this off.
{
  lib,
  pkgs,
  host,
  ...
}:

let
  keys = host.phone.sshKeys;
  runtime = with pkgs; [
    coreutils
    gnugrep
    gnused
    util-linux # setsid
    systemd # loginctl
    networkmanager # nmcli
    wl-clipboard
    pulseaudio # paplay (pipewire-pulse answers it)
  ];
  coel-phone = pkgs.writeShellScript "coel-phone" ''
    export PATH=${lib.makeBinPath runtime}
    export COEL_PHONE_SOUND=${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/phone-incoming-call.oga
    exec ${pkgs.bash}/bin/bash ${./coel-phone.sh}
  '';
in
{
  config = lib.mkIf (keys != [ ]) {
    assertions = [
      {
        assertion = host.features.sshServer;
        message = "hosts/${host.name or "this host"}: phone.sshKeys needs features.sshServer = true";
      }
    ];
    # an extra port: with tailscale.ssh on, Tailscale answers port 22 on the tailnet address itself
    services.openssh.ports = [
      22
      host.phone.sshPort
    ];
    users.users.${host.user.name}.openssh.authorizedKeys.keys = map (
      k: ''restrict,command="${coel-phone}" ${k}''
    ) keys;
  };
}
