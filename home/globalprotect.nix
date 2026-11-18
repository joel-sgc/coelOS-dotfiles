{
  pkgs,
  pkgs-pinned,
  ...
}:

let
  gpFHS = (import ../modules/globalprotect/fhs.nix { pkgs = pkgs-pinned; }) "globalprotect-agent-fhs";

  portal = "secureaccess.luc.edu";
  username = "your-login@example.edu";

  # Secret Service (libsecret / `secret-tool`) attributes for the stored LUC
  # portal password. On this box org.freedesktop.secrets is owned by
  # gnome-keyring (PAM-unlocked at login), so we go through libsecret. The lookup key
  # is the (service, account) pair below.
  secretService = "coel-vpn";
  secretAccount = username;
  secretLabel = "LUC GlobalProtect";

  # Driven wrapper around the vendor `globalprotect connect`. LUC auth is
  # plain username+password against the portal (no SAML) followed by a
  # gateway OTP challenge -- see home/globalprotect/gp-connect.exp for the
  # reverse-engineered flow.
  #
  # Built to be called from another program (a Go TUI, a script):
  #   - no controlling tty needed; expect makes its own pty for the CLI
  #   - portal password comes from the keyring (or $GP_PASSWORD)
  #   - MFA code comes from argv[0], $GP_MFA_CODE, or one line of stdin
  #     printed after the "GP_STATUS: mfa-required" marker
  #   - progress is emitted as "GP_STATUS: <state>" lines on stdout;
  #     raw client chatter goes to stderr. auth-failed-adjacent states are
  #     split out (password-rejected / mfa-failed / unexpected-exit) so a
  #     caller isn't stuck with one indistinguishable "auth-failed" for
  #     three different causes -- see gp-connect.exp's own header.
  #   - exit: 0 connected | 2 auth-failed | 3 no-password
  #           | 4 timeout/needs-attention | 5 mfa not supplied
  vpnConnect = pkgs.writeShellApplication {
    name = "coel-vpn-connect";
    runtimeInputs = [
      gpFHS
      pkgs.expect
      pkgs.libsecret
      pkgs.systemd
      pkgs.gnugrep
      pkgs.coreutils
      vpnStatus
    ];
    text = ''
      if [ "''${1:-}" = "-h" ] || [ "''${1:-}" = "--help" ]; then
        cat >&2 <<'EOF'
      coel-vpn-connect [MFA_CODE]

        Connects the LUC GlobalProtect VPN. Portal password is read from the
        login keyring (store it once with coel-vpn-set-password).

        MFA code sources, in order of precedence:
          1. MFA_CODE argument
          2. $GP_MFA_CODE
          3. a single line on stdin, read after this prints:  GP_STATUS: mfa-required

        Override: $GP_PASSWORD (skip the keyring lookup)

        stdout: "GP_STATUS: <state>" lines   stderr: raw client output
        states: connecting mfa-required mfa-rejected connected
                password-rejected mfa-failed auth-failed unexpected-exit
                no-password mfa-timeout needs-attention timeout
        exit:   0 connected | 2 auth-failed/password-rejected/mfa-failed/
                unexpected-exit | 3 no-password
                4 timeout/needs-attention | 5 mfa not supplied
      EOF
        exit 0
      fi

      # Self-heal: restart a dead/inactive agent, and no-op if already up so
      # a stale UI state can't kick off a pointless (lockout-risking) login.
      if ! systemctl --user is-active --quiet globalprotect-agent; then
        echo "coel-vpn-connect: agent inactive, restarting it" >&2
        systemctl --user restart globalprotect-agent
        sleep 2
      fi
      if coel-vpn-status 2>/dev/null | grep -q '^connected'; then
        echo "GP_STATUS: connected"
        exit 0
      fi

      export GP_PORTAL=${portal}
      export GP_USERNAME=${username}
      export GP_FHS_CMD=globalprotect-agent-fhs

      if [ -z "''${GP_PASSWORD:-}" ]; then
        if GP_PASSWORD=$(secret-tool lookup service ${secretService} account '${secretAccount}' 2>/dev/null) \
           && [ -n "$GP_PASSWORD" ]; then
          export GP_PASSWORD
        else
          echo "GP_STATUS: no-password"
          echo "coel-vpn-connect: no password in keyring -- run 'coel-vpn-set-password' or set GP_PASSWORD." >&2
          exit 3
        fi
      fi

      exec expect -f ${./globalprotect/gp-connect.exp} "$@"
    '';
  };

  # One-time helper: stash the LUC portal password in the login keyring so
  # coel-vpn-connect can read it. Re-run to update it (e.g. after a password
  # change). Neither this nor the Nix store ever holds the secret.
  vpnSetPassword = pkgs.writeShellApplication {
    name = "coel-vpn-set-password";
    runtimeInputs = [ pkgs.libsecret ];
    text = ''
      printf 'LUC portal password for %s: ' '${secretAccount}' >&2
      read -rs pw; echo >&2
      [ -n "$pw" ] || { echo 'empty -- aborting, nothing changed' >&2; exit 1; }
      printf '%s' "$pw" | secret-tool store --label='${secretLabel}' \
        service ${secretService} account '${secretAccount}'
      echo "stored in keyring (service=${secretService} account=${secretAccount})" >&2
    '';
  };

  # Remove the stored password from the keyring.
  vpnForgetPassword = pkgs.writeShellApplication {
    name = "coel-vpn-forget-password";
    runtimeInputs = [ pkgs.libsecret ];
    text = ''
      secret-tool clear service ${secretService} account '${secretAccount}'
      echo "cleared keyring entry (service=${secretService} account=${secretAccount})" >&2
    '';
  };

  # Machine-readable status probe for the TUI / panel to poll. Prints one
  # token on stdout:
  #   connected | connected-internal | connecting | disconnecting
  #   | disconnected | agent-down | unknown
  # Exit 0 iff connected (either flavour).
  #
  # The vendor client reports many more states than Connected/Disconnected
  # (seen in PanGPA.log): "OnDemand mode." (its idle state -- NOT an
  # unknown), "Retrieving configuration...", "Discovering network...",
  # "Restoring VPN Connection", and "Disconnected" carrying an <error>.
  # Anything unrecognised is cross-checked against the gpd0 interface so a
  # new banner string can't leave the UI stuck on "unknown". The call is
  # bounded by a timeout so a wedged agent shows up as agent-down instead of
  # hanging the poller.
  vpnStatus = pkgs.writeShellApplication {
    name = "coel-vpn-status";
    runtimeInputs = [
      gpFHS
      pkgs.coreutils
      pkgs.iproute2
      pkgs.systemd
    ];
    text = ''
      if ! systemctl --user is-active --quiet globalprotect-agent; then
        echo agent-down; exit 1
      fi

      rc=0
      out=$(timeout 8 globalprotect-agent-fhs -c 'cd /opt/paloaltonetworks/globalprotect && ./globalprotect show --status' 2>&1) || rc=$?
      if [ "$rc" -eq 124 ]; then
        echo agent-down; exit 1
      fi
      echo "coel-vpn-status raw: $out" >&2

      shopt -s nocasematch
      case "$out" in
        *"Connected - Internal"*)                 echo connected-internal; exit 0 ;;
        *"Not Connected"*|*"Disconnected"*|*"OnDemand"*|*"Disabled"*)
                                                  echo disconnected;       exit 1 ;;
        *"Disconnecting"*)                        echo disconnecting;      exit 1 ;;
        *"Retrieving"*|*"Discovering"*|*"Restoring"*|*"Connecting"*|*"Authenticating"*)
                                                  echo connecting;         exit 1 ;;
        *"Connected"*)                            echo connected;          exit 0 ;;
      esac

      # Unrecognised banner: fall back to ground truth from the tunnel
      # interface (gpd0 with an address == up).
      if ip -br addr show dev gpd0 2>/dev/null | grep -q -E 'UP|UNKNOWN.*[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+'; then
        echo connected; exit 0
      fi
      if [ -z "$out" ]; then echo agent-down; else echo unknown; fi
      exit 1
    '';
  };

  # Disconnect is already non-interactive. Uses the system daemon's FHS
  # wrapper (globalprotect-fhs, from modules/globalprotect.nix -- on PATH
  # via environment.systemPackages there), not the agent's.
  vpnDisconnect = pkgs.writeShellApplication {
    name = "coel-vpn-disconnect";
    text = ''
      globalprotect-fhs -c 'cd /opt/paloaltonetworks/globalprotect && ./globalprotect disconnect' >&2 || true
      echo "GP_STATUS: disconnected"
    '';
  };

  # The agent (re)creates ~/GP_HTML every time it starts -- scratch area for
  # a browser-based SAML login handoff, hardcoded from $HOME in the vendor
  # binaries so it can't be relocated. LUC login here is plain password+OTP
  # (see vpnConnect), so nothing uses it after startup and it just sits as
  # clutter. Deleted only once idle for 15 minutes, since a browser login
  # could still be mid-flight; the client recreates it on demand.
  gpHtmlCleanup = pkgs.writeShellApplication {
    name = "coel-gp-html-cleanup";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      dir="$HOME/GP_HTML"
      [ -d "$dir" ] || exit 0

      if [ -n "$(find "$dir" -mmin -15 -print -quit)" ]; then
        exit 0
      fi

      rm -rf -- "$dir"
    '';
  };
in
{
  # Exposes `globalprotect-agent-fhs` on PATH so the vendor `globalprotect`
  # CLI (connect/disconnect/show --status) can be run by hand -- it was
  # previously only reachable via its full store path inside the systemd
  # service below.
  home.packages = [
    gpFHS
    vpnConnect
    vpnSetPassword
    vpnForgetPassword
    vpnStatus
    vpnDisconnect
  ];

  systemd.user.services.globalprotect-agent = {
    Unit.Description = "GlobalProtect VPN client Agent";
    Install.WantedBy = [ "default.target" ];
    Service = {
      Type = "simple";
      ExecStart = "${gpFHS}/bin/globalprotect-agent-fhs -c 'cd /opt/paloaltonetworks/globalprotect && ./PanGPA start'";
      # "on-failure" isn't enough: a home-manager switch's restart of this
      # unit can leave PanGPA exiting clean (status 0) instead of running
      # as the long-lived service it's supposed to be, silently requiring a
      # manual restart before VPN connect attempts would stop refusing.
      # "always" restarts on any exit, clean or not.
      Restart = "always";
      RestartSec = 1;
    };
  };

  # Sweeps ~/GP_HTML every few minutes; see gpHtmlCleanup above for why and
  # for what "idle" means.
  systemd.user.services.gp-html-cleanup = {
    Unit.Description = "Remove idle ~/GP_HTML left by the GlobalProtect agent";
    Service = {
      Type = "oneshot";
      ExecStart = "${gpHtmlCleanup}/bin/coel-gp-html-cleanup";
    };
  };

  systemd.user.timers.gp-html-cleanup = {
    Unit.Description = "Periodically remove idle ~/GP_HTML";
    Timer = {
      OnBootSec = "5min";
      OnUnitActiveSec = "5min";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
