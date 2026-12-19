# Boots the REAL desktop (home.nix: real Hyprland, real Quickshell panel,
# real widgets/border/wallpaper) in a VM for one theme, auto-logged-in
# (straight into Hyprland via greetd, no qs-greeter/session-hub -- this
# isn't testing login, just needs the panel up), and grabs one frame via
# QEMU's own screendump once it's settled.
#
# Called with a repo tree whose settings.toml already has the theme we
# want (scripts/coel-generate-theme-screenshots.py makes one such copy per
# theme, never the real repo's own settings.toml), and the real home.nix
# imported from that same copy, so every asset (theme bundle, wallpaper
# symlink, Pal.qml) is built fresh for exactly that theme -- same as a
# real rebuild would.
{
  pkgs,
  inputs,
  repoTree,
  host,
}:

{
  name = "theme-screenshot";

  nodes.machine =
    { ... }:
    {
      imports = [ inputs.home-manager.nixosModules.home-manager ];

      # Same software-rendering posture as boot-seam-test.nix -- no GPU in
      # the VM, Hyprland and Quickshell render in software here.
      boot.kernelParams = [ "quiet" ];
      boot.initrd.kernelModules = [ "bochs" ];
      boot.initrd.systemd.enable = true;
      virtualisation.qemu.options = [ "-vga std" ];
      virtualisation.memorySize = 4096;
      virtualisation.cores = 2;
      virtualisation.resolution = { x = 2256; y = 1504; };

      users.users.${host.user.name} = {
        isNormalUser = true;
        password = "secret";
        uid = host.user.uid;
        extraGroups = [ "seat" ];
      };

      services.seatd.enable = true;

      # Same Hyprland the real system actually runs -- configuration.nix's
      # own grid-swipe patch, launched through UWSM the same way
      # (programs.hyprland.withUWSM). A bare, unpatched Hyprland binary
      # doesn't understand this repo's own config keys at all (confirmed
      # live: a screen full of "unknown config key
      # gestures.workspace_swipe_grid_*" toasts, panel never painting).
      programs.hyprland = {
        enable = true;
        withUWSM = true;
        package = pkgs.hyprland.overrideAttrs (o: {
          patches = (o.patches or [ ]) ++ [ ../../patches/hyprland-grid-swipe.patch ];
        });
      };

      # Straight into real Hyprland, no login screen -- this isn't testing
      # the login flow, just needs the real panel up.
      services.greetd = {
        enable = true;
        settings.default_session = {
          command = "${pkgs.uwsm}/bin/uwsm start -- Hyprland";
          user = host.user.name;
        };
      };
      systemd.services.greetd.environment = {
        WLR_RENDERER = "pixman";
        QT_QUICK_BACKEND = "software";
        WLR_NO_HARDWARE_CURSORS = "1";
      };

      environment.pathsToLink = [ "/share/applications" "/share/xdg-desktop-portal" ];
      programs.dconf.enable = true; # home.nix's gtk-theme.nix writes dconf.settings

      # Several home-manager activation scripts (home/quickshell.nix's own
      # syncLiveQuickshellPal, coel-theme-switch) write straight into
      # ~/.nixos, assuming it's the real checkout (true on the real
      # machine, not automatically true in a throwaway VM) -- seed it from
      # repoTree before home-manager's own activation runs. A plain copy,
      # not tmpfiles' "C" type: that preserves the store's read-only
      # permissions, which would break every later write into it.
      system.activationScripts.coelHomeCheckout = {
        deps = [ "users" ];
        text = ''
          if [ ! -e /home/${host.user.name}/.nixos ]; then
            mkdir -p /home/${host.user.name}
            cp -r ${repoTree} /home/${host.user.name}/.nixos
            chmod -R u+w /home/${host.user.name}/.nixos
            chown -R ${host.user.name}:users /home/${host.user.name}/.nixos
          fi
        '';
      };

      home-manager.useGlobalPkgs = true;
      home-manager.useUserPackages = true;
      home-manager.users.${host.user.name} = import (repoTree + "/home.nix");
      home-manager.extraSpecialArgs = {
        inherit host inputs;
        pkgs-pinned = pkgs;
      };
    };

  testScript = ''
    import os
    import subprocess

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("greetd.service")
    # Hyprland + Quickshell's own startup (QML compile, wallpaper pick,
    # panel first paint) -- wait for the panel process itself rather than
    # guess a fixed delay.
    try:
        machine.wait_until_succeeds("pgrep -u ${toString host.user.uid} -f quickshell", timeout=120)
    except Exception:
        print("=== ps aux ===")
        print(machine.execute("ps aux")[1])
        print("=== Hyprland log ===")
        print(machine.execute("cat /home/${host.user.name}/.local/share/hyprland/hyprland*.log 2>&1 | tail -100")[1])
        print("=== journalctl --user (alice) ===")
        print(machine.execute(
            "XDG_RUNTIME_DIR=/run/user/${toString host.user.uid} "
            "journalctl --user-unit= -M alice@ --no-pager 2>&1 | tail -100"
        )[1])
        print("=== runtime dir ===")
        print(machine.execute("find /run/user/${toString host.user.uid} -maxdepth 3 2>&1")[1])
        raise
    # QML compiles fresh on every launch (QML_DISABLE_DISK_CACHE=1,
    # coel-restart-quickshell) -- under pure software rendering in a VM
    # that's considerably slower than on real hardware, so the process
    # existing doesn't mean it's painted anything yet.
    machine.sleep(25)

    # screendump is a QEMU monitor command: it writes the file on the
    # *host* side (QEMU itself is a host process), not inside the guest --
    # machine.succeed would run in the guest and never see it.
    out_dir = os.environ.get("out", "/tmp")
    os.makedirs(out_dir, exist_ok=True)
    ppm = os.path.join(out_dir, "frame.ppm")
    machine.send_monitor_command(f"screendump {ppm}")
    subprocess.run(["${pkgs.imagemagick}/bin/magick", ppm, os.path.join(out_dir, "frame.png")], check=True)
  '';
}
