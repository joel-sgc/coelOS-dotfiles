{ config, pkgs, lib, osConfig, ... }:

let
  icons = import ./icons.nix { inherit lib; };

  # `-d` also deletes old generations of the system profile, which is what
  # actually frees the space; without sudo it would only clean the user's
  # own profiles. Hold-open is inlined as an EXIT trap (fires on failure
  # too) rather than using showDone below, since this doesn't need gum.
  purge = pkgs.writeShellApplication {
    name = "coel-purge";
    text = ''
      hold_open() {
        local status=$?
        echo
        read -n 1 -s -r -p "Press any key to close..."
        exit "$status"
      }
      trap hold_open EXIT

      echo "Purging CoelOS: sudo nix-collect-garbage -d"
      echo
      sudo nix-collect-garbage -d
    '';
  };

  # Ends the current graphical session regardless of how it was started --
  # "uwsm stop" (what $mainMod+M and the power dropdown's logout button used
  # to run directly) only tears down a session uwsm itself launched via its
  # own wayland-wm@*.service unit; a session started any other way (e.g. a
  # plain, non-uwsm-wrapped Hyprland launch) has no such unit for it to find, so it just logs "Compositor is
  # not running" and does nothing (confirmed live via journalctl after this
  # exact symptom: Super+M did nothing while using the greeter's "Hyprland"
  # entry rather than "Hyprland (uwsm-managed)"). `loginctl terminate-
  # session` instead goes through systemd-logind directly -- the one thing
  # every graphical session has in common (pam_systemd registers one
  # regardless of compositor or launch method) -- which kills every process
  # in the session's scope, triggering whatever normal shutdown handling
  # that compositor has either way. $XDG_SESSION_ID is set by pam_systemd
  # for exactly this reason.
  logout = pkgs.writeShellApplication {
    name = "coel-logout";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      loginctl terminate-session "$XDG_SESSION_ID"
    '';
  };

  # Launched by home/hyprland.nix's XF86PowerOff bind -- see
  # home/quickshell/power-menu-shell.qml's own comment for why this is a
  # separate, standalone Quickshell process (not part of Panel.qml's
  # already-running shell) and why it points at the live repo path rather
  # than a Nix-store copy. The pgrep guard keys on that same path for the
  # same reason: a second power-key press while the menu's already open
  # should do nothing, not stack a second overlay on top of the first.
  powerMenu = pkgs.writeShellApplication {
    name = "coel-power-menu";
    runtimeInputs = [
      pkgs.quickshell
      pkgs.procps
    ];
    text = ''
      if pgrep -f "quickshell -p .*power-menu-shell\.qml" >/dev/null; then
        exit 0
      fi
      exec quickshell -p "$HOME/.nixos/home/quickshell/power-menu-shell.qml"
    '';
  };

  # Display arrangement modal -- bound to Super+P in home/hyprland.nix (the
  # laptop's F9 display key sends Super+P). Standalone process like the
  # power menu, with the same already-open guard.
  displays = pkgs.writeShellApplication {
    name = "coel-displays";
    runtimeInputs = [
      pkgs.quickshell
      pkgs.procps
    ];
    text = ''
      if pgrep -f "quickshell -p .*display-modes-shell\.qml" >/dev/null; then
        exit 0
      fi
      exec quickshell -p "$HOME/.nixos/home/quickshell/display-modes-shell.qml"
    '';
  };

  # Lists what is announcing itself on the current network that a screen can
  # be cast to (Chromecast, AirPlay, Miracast-over-LAN, Android TV). Empty
  # output means nothing is discoverable here -- campus/guest wifi usually
  # isolates clients and drops mDNS -- so only Wi-Fi Direct Miracast can work.
  castScan = pkgs.writeShellApplication {
    name = "coel-cast-scan";
    runtimeInputs = [
      pkgs.avahi
      pkgs.coreutils
      pkgs.gawk
    ];
    # `avahi-browse -t` only dumps avahi's cache and exits, so on a fresh
    # network the first scan came back empty and the second worked. Browse
    # live for a few seconds first (output discarded) to fill the cache, then
    # read it. timeout kills the live browse on purpose, hence the silenced
    # stderr ("Got SIGTERM, quitting.") and `|| true`.
    text = ''
      timeout 3 avahi-browse -a -r -p >/dev/null 2>&1 || true
      avahi-browse -a -r -t -p \
        | awk -F';' '$1 == "=" && $5 ~ /_(googlecast|airplay|raop|display|androidtvremote2)\._tcp/ { print $5 "  " $4 "  " $8 ":" $9 }' \
        | sort -u
    '';
  };

  # Screen share picker -- xdg-desktop-portal-hyprland runs this (see the
  # xdph.conf entry at the bottom) instead of its stock hyprland-share-picker.
  # The script lives in the repo so its comments sit next to the Quickshell
  # side of the contract (home/quickshell/screenshare/SharePicker.qml); like
  # coel-power-menu it launches the live repo copy of the QML.
  sharePicker = pkgs.writeShellApplication {
    name = "coel-share-picker";
    runtimeInputs = [
      pkgs.quickshell
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = builtins.readFile ./quickshell/screenshare/picker.sh;
  };

  rebuild = pkgs.writeShellApplication {
    name = "coel-rebuild";
    runtimeInputs = [ showDone ];
    text = ''
      trap 'coel-show-done --status "$?"' EXIT

      echo "Rebuilding CoelOS: sudo nixos-rebuild switch --flake ~/.nixos#${osConfig.networking.hostName}"
      echo
      sudo nixos-rebuild switch --flake "$HOME/.nixos#${osConfig.networking.hostName}"
    '';
  };

  update = pkgs.writeShellApplication {
    name = "coel-update";
    runtimeInputs = [ showDone ];
    text = ''
      trap 'coel-show-done --status "$?"' EXIT
      echo

      echo "Updating flake inputs..."
      nix flake update --flake "$HOME/.nixos"
      echo
      echo "Rebuilding CoelOS: sudo nixos-rebuild switch --flake ~/.nixos#${osConfig.networking.hostName}"
      sudo nixos-rebuild switch --flake "$HOME/.nixos#${osConfig.networking.hostName}"
    '';
  };

  # --- Screenshot / screen recording -------------------------------------
  screenshot = pkgs.writeShellApplication {
    name = "coel-screenshot";
    runtimeInputs = with pkgs; [
      grim
      slurp
      wayfreeze
      satty
      jq
      hyprland
      wl-clipboard
      libnotify
      quickshell
    ];
    text = builtins.readFile ../scripts/coel-screenshot.sh;
  };

  # Super+A: silent full-screen capture -> headless claude -> clipboard +
  # bar status chip. `claude` itself comes from the user profile (not
  # pinned here) so it tracks however it's installed.
  # Stores the Bambu printer's host/serial/access code in the keyring; `get` is
  # what home/quickshell/scripts/coel-bambu.py (the island printer daemon) reads.
  bambuSetup = pkgs.writeShellApplication {
    name = "coel-bambu-setup";
    runtimeInputs = with pkgs; [
      libsecret
      jq
    ];
    text = builtins.readFile ../scripts/coel-bambu-setup.sh;
  };

  # The portal's file chooser from the command line (the desktop's phone card
  # uses it for "send file"); prints the chosen paths.
  pickFile = pkgs.writers.writePython3Bin "coel-pick-file"
    {
      libraries = [ pkgs.python3Packages.dbus-next ];
      flakeIgnore = [ "E501" ];
    }
    (builtins.readFile ../scripts/coel-pick-file.py);

  askScreen = pkgs.writeShellApplication {
    name = "coel-ask-screen";
    runtimeInputs = with pkgs; [
      grim
      hyprland
      wl-clipboard
      quickshell
      procps
      coreutils
      gnugrep
    ];
    text =
      builtins.replaceStrings [ "@askProxy@" ] [ config.coel.askProxy ]
        (builtins.readFile ../scripts/coel-ask-screen.sh);
  };

  screenrecord = pkgs.writeShellApplication {
    name = "coel-screenrecord";
    runtimeInputs = with pkgs; [
      gpu-screen-recorder
      v4l-utils
      ffmpeg
      hyprland
      jq
      libnotify
      procps
    ];
    text = builtins.readFile ../scripts/coel-screenrecord.sh;
  };

  # --- Fingerprint helpers ------------------------------------------------
  # Keeps a one-shot script's terminal window open until a key is pressed, so
  # output stays scrollable. Scripts built with writeShellApplication
  # (`set -euo pipefail`) would otherwise exit and close ghostty with the
  # error gone before this ever ran, so scripts install it as an EXIT trap
  # instead of calling it at the bottom, which fires on failure too:
  #
  #   trap 'coel-show-done --status "$?"' EXIT
  #
  # `--status N` picks the message: "Done!" for 0, a red failure line
  # otherwise. An optional TITLE can still be passed as the first argument.
  showDone = pkgs.writeShellApplication {
    name = "coel-show-done";
    runtimeInputs = [ pkgs.gum ];
    text = ''
      status=0
      if [ "''${1:-}" = "--status" ]; then
        status="''${2:-0}"
        shift 2
      fi

      # Ctrl+C, or the window itself closing (SIGHUP/SIGTERM): nobody is
      # left to read anything.
      case "$status" in
        129 | 130 | 143) exit "$status" ;;
      esac

      if [ "$status" -ne 0 ]; then
        printf '\n\033[1;31mFailed (exit %s) -- scroll up to see what went wrong.\033[0m\n' "$status"
        TITLE="''${1:-Press any key to close...}"
      else
        TITLE="''${1:-Done! Press any key to close...}"
      fi

      echo
      gum spin --spinner "globe" --title "$TITLE" -- bash -c 'read -n 1 -s'
      exit "$status"
    '';
  };

  fingerprintEnroll = pkgs.writeShellApplication {
    name = "coel-fingerprint-enroll";
    runtimeInputs = [
      pkgs.fprintd
      showDone
    ];
    text = ''
      trap 'coel-show-done --status "$?"' EXIT

      sudo pkill fprintd || true
      sudo fprintd-enroll "$USER"
    '';
  };

  fingerprintDelete = pkgs.writeShellApplication {
    name = "coel-fingerprint-delete";
    runtimeInputs = [ showDone ];
    text = ''
      trap 'coel-show-done --status "$?"' EXIT

      sudo -v
      sleep 0.2
      sudo fprintd-delete "$USER"
    '';
  };

  # Enroll and delete live together in one menu (unlike the split
  # Settings/Uninstall menus this was ported from) so fingerprintDelete has
  # somewhere to be reached from.
  fingerprintMenu = pkgs.writeShellScriptBin "coel-fingerprint-menu" ''
    #!/usr/bin/env bash
    choice=$(printf \
    "${icons.enroll}  Enroll\n\
    ${icons.delete}  Delete\n" | rofi -dmenu -i -p "Fingerprint" -lines 10 -no-fixed-num-lines)

    exit_code=$?

    case "$choice" in
    	*Enroll*) exec ghostty --class=com.coelos.floating -e coel-fingerprint-enroll ;;
    	*Delete*) exec ghostty --class=com.coelos.floating -e coel-fingerprint-delete ;;
    esac

    if [ "$exit_code" -ne 0 ]; then
        exec coel-settings-menu
    fi
  '';
in
{
  options.coel.askProxy = lib.mkOption {
    type = lib.types.str;
    default = "";
    description = "HTTP proxy for coel-ask-screen (hosts/<name>/host.nix: askProxy).";
  };

  config.home.packages = [
    purge
    logout
    powerMenu
    displays
    castScan
    sharePicker
    rebuild
    update
    screenshot
    askScreen
    bambuSetup
    pickFile
    pkgs.hyprpicker
    screenrecord
    showDone
    fingerprintEnroll
    fingerprintDelete
    fingerprintMenu
  ];

  # Points xdg-desktop-portal-hyprland at the Quickshell picker. The portal
  # only reads this at startup, so a changed file restarts it (onChange runs
  # during activation; `|| true` because the user manager may not be up yet,
  # e.g. on the first rebuild before any login).
  config.xdg.configFile."hypr/xdph.conf" = {
    onChange = "systemctl --user restart xdg-desktop-portal-hyprland.service || true";
    text = ''
      screencopy {
          custom_picker_binary = ${sharePicker}/bin/coel-share-picker
          # TESTING (not a final decision): skips DMA-BUF, forces SHM-backed capture
          # buffers for every screencast session. Works around a Hyprland bug (DMA-BUF
          # import of the scanout buffer aborts the whole compositor on this AMD iGPU --
          # see modules/airplay/README.md), but affects every screen-share app, not just
          # AirPlay, while a capture is active. Being measured against a more scoped
          # doubletake-side fix before this is kept.
          force_shm = true
      }
    '';
  };
}
