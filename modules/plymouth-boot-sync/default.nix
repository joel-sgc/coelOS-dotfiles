# Updates the eac boot path's own Plymouth splash in place when
# coel-theme-switch runs (home/theme-cache.nix), so the boot-time screen
# matches the active theme on the very next boot -- no rebuild needed.
# Same auth_admin-every-time posture as modules/system-job/default.nix's
# coel-job actions: this writes into /boot/EFI/eacnix, so it asks every
# time rather than ever escalating silently.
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

  # The only two programs Polkit lets the user run as root, same shape as
  # modules/system-job/default.nix's own root/client split.
  root = pkgs.writeShellScriptBin "coel-plymouth-boot-sync-root" ''
    export PATH=${tools}
    exec ${python} -I ${script} ${manifest} "$@"
  '';

  client = pkgs.writeShellScriptBin "coel-plymouth-boot-sync" ''
    exec /run/wrappers/bin/pkexec ${root}/bin/coel-plymouth-boot-sync-root "$@"
  '';

  # One action per theme, each pinned to its own argv1 -- not just one
  # action for the exec path. Confirmed live (journalctl: every working
  # coel-job action has an exec.argv1 annotation; this one didn't, and
  # every call fell through to the generic exec policy and a text-mode
  # agent fallback that failed with "No session for cookie", regardless
  # of whether the caller was a terminal or the launcher's Themes picker)
  # that an exec.path annotation with no argv1 only matches a call with no
  # extra arguments at all (coel-job's own argv1-less "drop" action is
  # exactly that: invoked with zero args) -- it does not mean "match any
  # arguments". Themes are a small, known set (home/theme/default.nix's
  # availableNames), so this mirrors coel-job's own per-job-type actions
  # instead of trying to match an arbitrary argument.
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
