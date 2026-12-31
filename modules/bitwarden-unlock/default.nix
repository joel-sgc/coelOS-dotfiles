# Fingerprint unlock for the Bitwarden browser extension without the desktop
# app (Electron, ~390 MB). The vault key is stored encrypted with the TPM and
# is decrypted only after polkit's prompt, so no master password after a boot.
#
# After turning it on, run `coel-bitwarden-unlock setup` once: it needs the
# desktop app's account data (~/.config/Bitwarden) and the master password.
# Again only if the account's encryption key is rotated. `forget` undoes it.
#
# The extension's private protocol comes from the bwphone input, pinned by
# commit. When Bitwarden changes it, look for a newer bwphone first.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-bitwarden-unlock;
  exe = lib.getExe cfg.package;

  # auth_self: the user's own fingerprint or login password, asked every time.
  action = id: message: ''
    <action id="org.coelos.bitwarden-unlock.${id}">
      <description>${message}</description>
      <message>${message}</message>
      <defaults>
        <allow_any>no</allow_any>
        <allow_inactive>no</allow_inactive>
        <allow_active>auth_self</allow_active>
      </defaults>
    </action>
  '';
  policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.bitwarden-unlock.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
    ${action "unlock" "Unlock Bitwarden in the browser"}
    ${action "verify" "Confirm it's you for Bitwarden"}
    </policyconfig>
  '';
in
{
  options.services.coel-bitwarden-unlock = {
    enable = lib.mkEnableOption "fingerprint unlock for the Bitwarden browser extension without its desktop app";
    user = lib.mkOption {
      type = lib.types.str;
      description = "The one user whose browser may ask.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./bridge.nix { inherit (inputs) bwphone; };
      defaultText = "bridge.nix";
    };
    manifest = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "For ~/.mozilla/native-messaging-hosts/com.8bit.bitwarden.json.";
      default = pkgs.writeText "com.8bit.bitwarden.json" (
        builtins.toJSON {
          name = "com.8bit.bitwarden";
          description = "Bitwarden fingerprint unlock (CoelOS)";
          path = exe;
          type = "stdio";
          allowed_extensions = [ "{446900e4-71c2-419f-a6a7-df9c091e268b}" ];
        }
      );
      defaultText = "generated";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.package
      policy
    ];
    environment.pathsToLink = [ "/share/polkit-1" ];
    security.polkit.enable = true;

    # Only this user can connect; the service takes the socket's owner as the user to serve.
    systemd.sockets.coel-bitwarden-unlock = {
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = "/run/coel-bitwarden-unlock.sock";
        SocketUser = cfg.user;
        SocketMode = "0600";
      };
    };

    systemd.services.coel-bitwarden-unlock = {
      description = "Fingerprint unlock for the Bitwarden browser extension";
      serviceConfig = {
        ExecStart = lib.concatStringsSep " " [
          "${exe} daemon"
          "--pkcheck ${lib.getExe' config.security.polkit.package "pkcheck"}"
          "--systemd-creds ${lib.getExe' config.systemd.package "systemd-creds"}"
        ];
        StateDirectory = "coel-bitwarden-unlock";
        StateDirectoryMode = "0700";

        # Vault keys pass through here: no core dumps, no swap, no network.
        LimitCORE = 0;
        MemorySwapMax = 0;
        PrivateNetwork = true;
        RestrictAddressFamilies = [ "AF_UNIX" ];
        IPAddressDeny = "any";

        CapabilityBoundingSet = "";
        DevicePolicy = "closed";
        DeviceAllow = [ "/dev/tpmrm0 rw" ];
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        SystemCallFilter = [ "@system-service" ];
        UMask = "0077";
      };
    };
  };
}
