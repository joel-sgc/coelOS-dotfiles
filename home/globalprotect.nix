{
  pkgs,
  lib,
  host,
  osConfig,
  ...
}:

let
  inherit (host.vpn) portal;

  # Sets $vpn_user. The login can stay out of the repository: $GP_USERNAME,
  # else vpn.username from host.nix, else ~/.config/coel/vpn-username.
  resolveUser = ''
    vpn_user="''${GP_USERNAME:-}"
    [ -n "$vpn_user" ] || vpn_user=${lib.escapeShellArg host.vpn.username}
    [ -n "$vpn_user" ] || vpn_user=$(head -n 1 "''${XDG_CONFIG_HOME:-$HOME/.config}/coel/vpn-username" 2>/dev/null || true)
    if [ -z "$vpn_user" ]; then
      echo "no VPN login: put it in ~/.config/coel/vpn-username" >&2
      exit 3
    fi
  '';

  # The portal password and the TOTP seed behind the MFA prompt live in the
  # protected store (modules/secrets, bundle "vpn"), not in the login keyring:
  # every connect asks for a fingerprint. The seed is the raw secret that
  # Microsoft's "can't scan the QR code?" enrollment option shows once; anyone
  # with it can make valid codes, so it never leaves that service. Optional:
  # without it, coel-vpn-connect falls back to an interactive stdin prompt.
  secrets = osConfig.services.coel-secrets.package;

  # Wrapper around `openconnect --protocol=gp` (root-privileged half in
  # modules/globalprotect-openconnect.nix). LUC auth is plain
  # username+password against the portal (no SAML) plus a gateway OTP
  # challenge -- see home/globalprotect/openconnect-authenticate.exp for the
  # reverse-engineered prompt flow. The vendor PAN client this used to drive
  # is gone; see [[project_globalprotect_luc]].
  #
  # Two phases: (1) unprivileged -- openconnect-authenticate.exp drives
  # `openconnect --authenticate` and writes the session cookie to this
  # user's runtime dir, never argv or a log; (2) root, on demand --
  # `systemctl start openconnect-luc@<uid>.service` (polkit-authorized for
  # this user/unit, openconnect-luc-polkit.js) reads that cookie and makes
  # the tunnel.
  #
  # See the --help text below for the stdin/stdout contract.
  vpnConnect = pkgs.writeShellApplication {
    name = "coel-vpn-connect";
    runtimeInputs = [
      pkgs.expect
      secrets
      pkgs.systemd
      pkgs.gnugrep
      pkgs.coreutils
      vpnStatus
    ];
    text = ''
      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        cat >&2 <<'EOF'
      coel-vpn-connect [MFA_CODE]

        Connects the LUC GlobalProtect VPN (via openconnect). Portal password
        and code come from the protected store after a fingerprint prompt
        (store them once with coel-vpn-set-password, coel-vpn-set-mfa-secret).

        MFA code sources, in order of precedence:
          1. MFA_CODE argument
          2. $GP_MFA_CODE
          3. a code made by the protected store, if a seed was stored with
             coel-vpn-set-mfa-secret
          4. a single line on stdin, read after this prints:  GP_STATUS: mfa-required

        Override: $GP_PASSWORD (skip the protected store: no prompt, no source 3)

        stdout: "GP_STATUS: <state>" lines   stderr: raw client output
        states: connecting mfa-required mfa-rejected authenticated connected
                password-rejected mfa-failed auth-failed unexpected-exit
                no-password not-approved mfa-timeout needs-attention timeout
        exit:   0 connected | 2 auth-failed/password-rejected/mfa-failed/
                unexpected-exit | 3 no-password
                4 timeout/needs-attention | 5 mfa not supplied
                6 not-approved
      EOF
        exit 0
      fi

      # No-op if already up so a stale UI state can't kick off a pointless
      # (lockout-risking) login.
      if coel-vpn-status 2>/dev/null | grep -q '^connected'; then
        echo "GP_STATUS: connected"
        exit 0
      fi

      uid=$(id -u)
      unit="openconnect-luc@$uid.service"

      ${resolveUser}
      export GP_PORTAL=${portal}
      export GP_USERNAME="$vpn_user"
      export GP_SESSION_FILE="''${XDG_RUNTIME_DIR:-/run/user/$uid}/coel-openconnect-luc-session"

      if [ -z "''${GP_PASSWORD:-}" ]; then
        # Without a password there is nothing to approve.
        if ! coel-secrets list | grep -qx 'vpn\.password'; then
          echo "GP_STATUS: no-password"
          echo "coel-vpn-connect: no stored password -- run 'coel-vpn-set-password' or set GP_PASSWORD." >&2
          exit 3
        fi
        if ! released=$(coel-secrets get vpn); then
          echo "GP_STATUS: not-approved"
          exit 6
        fi
        while IFS= read -r line; do
          case "$line" in
            password=*) export GP_PASSWORD="''${line#password=}" ;;
            code=*) [ -n "''${GP_MFA_CODE:-}" ] || export GP_MFA_CODE="''${line#code=}" ;;
          esac
        done <<<"$released"
        unset released line
      fi

      expect -f ${./globalprotect/openconnect-authenticate.exp} "$@"

      if ! systemctl start "$unit"; then
        echo "coel-vpn-connect: failed to start $unit -- see: journalctl -u $unit" >&2
        echo "GP_STATUS: unexpected-exit"
        exit 2
      fi

      for _ in 1 2 3 4 5 6 7 8; do
        sleep 1
        state=$(systemctl is-active "$unit" 2>/dev/null || true)
        if [ "$state" = "failed" ]; then
          echo "coel-vpn-connect: $unit failed -- see: journalctl -u $unit" >&2
          echo "GP_STATUS: unexpected-exit"
          exit 2
        fi
        if coel-vpn-status 2>/dev/null | grep -q '^connected'; then
          echo "GP_STATUS: connected"
          exit 0
        fi
      done

      echo "coel-vpn-connect: tunnel did not come up within 8s of $unit starting" >&2
      echo "GP_STATUS: timeout"
      exit 4
    '';
  };

  # Each of these asks for a fingerprint. Re-run a set command to update.
  vpnSecret =
    name: command: pkgs.writeShellScriptBin name "exec ${lib.getExe secrets} ${command}";
  vpnSetPassword = vpnSecret "coel-vpn-set-password" "set vpn password";
  vpnForgetPassword = vpnSecret "coel-vpn-forget-password" "forget vpn password";
  # Prints a code made from the new seed, to compare with another authenticator.
  vpnSetMfaSecret = vpnSecret "coel-vpn-set-mfa-secret" "set vpn code";
  vpnForgetMfaSecret = vpnSecret "coel-vpn-forget-mfa-secret" "forget vpn code";

  # Prints one token on stdout (connected | connecting | disconnecting |
  # disconnected); exit 0 iff connected. Ground truth is the gpd0 interface
  # having an address, checked first; systemctl state is only a fallback
  # for the brief startup/teardown windows before/after that.
  vpnStatus = pkgs.writeShellApplication {
    name = "coel-vpn-status";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.iproute2
      pkgs.systemd
    ];
    text = ''
      if ip -br addr show dev gpd0 2>/dev/null | grep -q -E 'UP|UNKNOWN.*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'; then
        echo connected; exit 0
      fi

      unit="openconnect-luc@$(id -u).service"
      state=$(systemctl is-active "$unit" 2>/dev/null || true)
      echo "coel-vpn-status: $unit is $state" >&2

      case "$state" in
        activating)   echo connecting;    exit 1 ;;
        deactivating) echo disconnecting; exit 1 ;;
        active)       echo connecting;    exit 1 ;; # up per systemd, interface not there yet/anymore
        *)            echo disconnected;  exit 1 ;;
      esac
    '';
  };

  # Stopping the unit tears the tunnel down (SIGTERM to the cgroup);
  # authorized by the same polkit rule as the start (openconnect-luc-polkit.js).
  vpnDisconnect = pkgs.writeShellApplication {
    name = "coel-vpn-disconnect";
    runtimeInputs = [ pkgs.systemd pkgs.coreutils ];
    text = ''
      systemctl stop "openconnect-luc@$(id -u).service" >&2 || true
      echo "GP_STATUS: disconnected"
    '';
  };

in
{
  home.packages = [
    vpnConnect
    vpnSetPassword
    vpnForgetPassword
    vpnSetMfaSecret
    vpnForgetMfaSecret
    vpnStatus
    vpnDisconnect
  ];
}
