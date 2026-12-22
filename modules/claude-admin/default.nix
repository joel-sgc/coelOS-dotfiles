# A polkit-backed admin-access path for Claude Code's own shell tool, which
# runs in a harness with no TTY: a plain `sudo` there just fails ("a
# terminal is required to read the password"), even though the fingerprint
# reader already answers prompts fine. pkexec instead asks the session's
# registered polkit agent (home/quickshell/Polkit.qml here), which is a GUI
# dialog independent of the calling process's TTY.
#
# Polkit shows only what's in the matched action's own message -- not the
# calling process, not even to a custom agent (Polkit.qml's own comment).
# The one dynamic value every action can use is $(command_line), which
# pkexec always fills in from its own argv; coel-claude-admin-root's argv1
# is the reason Claude gave (with " -> " appended) and argv2 the real
# command, so that substitution reads as "<reason> -> <command>" with no
# other plumbing needed.
#
# pkexec resolves its program argument to its fully qualified path before
# building $(command_line) -- g_find_program_in_path + realpath, confirmed
# against the actual binary -- and its man page's SECURITY NOTES says this
# is deliberate: the dialog must show the real path so it can't be spoofed.
# So that path leads every message from this action; home/quickshell/
# Polkit.qml strips it back off for org.coelos.claude-admin.run specifically,
# since nothing on this side of pkexec can stop it from being there.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  rootHelperDir = "/var/lib/coel-claude-admin";
  rootHelperName = "coel-claude-admin-root";
  rootHelperPath = "${rootHelperDir}/${rootHelperName}";
in
{
  options.services.coel-claude-admin.enable = lib.mkEnableOption ''
    a polkit-prompted admin path for Claude Code's shell tool (coel-claude-admin)
  '';

  config =
    let
      # Only the reason display is argv1 -- it never runs anything itself.
      root = pkgs.writeShellScriptBin "coel-claude-admin-root" ''
        set -e
        if [ "$#" -ne 2 ]; then
          echo "usage: coel-claude-admin-root <reason> <command>" >&2
          exit 1
        fi
        exec bash -c "$2"
      '';

      client = pkgs.writeShellScriptBin "coel-claude-admin" ''
        set -e
        if [ "$#" -ne 2 ]; then
          echo "usage: coel-claude-admin <reason> <command>" >&2
          exit 1
        fi
        exec /run/wrappers/bin/pkexec ${rootHelperPath} "$1 ->" "$2"
      '';

      policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.claude-admin.policy" ''
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
          "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
        <policyconfig>
        <action id="org.coelos.claude-admin.run">
          <description>Run an administrator command Claude Code requested</description>
          <message>$(command_line)</message>
          <defaults>
            <allow_any>auth_admin</allow_any>
            <allow_inactive>auth_admin</allow_inactive>
            <allow_active>auth_admin</allow_active>
          </defaults>
          <annotate key="org.freedesktop.policykit.exec.path">${rootHelperPath}</annotate>
        </action>
        </policyconfig>
      '';
    in
    lib.mkIf config.services.coel-claude-admin.enable {
      environment.systemPackages = [
        client
        policy
      ];
      environment.pathsToLink = [ "/share/polkit-1" ];
      security.polkit.enable = true;

      systemd.tmpfiles.rules = [ "d /var/lib/coel-claude-admin 0755 root root -" ];
      # Real file, not a symlink: `program` (what org.freedesktop.policykit.
      # exec.path has to match) is pkexec's fully resolved path, so a
      # symlink into /nix/store would resolve straight through to the hash
      # underneath, changing on every rebuild instead of staying put here.
      system.activationScripts.coelClaudeAdminRoot = ''
        mkdir -p ${builtins.dirOf rootHelperPath}
        cp -f ${root}/bin/coel-claude-admin-root ${rootHelperPath}
        chmod 0755 ${rootHelperPath}
      '';
    };
}
