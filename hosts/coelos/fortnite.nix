# Experimental: a second boot path for Fortnite's anti-cheat (EAC Linux v2),
# which accepts only a distro-signed kernel. eacnix adds an "eac" specialisation
# on Fedora's kernel and a "NixOS EAC" firmware entry (Fedora's shim and grub).
# It needs Secure Boot ON; the normal entry is unsigned and needs it OFF.
# This is root-level boot code from a small project: pinned by commit in
# flake.nix, so read the diff before bumping.
{ inputs, pkgs, ... }:

let
  # Runs Epic's Linux launcher AppImage, downloaded by hand into ~/Downloads.
  # privateTmp = false: Easy Anti-Cheat unpacks its installer into /tmp and
  # runs it through systemd-run, outside the sandbox (else error 203).
  steamRun = (pkgs.steam.override { privateTmp = false; }).run;
  epic-games = pkgs.writeShellApplication {
    name = "epic-games";
    runtimeInputs = [ pkgs.appimage-run steamRun ];
    text = ''
      shopt -s nullglob
      images=("$HOME"/Downloads/EpicGamesLauncher*.AppImage)
      if [ ''${#images[@]} -eq 0 ]; then
        echo "No EpicGamesLauncher*.AppImage in ~/Downloads." >&2
        exit 1
      fi
      image=''${images[-1]}
      sum=$(sha256sum "$image")
      dir=$HOME/.cache/epic-launcher/''${sum%% *}
      mkdir -p "''${dir%/*}" # appimage-run creates only the last level
      [ -x "$dir/AppRun" ] || appimage-run -x "$dir" "$image"
      export LD_LIBRARY_PATH=${
        pkgs.lib.makeLibraryPath (with pkgs; [ libgpg-error libgcrypt e2fsprogs gmp ])
      }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
      exec steam-run "$dir/AppRun" "$@"
    '';
  };
in
{
  environment.systemPackages = [ epic-games ];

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
  specialisation.eac.configuration.boot.kernelParams = [
    "sysctl.kernel.kexec_load_disabled=1"
    "module.sig_enforce=1"
  ];

  eacnix = {
    enable = true;
    vendor = "fedora"; # signed by Microsoft's keys, nothing to enroll
    # The firmware boot menu (F12) only lists entries in BootOrder. Appended
    # last, so systemd-boot stays the default.
    boot.addToBootOrder = true;
  };
}
