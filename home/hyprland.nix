{
  pkgs,
  lib,
  config,
  ...
}:

let
  theme = import ./theme/onedark.nix;
  strip = lib.removePrefix "#";

  # Restarts the panel (F4, and the login autostart below -- both go through
  # this script so the pidfile always exists). Kills the previous instance by
  # PID, not by command line: Quickshell rewrites its own argv after startup
  # (confirmed live -- a running instance's /proc/<pid>/cmdline no longer
  # carries the `-c <path>` it was launched with), so a `pkill -f` pattern
  # stops matching once the panel's been up for a bit, silently leaving the
  # old instance running and starting a second one next to it. Two instances
  # fight over the one Polkit.qml AuthenticationAgent a session may register
  # (Quickshell.Services.Polkit allows only one); when either dies, polkit is
  # left with no live agent and every pkexec call -- coel-job's rebuild/purge
  # included -- fails instantly with "not authorized", no prompt. `exec`
  # keeps the PID the pidfile just recorded, so this is accurate even though
  # argv isn't.
  restartQuickshell = pkgs.writeShellScript "restart-quickshell" ''
    pidfile="$XDG_RUNTIME_DIR/coel-quickshell.pid"
    if old=$(cat "$pidfile" 2>/dev/null) && [ -n "$old" ]; then
      kill "$old" 2>/dev/null
      for _ in $(seq 1 20); do
        kill -0 "$old" 2>/dev/null || break
        sleep 0.1
      done
      kill -9 "$old" 2>/dev/null
    fi
    echo $$ > "$pidfile"
    QML_DISABLE_DISK_CACHE=1 exec ${pkgs.quickshell}/bin/quickshell -c ~/.nixos/home/quickshell
  '';

  # Restarts the panel when NetworkManager restarts (scripts/coel-netwatch.sh
  # says why). Hyprland spawns the restart, so the new panel belongs to the
  # compositor like the first one, not to this service.
  netWatch = pkgs.writeShellScript "coel-netwatch" ''
    ${pkgs.glib.bin}/bin/gdbus monitor --system --dest org.freedesktop.NetworkManager \
      --object-path /org/freedesktop/NetworkManager |
      ${pkgs.bash}/bin/bash ${../scripts/coel-netwatch.sh} \
        hyprctl dispatch 'hl.dsp.exec_cmd("${restartQuickshell}")'
  '';
in
{
  # Scope every Wayland user service (hypridle, swayosd, cliphist, ...)
  # to Hyprland's own session target instead of the generic
  # graphical-session.target. See home/hypridle.nix, home/swayosd.nix,
  # home/wallpaper.nix, home/clipboard.nix.
  wayland.systemd.target = "hyprland-session.target";

  # Home Manager only creates this when wayland.windowManager.hyprland.
  # systemd.enable is true, which UWSM replaces. Same definition, started
  # by exec-once below.
  systemd.user.targets.hyprland-session.Unit = {
    Description = "Hyprland compositor session";
    BindsTo = [ "graphical-session.target" ];
    Wants = [ "graphical-session-pre.target" ];
    After = [ "graphical-session-pre.target" ];
  };

  systemd.user.services.coel-netwatch = {
    Unit = {
      Description = "Restart the panel when NetworkManager restarts";
      PartOf = [ "hyprland-session.target" ];
      After = [ "hyprland-session.target" ];
    };
    Service = {
      # hyprctl comes from the system's Hyprland.
      Environment = [ "PATH=/run/current-system/sw/bin" ];
      ExecStart = "${netWatch}";
      Restart = "always";
      RestartSec = 5;
    };
    Install.WantedBy = [ "hyprland-session.target" ];
  };

  # Hyprland-only env for systemd-started services (portals etc.), which
  # never see Hyprland's own `env =` lines. env-hyprland is sourced by
  # UWSM for Hyprland sessions.
  xdg.configFile."uwsm/env-hyprland".text = ''
    export NIXOS_OZONE_WL=1
    export MOZ_ENABLE_WAYLAND=1
    export QT_QPA_PLATFORMTHEME=qt6ct
    export QT_PLUGIN_PATH=${config.home.profileDirectory}/lib/qt-6/plugins
  '';

  # Mirrors configuration.nix's system-level xdg.portal.config in
  # home-manager's own separate option namespace (~/.config/xdg-desktop-portal/),
  # since the Hyprland module only wires this up itself when `package != null`,
  # and that's set to null below.
  xdg.portal.config = {
    hyprland = {
      default = [
        "hyprland"
        "gtk"
      ];
      "org.freedesktop.impl.portal.FileChooser" = [
        "coel"
        "gtk"
      ];
    };
    common.default = [ "gtk" ];
  };

  # The user-profile portal service looks in this per-user profile's dir,
  # not the system one configuration.nix's xdg.portal.extraPortals
  # populates -- without gtk's package in home.packages too, its .portal
  # file never reaches here, so "gtk" in the `default` list above would be
  # a no-op. (xdg-desktop-portal-hyprland needs no such entry -- the
  # Hyprland module adds it on its own.)
  home.packages = [ pkgs.xdg-desktop-portal-gtk ];

  # The workspace grid logic that hyprland.lua requires (a plain module, with unit
  # tests in tests/hyprland/grid_test.lua). Lives next to hyprland.lua.
  xdg.configFile."hypr/grid.lua".source = ./hyprland/grid.lua;

  # Loader for the runtime-editable settings.toml (repo root); see
  # home/settings.nix for the matching `coel-settings` CLI.
  xdg.configFile."hypr/settings.lua".source = ./hyprland/settings.lua;

  # Start every rebuild with an empty compiled-QML cache, so a stale compile can
  # never survive an edit; the first login after a rebuild recompiles once, the
  # ones after it start from the cache.
  home.activation.clearQuickshellQmlCache = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    rm -rf "$HOME/.cache/quickshell/qmlcache"
  '';

  wayland.windowManager.hyprland = {
    enable = true;
    # Use the Hyprland package/session registered by programs.hyprland.enable
    # in configuration.nix instead of installing a second copy here.
    package = null;

    # The whole config is Lua (home/hyprland/hyprland.lua): Hyprland reads
    # ~/.config/hypr/hyprland.lua instead of a hyprland.conf. Lua is what lets the
    # workspace grid (rows that remember their column, vertical/sideways slide)
    # live inside Hyprland instead of in an external script. The placeholders in
    # the file are filled in here.
    configType = "lua";

    # UWSM owns the systemd session (env import, graphical-session.target,
    # XDG autostart via wayland-session-xdg-autostart@.target). Home
    # Manager's own integration would double-start all of that.
    systemd.enable = false;

    extraConfig =
      lib.replaceStrings
        [
          "@quickshell@"
          "@systemd@"
          "@profileDir@"
          "@restartQuickshell@"
          "@blue@"
          "@yellow@"
          "@comment@"
        ]
        [
          "${pkgs.quickshell}"
          "${pkgs.systemd}"
          "${config.home.profileDirectory}"
          "${restartQuickshell}"
          (strip theme.blue)
          (strip theme.yellow)
          (strip theme.comment)
        ]
        (builtins.readFile ./hyprland/hyprland.lua);
  };
}
