{
  lib,
  pkgs,
  config,
  ...
}:

let
  shared = import ./theme/default.nix;
  inherit (shared) hypridle;

  # The real Quickshell-based lock screen (home/quickshell/lock/), replacing
  # hyprlock -- see programs.hyprlock's own comment below for why its config
  # stays as an unused manual fallback. Don't edit lock/*.qml while actually
  # locked: it points at the live repo path, so an in-progress edit
  # hot-reloads into a currently-held session lock.
  #
  # `coel-hub lock` (modules/session-hub.nix) locks this session, then goes
  # to the login screen -- only if this session is the one on screen, so an
  # idle session in the background is locked but doesn't steal focus.
  lockCmd = "/run/current-system/sw/bin/coel-hub lock";

  # Last resort only: suspends THIS session only if it's still the one on
  # screen (login screen not running); a background session never suspends
  # the machine while another is in use.
  suspendCmd = "/run/current-system/sw/bin/coel-hub suspend-fallback";
in
{
  # The three timeouts (lock / screen off / suspend) aren't set here: they
  # live in settings.toml's [idle] table so they can change without a
  # rebuild. This unit renders hypridle's config from that file on every
  # start (`coel-settings render-hypridle`); `coel-settings apply` restarts
  # it on changes. Defaults (missing file/key, or the guest account): 10min
  # -> lock, 15 -> screen off, 20 -> suspend.
  #
  # Replaces home-manager's services.hypridle, which can only ship a fixed
  # config file from the Nix store.
  systemd.user.services.hypridle =
    let
      dpms = state: "hyprctl dispatch 'hl.dsp.dpms({ action = \"${state}\" })'";
      # Lock.qml stays alive after unlocking until this marker says the
      # compositor has seen it. A script so hyprlang never expands the vars.
      unlocked = pkgs.writeShellScript "coel-unlocked" ''
        : > "$XDG_RUNTIME_DIR/coel-unlocked-$HYPRLAND_INSTANCE_SIGNATURE"
      '';
      # hypridle 0.1.7 searches default config locations *before* honouring
      # -c and aborts if none exist there, so a config only in
      # $XDG_RUNTIME_DIR crash-looped for weeks. The rendered file goes in a
      # private <dir>/hypr/hypridle.conf with <dir> first on
      # XDG_CONFIG_DIRS, keeping -c too.
      run = pkgs.writeShellScript "hypridle-run" ''
        dir="''${XDG_RUNTIME_DIR:-/tmp}/coel-hypridle"
        mkdir -p "$dir/hypr"
        conf="$dir/hypr/hypridle.conf"
        export XDG_CONFIG_DIRS="$dir''${XDG_CONFIG_DIRS:+:$XDG_CONFIG_DIRS}"
        ${pkgs.python3}/bin/python3 ${./settings/coel_settings.py} render-hypridle \
          --out "$conf" \
          --lock-cmd ${lib.escapeShellArg lockCmd} \
          --suspend-cmd ${lib.escapeShellArg suspendCmd} \
          --dpms-on-cmd ${lib.escapeShellArg (dpms "on")} \
          --dpms-off-cmd ${lib.escapeShellArg (dpms "off")} \
          --on-unlock-cmd ${lib.escapeShellArg "${unlocked}"}
        exec ${pkgs.hypridle}/bin/hypridle -c "$conf"
      '';
    in
    {
      Install.WantedBy = [ config.wayland.systemd.target ];
      Unit = {
        ConditionEnvironment = "WAYLAND_DISPLAY";
        Description = "hypridle";
        After = [ config.wayland.systemd.target ];
        PartOf = [ config.wayland.systemd.target ];
        # Rebuilds that change this script restart the service; settings.toml
        # edits do not need that (see above).
        X-Restart-Triggers = [ "${run}" ];
      };
      Service = {
        ExecStart = "${run}";
        Restart = "always";
        RestartSec = "10";
      };
    };

  # No longer wired to lock_cmd/before_sleep_cmd/$mainMod+L -- those all
  # point at the Quickshell lock screen now. Left enabled as an independent
  # manual fallback (`hyprlock` still works standalone); revisit removing
  # once Quickshell's lock has been the daily driver for a while.
  #
  # Requires security.pam.services.hyprlock's fprintAuth = false in
  # configuration.nix: hyprlock has two independent auth backends (Pam and
  # Fingerprint, `auth.fingerprint.enabled` below), each unlocking on its
  # own success.
  programs.hyprlock = {
    enable = true;
    settings = {
      auth = {
        pam.enabled = true;
        fingerprint.enabled = true;
      };

      background.color = "rgba(${hypridle.background}ee)";
      "input-field" = {
        outer_color = "rgb(${hypridle.outer})";
        inner_color = "rgba(${hypridle.inner}cc)";
        font_color = "rgb(${hypridle.font})";
      };

      # Same wordmark asset as the Plymouth boot splash. Position is a
      # starting guess, adjust to taste.
      image = [
        {
          path = "${../assets/plymouth-theme/logo.png}";
          size = 300;
          border_size = 0;
          rounding = 0;
          halign = "center";
          valign = "center";
          position = "0, 200";
        }
      ];
    };
  };
}
