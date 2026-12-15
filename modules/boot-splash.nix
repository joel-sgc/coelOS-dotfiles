{ config, lib, pkgs, ... }:

# The boot splash (Plymouth, coelOS theme) and its handoff to the login screen.
# Kept apart from configuration.nix so tests/nixos/boot-seam-test.nix boots the
# same splash in a VM and checks that no black frame shows on the way to the
# greeter.
#
# No black between the splash and the login screen. Stock boot runs
# `plymouth quit` before the display manager, which wipes the splash and shows
# the blank console until cage and the greeter draw. Instead (as nixpkgs' GDM
# module does):
#   1. plymouth-quit doesn't run at boot; greetd starts while the splash is up.
#   2. greetd first runs `plymouth deactivate`: Plymouth stops drawing and lets
#      go of the display, its last frame staying on screen.
#   3. greetd doesn't reset VT1 to text mode (patches/greetd-keep-vt-mode.patch,
#      modules/greeter.nix), which would repaint the console over it.
#   4. cage's first frame replaces it: #282c34, not black
#      (patches/cage-coel-backdrop.patch), then the greeter draws.
#   5. Once the greeter is up (it touches /run/coel-hub/greeter-drawn),
#      coel-splash-handoff runs `plymouth quit --retain-splash`; Plymouth exits
#      without touching the screen. Plymouth must outlive cage's first frame:
#      if it exits while its framebuffer is still on screen, the kernel turns
#      the display off.
# If the greeter never reports in, the handoff gives up after 30 s with a plain
# `plymouth quit`, so a broken greeter shows a console rather than a frozen
# splash.
#
# Don't use `--retain-splash` with plymouth-quit at its stock place in boot:
# that left VT1 in graphics mode with no owner and the boot hung on a black
# screen (Nov 27 2026, back when the session hosts still switched VTs).
let
  plymouth = "${config.boot.plymouth.package}/bin/plymouth";

  # The boot splash itself is baked into the initrd image at build time --
  # there's no runtime-writable path *early boot* consults, so that half can
  # only ever be "correct as of the last rebuild", never instant-switched.
  # But Plymouth also runs on the already-booted, live system (the shutdown/
  # reboot-transition screen), reading /etc/plymouth -- and unlike early
  # boot, that side CAN be redirected to a runtime-writable path. So this
  # file builds two packages from the same recolored assets
  # (home/theme/plymouth-assets.nix): a self-contained one embedded in the
  # initrd (reboot-gated, as always), and a "live" one whose ImageDir/
  # ScriptFile point at livePlymouthDir below instead of into the store, so
  # coel-theme-switch (home/theme-cache.nix) can swap the live splash
  # without a rebuild.
  theme = (import ../home/theme/default.nix).theme;
  strip = lib.removePrefix "#";
  byte = hex: i: toString (lib.fromHexString (builtins.substring i 2 (strip hex)));
  baseR = byte theme.base 0;
  baseG = byte theme.base 2;
  baseB = byte theme.base 4;

  recoloredAssets = import ../home/theme/plymouth-assets.nix { inherit pkgs lib theme; };

  coelosInitrdTheme = pkgs.stdenv.mkDerivation {
    pname = "coelos-plymouth-theme";
    version = "1.0";
    src = ../assets/plymouth-theme;

    installPhase = ''
      mkdir -p $out/share/plymouth/themes/coelos
      cp coelos.plymouth $out/share/plymouth/themes/coelos/
      cp ${recoloredAssets}/* $out/share/plymouth/themes/coelos/
      cd $out/share/plymouth/themes/coelos
      chmod u+w coelos.plymouth

      sed -i "s@^ImageDir=.*@ImageDir=$out/share/plymouth/themes/coelos@" coelos.plymouth
      sed -i "s@^ScriptFile=.*@ScriptFile=$out/share/plymouth/themes/coelos/coelos.script@" coelos.plymouth
      sed -i "s@^ConsoleLogBackgroundColor=.*@ConsoleLogBackgroundColor=0x${strip theme.base}@" coelos.plymouth
    '';
  };

  # Group-writable by "greeter" (configuration.nix adds the human user to
  # it already, for the login screen's own runtime pointer) -- coel-theme-
  # switch needs neither a rebuild nor root to replace files here.
  livePlymouthDir = "/var/lib/coel-plymouth";

  coelosLiveTheme = pkgs.runCommand "coelos-plymouth-theme-live" { } ''
    mkdir -p $out/share/plymouth/themes/coelos
    cp ${../assets/plymouth-theme}/coelos.plymouth $out/share/plymouth/themes/coelos/
    cd $out/share/plymouth/themes/coelos
    chmod u+w coelos.plymouth

    sed -i "s@^ImageDir=.*@ImageDir=${livePlymouthDir}@" coelos.plymouth
    sed -i "s@^ScriptFile=.*@ScriptFile=${livePlymouthDir}/coelos.script@" coelos.plymouth
    sed -i "s@^ConsoleLogBackgroundColor=.*@ConsoleLogBackgroundColor=0x${strip theme.base}@" coelos.plymouth
  '';

  # Rebuilds nixpkgs' own plymouth.nix module's live /etc/plymouth/themes
  # merge (every stock theme from the Plymouth package itself, since
  # nothing but "coelos" is ever actually selected) with "coelos" replaced
  # by the live-redirected package above instead of the self-contained one
  # boot.plymouth.themePackages feeds the initrd with.
  liveThemesDir = pkgs.runCommand "plymouth-themes-live" { } ''
    mkdir -p $out
    for d in ${config.boot.plymouth.package}/share/plymouth/themes/*; do
      ln -s "$d" "$out/$(basename "$d")"
    done
    ln -sfn ${coelosLiveTheme}/share/plymouth/themes/coelos $out/coelos
  '';
in
{
  boot.plymouth = {
    enable = true;
    theme = "coelos";
    themePackages = [ coelosInitrdTheme ];
  };

  # Overrides plymouth.nix's own environment.etc."plymouth/themes" (built
  # from boot.plymouth.themePackages, i.e. the self-contained initrd
  # package) -- only this live, non-initrd side gets redirected.
  environment.etc."plymouth/themes".source = lib.mkForce liveThemesDir;

  systemd.tmpfiles.rules = [ "d ${livePlymouthDir} 0775 root greeter -" ];

  # Seeds livePlymouthDir with the active theme's assets on every rebuild
  # (so a plain switch, even one that never ran coel-theme-switch, is still
  # correct) -- runs as root like every system.activationScripts entry, so
  # no permission is needed beyond what the tmpfiles rule above already
  # grants coel-theme-switch for its own later writes here.
  system.activationScripts.coelPlymouthLive = ''
    mkdir -p ${livePlymouthDir}
    cp -f ${recoloredAssets}/* ${livePlymouthDir}/
  '';

  systemd.services.plymouth-quit.wantedBy = lib.mkForce [ ];

  # Drops greetd's stock wait for Plymouth to exit, which would now never end.
  services.greetd.greeterManagesPlymouth = true;
  systemd.services.greetd = {
    after = [ "plymouth-start.service" ];
    serviceConfig.ExecStartPre = [ "-${plymouth} deactivate" ];
    wants = [ "coel-splash-handoff.service" ];
    onFailure = [ "plymouth-quit.service" ];
  };

  systemd.services.coel-splash-handoff = {
    description = "Let Plymouth go once the login screen is up";
    after = [ "greetd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${plymouth} --ping || exit 0
      for _ in $(seq 300); do
        if [ -e /run/coel-hub/greeter-drawn ]; then
          exec ${plymouth} quit --retain-splash
        fi
        sleep 0.1
      done
      echo "the login screen never reported in; quitting the splash the plain way"
      exec ${plymouth} quit
    '';
  };
}
