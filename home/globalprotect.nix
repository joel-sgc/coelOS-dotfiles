{
  pkgs,
  lib,
  host,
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

  # libsecret lookup key for the stored LUC portal password; gnome-keyring
  # owns org.freedesktop.secrets on this box (PAM-unlocked at login).
  secretService = "coel-vpn";
  secretLabel = "${host.vpn.name} GlobalProtect";

  # Separate keyring service for the TOTP seed behind the MFA prompt, kept
  # apart from the portal password so rotating one doesn't touch the other.
  # This is the raw secret Microsoft's "can't scan the QR code?" enrollment
  # option shows once -- as sensitive as the password, since anyone with it
  # can generate valid codes indefinitely. Optional: without it,
  # coel-vpn-connect falls back to an interactive stdin prompt.
  mfaSecretService = "coel-vpn-mfa";
  mfaSecretLabel = "${host.vpn.name} GlobalProtect MFA seed";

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
      pkgs.libsecret
      pkgs.oath-toolkit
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
        is read from the login keyring (store it once with
        coel-vpn-set-password).

        MFA code sources, in order of precedence:
          1. MFA_CODE argument
          2. $GP_MFA_CODE
          3. a TOTP code generated from a seed in the keyring, if one was
             stored with coel-vpn-set-mfa-secret
          4. a single line on stdin, read after this prints:  GP_STATUS: mfa-required

        Override: $GP_PASSWORD (skip the keyring lookup)

        stdout: "GP_STATUS: <state>" lines   stderr: raw client output
        states: connecting mfa-required mfa-rejected authenticated connected
                password-rejected mfa-failed auth-failed unexpected-exit
                no-password mfa-timeout needs-attention timeout
        exit:   0 connected | 2 auth-failed/password-rejected/mfa-failed/
                unexpected-exit | 3 no-password
                4 timeout/needs-attention | 5 mfa not supplied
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
        if GP_PASSWORD=$(secret-tool lookup service ${secretService} account "$vpn_user" 2>/dev/null) \
           && [ -n "$GP_PASSWORD" ]; then
          export GP_PASSWORD
        else
          echo "GP_STATUS: no-password"
          echo "coel-vpn-connect: no password in keyring -- run 'coel-vpn-set-password' or set GP_PASSWORD." >&2
          exit 3
        fi
      fi

      # Skip the keyring hit if a code was already given (argv/$GP_MFA_CODE).
      if [ -z "''${GP_MFA_CODE:-}" ] && [ -z "''${1:-}" ]; then
        if mfa_secret=$(secret-tool lookup service ${mfaSecretService} account "$vpn_user" 2>/dev/null) \
           && [ -n "$mfa_secret" ]; then
          if GP_MFA_CODE=$(oathtool --totp -b "$mfa_secret" 2>/dev/null) && [ -n "$GP_MFA_CODE" ]; then
            export GP_MFA_CODE
          else
            echo "coel-vpn-connect: stored MFA seed produced no code (check system clock?); falling back to interactive MFA" >&2
          fi
        fi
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

  # Stashes the LUC portal password in the login keyring; re-run to update.
  # Neither this nor the Nix store ever holds the secret.
  vpnSetPassword = pkgs.writeShellApplication {
    name = "coel-vpn-set-password";
    runtimeInputs = [ pkgs.libsecret ];
    text = ''
      ${resolveUser}
      printf 'LUC portal password for %s: ' "$vpn_user" >&2
      read -rs pw; echo >&2
      [ -n "$pw" ] || { echo 'empty -- aborting, nothing changed' >&2; exit 1; }
      printf '%s' "$pw" | secret-tool store --label='${secretLabel}' \
        service ${secretService} account "$vpn_user"
      echo "stored in keyring (service=${secretService} account=$vpn_user)" >&2
    '';
  };

  # Remove the stored password from the keyring.
  vpnForgetPassword = pkgs.writeShellApplication {
    name = "coel-vpn-forget-password";
    runtimeInputs = [ pkgs.libsecret ];
    text = ''
      ${resolveUser}
      secret-tool clear service ${secretService} account "$vpn_user"
      echo "cleared keyring entry (service=${secretService} account=$vpn_user)" >&2
    '';
  };

  # Stashes the TOTP seed (not a 6-digit code) so coel-vpn-connect can
  # generate codes itself. Validated by generating a code before storing,
  # so a mistyped secret is caught here rather than at connect time.
  vpnSetMfaSecret = pkgs.writeShellApplication {
    name = "coel-vpn-set-mfa-secret";
    runtimeInputs = [ pkgs.libsecret pkgs.oath-toolkit ];
    text = ''
      ${resolveUser}
      printf 'TOTP secret key for %s (from the MFA enrollment page): ' "$vpn_user" >&2
      read -rs raw; echo >&2
      # Microsoft shows it in space-separated groups; strip all whitespace.
      secret=$(printf '%s' "$raw" | tr -d '[:space:]')
      [ -n "$secret" ] || { echo 'empty -- aborting, nothing changed' >&2; exit 1; }

      if ! code=$(oathtool --totp -b "$secret" 2>&1); then
        echo "coel-vpn-set-mfa-secret: that didn't produce a valid code ($code) -- not storing it" >&2
        exit 1
      fi
      echo "generated a test code ($code) -- if that doesn't match your app right now, double-check the secret before trusting this" >&2

      printf '%s' "$secret" | secret-tool store --label='${mfaSecretLabel}' \
        service ${mfaSecretService} account "$vpn_user"
      echo "stored in keyring (service=${mfaSecretService} account=$vpn_user)" >&2
    '';
  };

  # Remove the stored MFA seed from the keyring (back to interactive MFA).
  vpnForgetMfaSecret = pkgs.writeShellApplication {
    name = "coel-vpn-forget-mfa-secret";
    runtimeInputs = [ pkgs.libsecret ];
    text = ''
      ${resolveUser}
      secret-tool clear service ${mfaSecretService} account "$vpn_user"
      echo "cleared keyring entry (service=${mfaSecretService} account=$vpn_user)" >&2
    '';
  };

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
