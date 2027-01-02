# A root-side store for the few secrets that need more than the login keyring,
# which any program of the user can read while the session is open. Here every
# use asks through polkit (fingerprint or login password), and the files are
# encrypted with the TPM and the host key.
#
# A bundle is what one approval hands out. A `totp` item is a sign-in code's
# seed: it never leaves the service, which answers with the current code.
#
# It protects against programs reading secrets silently, not against root, and
# not against one that is running while the user approves a use.
#
# Only our own scripts can use it, with `coel-secrets get <bundle>`.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.coel-secrets;
  exe = lib.getExe cfg.package;
  plainName = lib.types.strMatching "[a-z0-9]{1,24}";

  action = id: message: ''
    <action id="org.coelos.secrets.${id}">
      <description>${lib.escapeXML message}</description>
      <message>${lib.escapeXML message}</message>
      <defaults>
        <allow_any>no</allow_any>
        <allow_inactive>no</allow_inactive>
        <allow_active>auth_self</allow_active>
      </defaults>
    </action>
  '';
  policy = pkgs.writeTextDir "share/polkit-1/actions/org.coelos.secrets.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/PolicyKit/1/policyconfig.dtd">
    <policyconfig>
    ${lib.concatStrings (
      lib.mapAttrsToList (
        name: bundle: action "${name}.use" bundle.use + action "${name}.change" bundle.change
      ) cfg.bundles
    )}
    </policyconfig>
  '';
  items = lib.concatLists (
    lib.mapAttrsToList (
      bundle: b: lib.mapAttrsToList (name: kind: "--item ${bundle}.${name}=${kind}") b.items
    ) cfg.bundles
  );
in
{
  options.services.coel-secrets = {
    user = lib.mkOption {
      type = lib.types.str;
      description = "The one user who may ask.";
    };
    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ./package.nix { };
      defaultText = "package.nix";
    };
    bundles = lib.mkOption {
      default = { };
      description = "Secrets by bundle; the service runs when there is at least one.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            use = lib.mkOption {
              type = lib.types.str;
              description = "The prompt's text when the bundle is used.";
            };
            change = lib.mkOption {
              type = lib.types.str;
              description = "The prompt's text when a value is stored or deleted.";
            };
            items = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.enum [
                  "text"
                  "totp"
                ]
              );
            };
          };
        }
      );
    };
  };

  config = lib.mkIf (cfg.bundles != { }) {
    assertions = [
      {
        assertion = lib.all plainName.check (
          lib.concatLists (lib.mapAttrsToList (n: b: [ n ] ++ lib.attrNames b.items) cfg.bundles)
        );
        message = "services.coel-secrets: bundle and item names are lowercase letters and digits";
      }
    ];

    environment.systemPackages = [
      cfg.package
      policy
    ];
    environment.pathsToLink = [ "/share/polkit-1" ];
    security.polkit.enable = true;

    # Only this user can connect; the service takes the socket's owner as the user to serve.
    systemd.sockets.coel-secrets = {
      wantedBy = [ "sockets.target" ];
      socketConfig = {
        ListenStream = "/run/coel-secrets.sock";
        SocketUser = cfg.user;
        SocketMode = "0600";
      };
    };

    systemd.services.coel-secrets = {
      description = "Protected secrets, given out after a prompt";
      serviceConfig = import ./hardening.nix // {
        ExecStart = lib.concatStringsSep " " (
          [
            "${exe} daemon"
            "--pkcheck ${lib.getExe' config.security.polkit.package "pkcheck"}"
            "--systemd-creds ${lib.getExe' config.systemd.package "systemd-creds"}"
          ]
          ++ items
        );
        # Makes the host key if this machine has none yet; "+" because the
        # service itself may not write there.
        ExecStartPre = "+${lib.getExe' config.systemd.package "systemd-creds"} setup";
        StateDirectory = "coel-secrets";
      };
    };
  };
}
