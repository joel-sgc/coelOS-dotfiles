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

  # Ends the session regardless of how it was started. "uwsm stop" only
  # tears down a session uwsm itself launched via wayland-wm@*.service;
  # a plain non-uwsm Hyprland launch has no such unit, so it logs
  # "Compositor is not running" and does nothing. loginctl terminate-session
  # goes through systemd-logind directly instead -- the one thing every
  # graphical session has regardless of compositor or launch method.
  logout = pkgs.writeShellApplication {
    name = "coel-logout";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      loginctl terminate-session "$XDG_SESSION_ID"
    '';
  };

  # Standalone Quickshell process, not part of Panel.qml's shell -- see
  # power-menu-shell.qml's own comment. pgrep guard: a second power-key
  # press while the menu's open should do nothing, not stack a second overlay.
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

  # Lists castable screens on the current network. Empty output means
  # nothing is discoverable -- campus/guest wifi usually isolates clients
  # and drops mDNS, so only Wi-Fi Direct Miracast can work there.
  castScan = pkgs.writeShellApplication {
    name = "coel-cast-scan";
    runtimeInputs = [
      pkgs.avahi
      pkgs.coreutils
      pkgs.gawk
    ];
    # `avahi-browse -t` only dumps the cache and exits; on a fresh network
    # that came back empty, so browse live first to fill it, then read it.
    text = ''
      timeout 3 avahi-browse -a -r -p >/dev/null 2>&1 || true
      avahi-browse -a -r -t -p \
        | awk -F';' '$1 == "=" && $5 ~ /_(googlecast|airplay|raop|display|androidtvremote2)\._tcp/ { print $5 "  " $4 "  " $8 ":" $9 }' \
        | sort -u
    '';
  };

  # xdg-desktop-portal-hyprland runs this instead of its stock
  # hyprland-share-picker (xdph.conf entry at the bottom).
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

  # For when there's no network. --offline/--no-net only stop substituter
  # (binary cache) lookups -- a fixed-output derivation (fetchurl and the
  # like) still tries to fetch for real if its content isn't already in the
  # store, offline or not. coel-rebuild-offline.py tells the two apart
  # (only an FOD can ever touch network, sandboxing keeps every other
  # derivation off it regardless of connectivity) and, if some uncommitted
  # change is the reason one isn't cached, stashes just enough of the
  # working tree to clear it before switching.
  rebuildOfflineRun = pkgs.writers.writePython3Bin "coel-rebuild-offline-run"
    { flakeIgnore = [ "E501" ]; }
    (builtins.replaceStrings [ "@host@" ] [ osConfig.networking.hostName ]
      (builtins.readFile ../scripts/coel-rebuild-offline.py));

  rebuildOffline = pkgs.writeShellApplication {
    name = "coel-rebuild-offline";
    runtimeInputs = [
      showDone
      rebuildOfflineRun
    ];
    text = ''
      trap 'coel-show-done --status "$?"' EXIT
      coel-rebuild-offline-run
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

  # Stores the Bambu printer's host/serial/access code in the keyring; `get`
  # is what coel-bambu.py (the island printer daemon) reads.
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

  # Super+A: silent full-screen capture -> headless claude -> clipboard +
  # bar status chip. `claude` comes from the user profile, not pinned here.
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
  # Keeps a one-shot script's terminal window open until a key is pressed,
  # so output stays scrollable (writeShellApplication's `set -euo pipefail`
  # would otherwise close ghostty before anyone could read the error).
  # Install as an EXIT trap so it fires on failure too:
  #   trap 'coel-show-done --status "$?"' EXIT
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
    rebuildOffline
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
  # only reads this at startup, so a changed file restarts it (`|| true`:
  # the user manager may not be up yet, e.g. first rebuild before login).
  config.xdg.configFile."hypr/xdph.conf" = {
    onChange = "systemctl --user restart xdg-desktop-portal-hyprland.service || true";
    text = ''
      screencopy {
          custom_picker_binary = ${sharePicker}/bin/coel-share-picker
          # TESTING, not final: forces SHM capture buffers for every
          # screen-share app (not just AirPlay) to work around a Hyprland
          # DMA-BUF crash on this AMD iGPU (modules/airplay/README.md).
          # Weighing against a more scoped doubletake-side fix.
          force_shm = true
      }
    '';
  };
}
