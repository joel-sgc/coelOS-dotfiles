# Disk usage (super+D): ncdu scans, coel_du.py reads the export for the shell
# (home/quickshell/du/). Design: example/Disk Usage.dc.html.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  python = "${pkgs.python3}/bin/python3 -I ${./coel_du.py}";

  # Root's half: scan a folder, delete what the user can't, trim the journal.
  rootTools = lib.makeBinPath [
    pkgs.ncdu
    pkgs.util-linux # lsblk
    pkgs.coreutils
    config.systemd.package
  ];
  root = pkgs.writeShellScriptBin "coel-du-root" ''
    export PATH=${rootTools}
    export HOME=/root
    exec ${python} root "$@"
  '';

  # ncdu, gio and lsblk are fixed; podman / docker and coel-job come from the
  # system PATH if this machine has them.
  helper = pkgs.writeShellScriptBin "coel-du" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.ncdu
        pkgs.glib.bin
        pkgs.util-linux
      ]
    }:$PATH
    export COEL_DU_ROOT=${root}/bin/coel-du-root
    exec ${python} "$@"
  '';

  # One action each, so the dialog says what it is for; auth_admin every time.
  action = id: argv1: message: ''
    <action id="org.coelos.du.${id}">
      <description>${message}</description>
      <message>${message}</message>
      <defaults>
        <allow_any>auth_admin</allow_any>
        <allow_inactive>auth_admin</allow_inactive>
        <allow_active>auth_admin</allow_active>
      </defaults>
      <annotate key="org.freedesktop.policykit.exec.path">${root}/bin/coel-du-root</annotate>
      <annotate key="org.freedesktop.policykit.exec.argv1">${argv1}</annotate>
    </action>
  '';

  policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.du.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
    ${action "scan-root" "scan" "Authentication is needed to measure folders outside your home."}
    ${action "delete" "delete" "Authentication is needed to permanently delete files you don't own."}
    ${action "vacuum" "vacuum" "Authentication is needed to trim the system journal and old coredumps."}
    </policyconfig>
  '';
in
{
  environment.systemPackages = [
    helper
    policy
  ];
  environment.pathsToLink = [ "/share/polkit-1" ];
  security.polkit.enable = true;
}
