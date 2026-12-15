{
  pkgs,
  lib,
  config,
  ...
}:

let
  shared = import ./theme/default.nix;
  inherit (shared) hyprland;

  # F4 and the login autostart below both go through this (home/quickshell-restart.nix),
  # so the pidfile always exists.
  restartQuickshell = import ./quickshell-restart.nix { inherit pkgs; };

  # Restarts the panel when NetworkManager restarts (scripts/coel-netwatch.sh
  # says why). Hyprland spawns the restart, so the new panel belongs to the
  # compositor like the first one, not to this service.
  netWatch = pkgs.writeShellScript "coel-netwatch" ''
    ${pkgs.glib.bin}/bin/gdbus monitor --system --dest org.freedesktop.NetworkManager \
      --object-path /org/freedesktop/NetworkManager |
      ${pkgs.bash}/bin/bash ${../scripts/coel-netwatch.sh} \
        hyprctl dispatch 'hl.dsp.exec_cmd("${restartQuickshell}/bin/coel-restart-quickshell")'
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
  home.packages = [
    pkgs.xdg-desktop-portal-gtk
    restartQuickshell
  ];

  # The workspace grid logic that hyprland.lua requires (a plain module, with unit
  # tests in tests/hyprland/grid_test.lua). Lives next to hyprland.lua.
  xdg.configFile."hypr/grid.lua".source = ./hyprland/grid.lua;

  # Loader for the runtime-editable settings.toml (repo root); see
  # home/settings.nix for the matching `coel-settings` CLI.
  xdg.configFile."hypr/settings.lua".source = ./hyprland/settings.lua;

  # The active theme's colors only (home/theme/layers/hyprland.nix) -- kept
  # separate from hyprland.lua itself so coel-theme-switch only ever
  # replaces this one small file, never the real config (see looks.lua's
  # own comment for why that matters).
  # force: coel-theme-switch overwrites this at runtime, which would
  # otherwise break the next rebuild ("existing file is in the way").
  xdg.configFile."hypr/looks.lua" = {
    force = true;
    text = lib.replaceStrings
      [ "@blue@" "@yellow@" "@overlay1@" "@base@" "@surface2@" ]
      [ hyprland.blue hyprland.yellow hyprland.overlay1 hyprland.base hyprland.surface2 ]
      (builtins.readFile ./hyprland/looks.lua);
  };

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
        ]
        [
          "${pkgs.quickshell}"
          "${pkgs.systemd}"
          "${config.home.profileDirectory}"
          "${restartQuickshell}/bin/coel-restart-quickshell"
        ]
        (builtins.readFile ./hyprland/hyprland.lua);
  };
}
