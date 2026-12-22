# Boot path for Fortnite's anti-cheat (EAC Linux v2), which accepts only a
# distro-signed kernel. eacnix runs Fedora's signed kernel on the whole
# system (eacnix.mode = "system") and registers a "NixOS EAC" firmware
# entry for it. Needs Secure Boot ON; the plain systemd-boot entry is
# unsigned and won't boot under it.
# Root-level boot code from a small project, pinned by commit in flake.nix
# -- read the diff before bumping.
{ inputs, pkgs, lib, ... }:

let
  # Runs Epic's Linux launcher AppImage, kept in ~/.local/share/epic-launcher
  # (download a new one into ~/Downloads and the next run moves it there).
  # privateTmp = false: Easy Anti-Cheat unpacks its installer into /tmp and
  # runs it through systemd-run, outside the sandbox (else error 203).
  steamRun = (pkgs.steam.override { privateTmp = false; }).run;
  epic-games = pkgs.writeShellApplication {
    name = "epic-games";
    runtimeInputs = [ pkgs.appimage-run steamRun ];
    text = ''
      shopt -s nullglob
      # Wine reads a drive's free space from its root, and Z: is "/", the
      # small luks-root, so installers show ~100 GB. Give each Epic prefix a D:
      # that is ~/Games (on luks-home) to install games to instead.
      mkdir -p "$HOME/Games"
      for dos in "$HOME"/.local/share/com.epicgames.eglv2/compat/compatdata/*/pfx/dosdevices; do
        if [ ! -e "$dos/d:" ] && [ ! -L "$dos/d:" ]; then ln -s "$HOME/Games" "$dos/d:"; fi
      done
      base=$HOME/.local/share/epic-launcher
      image=$base/EpicGamesLauncher.AppImage
      mkdir -p "$base"
      # An AppImage freshly downloaded into ~/Downloads replaces the kept one.
      downloaded=("$HOME"/Downloads/EpicGamesLauncher*.AppImage)
      if [ ''${#downloaded[@]} -gt 0 ]; then mv -f "''${downloaded[-1]}" "$image"; fi
      if [ ! -f "$image" ]; then
        echo "Download Epic's Linux launcher AppImage into ~/Downloads, then run epic-games again." >&2
        exit 1
      fi
      # Unpacked at a fixed path, so the shortcuts Epic writes keep pointing at it.
      stamp=$(stat -c '%s-%Y' "$image")
      if [ "$(cat "$base/app.stamp" 2>/dev/null)" != "$stamp" ]; then
        rm -rf "$base/app.new"
        appimage-run -x "$base/app.new" "$image"
        rm -rf "$base/app"
        mv "$base/app.new" "$base/app"
        echo "$stamp" > "$base/app.stamp"
        install -Dm644 "$base/app/epic-games-launcher.png" \
          "$HOME/.local/share/icons/hicolor/256x256/apps/epic-games-launcher.png"
      fi
      dir=$base/app
      export LD_LIBRARY_PATH=${
        pkgs.lib.makeLibraryPath (with pkgs; [ libgpg-error libgcrypt e2fsprogs gmp ])
      }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
      exec steam-run "$dir/AppRun" "$@"
    '';
  };

  # Epic writes a shortcut per installed game into ~/Desktop, pointing at its own
  # binary, which only works through steam-run. Re-publish each one as an app-list
  # entry that starts the game through epic-games, and drop entries whose
  # shortcut is gone (game uninstalled).
  epicSync = pkgs.writeShellApplication {
    name = "epic-sync-shortcuts";
    runtimeInputs = [ pkgs.coreutils pkgs.gnused pkgs.gnugrep ];
    text = ''
      shopt -s nullglob
      apps=$HOME/.local/share/applications
      mkdir -p "$apps"
      keep=()
      for f in "$HOME"/Desktop/*.desktop; do
        link=$(sed -n 's/^X-Epic-Games-Launcher-Link=//p' "$f" | head -n 1)
        [ -n "$link" ] || continue
        name=$(sed -n 's/^Name=//p' "$f" | head -n 1)
        icon=$(sed -n 's/^Icon=//p' "$f" | head -n 1)
        id=''${link#*apps/}; id=''${id%%\?*}; id=''${id##*:}
        out=$apps/epic-games-$id.desktop
        # A link is an entry declared in Nix (apps/desktop-entries.nix).
        if [ -L "$out" ]; then keep+=("$out"); continue; fi
        printf '%s\n' '[Desktop Entry]' 'Type=Application' "Name=$name" \
          "Exec=${epic-games}/bin/epic-games \"$link\"" "Icon=$icon" 'Terminal=false' \
          'Categories=Game;' 'X-Coel-Epic-Shortcut=true' > "$out.tmp"
        mv "$out.tmp" "$out"
        keep+=("$out")
      done
      for f in "$apps"/epic-games-*.desktop; do
        grep -q '^X-Coel-Epic-Shortcut=true' "$f" || continue
        found=0
        for k in "''${keep[@]}"; do
          if [ "$k" = "$f" ]; then found=1; fi
        done
        if [ $found = 0 ]; then rm -f "$f"; fi
      done
    '';
  };
in
{
  environment.systemPackages = [
    epic-games
    (pkgs.makeDesktopItem {
      name = "epic-games-launcher";
      desktopName = "Epic Games Launcher";
      exec = "${epic-games}/bin/epic-games %u";
      icon = "epic-games-launcher"; # copied out of the AppImage by epic-games
      categories = [ "Game" ];
      mimeTypes = [ "x-scheme-handler/com.epicgames.launcher" ];
      startupWMClass = "EpicGamesLauncher";
    })
  ];

  systemd.user.services.epic-sync-shortcuts = {
    description = "List Epic Games shortcuts in the app launcher";
    wantedBy = [ "default.target" ];
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe epicSync;
    };
  };
  systemd.user.paths.epic-sync-shortcuts = {
    wantedBy = [ "default.target" ];
    unitConfig.StartLimitIntervalSec = 0;
    pathConfig.PathChanged = "%h/Desktop";
  };

  # Epic's installer writes its anti-cheat service here. / is a tmpfs, so the
  # service is gone after a reboot and the game has to install it again.
  systemd.tmpfiles.rules = [
    "d /usr/local/bin 0755 root root -"
    "d /usr/lib/systemd/system/sockets.target.d 0755 root root -"
  ];
  # The service is a foreign binary that needs libsystemd (through nix-ld).
  programs.nix-ld.libraries = [ pkgs.systemd ];

  imports = [ inputs.eacnix.nixosModules.default ];

  # Easy Anti-Cheat reads the command line itself: eacnix's sysctl.d setting
  # for kexec isn't enough ("requires ... set to 1 at boot"). sig_enforce is
  # what other working setups pass as well; lockdown already enforces it.
  boot.kernelParams = [
    "sysctl.kernel.kexec_load_disabled=1"
    "module.sig_enforce=1"
  ];

  eacnix = {
    enable = true;
    vendor = "fedora"; # signed by Microsoft's keys, nothing to enroll
    # Fedora's signed kernel runs all the time instead of only in an "eac"
    # specialisation: one compliant boot entry, no eac-reboot needed. Costs
    # locally-built (unsigned) kernel modules system-wide -- here, APFS
    # mounting (modules/filesystems.nix); apfsprogs/apfs-fuse still install,
    # they just have no module to back them. Set this back to
    # "specialisation" to get APFS back, at the cost of needing eac-reboot
    # to reach the EAC-compliant kernel.
    mode = "system";
    boot = {
      # The firmware boot menu (F12) only lists entries in BootOrder.
      # Appended, never reordered -- BootOrder already lists "NixOS EAC"
      # ahead of the plain systemd-boot entry on this machine.
      addToBootOrder = true;
      # No grub menu delay: this is the only boot path taken now.
      timeout = 0;
    };
  };
}
