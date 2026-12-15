# Updates the eac boot path's Plymouth splash when coel-theme-switch runs
# (home/theme-cache.nix), no rebuild needed. auth_admin every time, same
# posture as modules/system-job/default.nix's coel-job actions, since this
# writes into /boot/EFI/eacnix.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-plymouth-boot-sync;
  python = "${pkgs.python3}/bin/python3";
  script = ./coel_plymouth_boot_sync.py;

  bundles = import ../../home/theme/precomputed.nix { inherit pkgs lib; };
  manifest = pkgs.writeText "coel-plymouth-boot-sync-bundles.json" (
    builtins.toJSON (lib.mapAttrs (_: b: "${b}") bundles)
  );

  tools = lib.makeBinPath [
    pkgs.cpio
    pkgs.zstd
    pkgs.coreutils
    pkgs.findutils
  ];

  # root/client split, same shape as modules/system-job/default.nix.
  root = pkgs.writeShellScriptBin "coel-plymouth-boot-sync-root" ''
    export PATH=${tools}
    exec ${python} -I ${script} ${manifest} "$@"
  '';

  client = pkgs.writeShellScriptBin "coel-plymouth-boot-sync" ''
    exec /run/wrappers/bin/pkexec ${root}/bin/coel-plymouth-boot-sync-root "$@"
  '';

  # One action per theme, each pinned to its own argv1: an exec.path
  # annotation with no argv1 only matches a call with zero extra
  # arguments (coel-job's argv1-less "drop" action is exactly that), not
  # "any arguments". Mirrors coel-job's own per-job-type actions.
  themeActions = lib.concatMapStringsSep "\n" (name: ''
    <action id="org.coelos.plymouth-boot-sync.run-${name}">
      <description>Authentication is needed to update the boot-time splash for the new theme.</description>
      <message>Authentication is needed to update the boot-time splash for the new theme.</message>
      <defaults>
        <allow_any>auth_admin</allow_any>
        <allow_inactive>auth_admin</allow_inactive>
        <allow_active>auth_admin</allow_active>
      </defaults>
      <annotate key="org.freedesktop.policykit.exec.path">${root}/bin/coel-plymouth-boot-sync-root</annotate>
      <annotate key="org.freedesktop.policykit.exec.argv1">${name}</annotate>
    </action>'') (import ../../home/theme/default.nix).availableNames;

  policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.plymouth-boot-sync.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
    ${themeActions}
    </policyconfig>
  '';
in
{
  options.services.coel-plymouth-boot-sync.enable = lib.mkEnableOption ''
    updating the eac boot path's Plymouth splash on theme switch, with no rebuild
  '';

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      client
      policy
    ];
    environment.pathsToLink = [ "/share/polkit-1" ];
    security.polkit.enable = true;
  };
}
