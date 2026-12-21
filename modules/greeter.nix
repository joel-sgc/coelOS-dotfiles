{ config, lib, pkgs, ... }:

let
  cfg = config.services.qs-greeter;
  inherit (import ../home/theme/default.nix) activeName availableNames;
  paletteDir = ../home/theme/palettes;

  quickshellSrc = ../home/quickshell;
  phosphorFont = import ../home/quickshell-phosphor-font.nix { inherit pkgs; };

  # Normal (human) accounts only; the greeter never reads /etc/passwd or any
  # home directory directly.
  usersJson = pkgs.writeText "qs-greeter-users.json" (builtins.toJSON (
    lib.sort (a: b: (if a.passwordless then 1 else 0) < (if b.passwordless then 1 else 0) || (a.passwordless == b.passwordless && a.name < b.name)) (lib.mapAttrsToList (name: u: {
      inherit name;
      displayName = if (u.description or "") != "" then u.description else name;
      # An empty password (the guest): the login screen lets Enter through.
      passwordless = (u.hashedPassword or null) == "";
    }) (lib.filterAttrs (_: u: u.isNormalUser) config.users.users))
  ));

  # Discovered from the real wayland-sessions/*.desktop files NixOS installs,
  # so entries always match what's actually configured.
  sessionsJson = pkgs.runCommand "qs-greeter-sessions.json"
    { nativeBuildInputs = [ pkgs.jq ]; } ''
      dir=${config.services.displayManager.sessionData.desktops}/share/wayland-sessions
      for f in "$dir"/*.desktop; do
        [ -e "$f" ] || continue
        id=$(basename "$f" .desktop)
        name=$(grep -m1 '^Name=' "$f" | cut -d= -f2-)
        exec=$(grep -m1 '^Exec=' "$f" | cut -d= -f2- | sed -E 's/ ?%[a-zA-Z]//g')
        # The real DesktopNames= value, not our own filename-derived id.
        desktopNames=$(grep -m1 '^DesktopNames=' "$f" | cut -d= -f2-)
        jq -n --arg id "$id" --arg n "$name" --arg e "$exec" --arg d "$desktopNames" \
          '{id:$id, name:$n, exec:$e, desktopNames:$d}'
      done | jq -s . > $out
    '';

  # One full greeter bundle (config tree + cage backdrop) per available
  # theme, pregenerated on every rebuild so a runtime theme switch
  # (coel-theme-switch) only has to point the launcher at an already-built
  # path.
  greeterBundleFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
      palQml = pkgs.writeText "Pal.qml" (import ../home/theme/layers/pal-qml.nix { inherit theme; });
      # Recolored "COEL OS" wordmark (home/theme/wordmark.nix).
      wordmark = import ../home/theme/wordmark.nix { inherit pkgs; color = theme.primary; };

      # Self-contained in the Nix store: the greeter runs as an unprivileged
      # `greeter` user with no access to the real user's home, so it can't
      # share the lock screen's live repo path the way lock-real-shell.qml
      # does. Copies the lock screen's own source so greeter and lock stay
      # visually identical (Greeter.qml's `import "../lock"`).
      config = pkgs.runCommand "qs-greeter-config-${name}" { } ''
        mkdir -p $out/sysPanel $out/assets $out/widgets
        cp -r ${quickshellSrc}/greeter $out/greeter
        cp -r ${quickshellSrc}/lock $out/lock
        cp ${quickshellSrc}/sysPanel/Phosphor.js $out/sysPanel/Phosphor.js
        cp ${wordmark} $out/assets/coelos-wordmark.png
        cp ${quickshellSrc}/greeter-shell.qml $out/shell.qml
        # Only Pal is referenced via `import "../widgets"` from lock/greeter.
        cp ${palQml} $out/widgets/Pal.qml
        echo 'singleton Pal 1.0 Pal.qml' > $out/widgets/qmldir
        # Globals.eyeCandyOff is reached via root-relative `import "../.."`;
        # without it at $out's root the whole greeter UI fails to load. Not
        # a copy of home/quickshell/qmldir -- that lists components this
        # derivation doesn't carry.
        cp ${quickshellSrc}/Globals.qml $out/Globals.qml
        echo 'singleton Globals 1.0 Globals.qml' > $out/qmldir
      '';

      # Backdrop shown from cage's first frame so the boot splash handoff is
      # invisible -- same logo Plymouth draws, as raw premultiplied BGRA8888
      # pixels, flattened onto the theme backdrop.
      #
      # ../assets/plymouth-theme/logo.png is the committed source and is
      # always One Dark blue; only modules/boot-splash.nix's own derivation
      # recolors it for Plymouth. Confirmed live that flattening it
      # unrecolored here left the logo blue regardless of theme, so it's
      # recolored here too with the same technique before flattening.
      recoloredLogo = pkgs.runCommand "coel-cage-logo-${name}.png" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
        magick ${../assets/plymouth-theme/logo.png} -alpha extract alpha.png
        magick -size "$(identify -format '%wx%h' ${../assets/plymouth-theme/logo.png})" xc:"${theme.primary}" solid.png
        magick solid.png alpha.png -alpha off -compose CopyOpacity -composite $out
      '';
      cageSplash = pkgs.runCommand "coel-cage-splash-${name}.bgra" { nativeBuildInputs = [ pkgs.imagemagick ]; } ''
        magick ${recoloredLogo} -background '${theme.base}' -flatten -depth 8 BGRA:$out
      '';
    in
    { inherit config cageSplash; };

  greeterBundles = lib.genAttrs availableNames greeterBundleFor;
  activeBundle = greeterBundles.${activeName};

  # Every theme's bundle, keyed by name -- writeText auto-registers the
  # store-path references in its text, so every bundle stays built and
  # GC-protected as long as this manifest is part of the closure (same
  # trick as home/theme-cache.nix's manifest). Read at runtime by
  # greeterLauncher via /var/lib/qs-greeter/active-theme.
  greeterManifest = pkgs.writeText "qs-greeter-configs.json" (
    builtins.toJSON (
      lib.mapAttrs (_: b: {
        config = "${b.config}";
        cageSplash = "${b.cageSplash}";
      }) greeterBundles
    )
  );

  cage = pkgs.cage.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ../patches/cage-coel-backdrop.patch ];
  });

  greeterLauncher = pkgs.writeShellScript "qs-greeter" ''
    export XKB_DEFAULT_LAYOUT=${config.services.xserver.xkb.layout}
    export QT_QPA_PLATFORM=wayland
    export XDG_CACHE_HOME=/var/lib/qs-greeter/cache
    # cage's stdout/stderr (-d, kept for troubleshooting) flashes console
    # text at startup since nothing is compositing yet -- routed to a log.
    exec >/tmp/qs-greeter-cage.log 2>&1
    # Force logind, not seatd: libseat tries seatd first if /run/seatd.sock
    # exists, but on real hardware (not just the VM this was added for) that
    # leaves cage with zero real outputs.
    export LIBSEAT_BACKEND=logind
    # Software cursor only: with the hardware cursor plane, cage leaves a
    # ghost cursor sprite on screen after a VT switch (its CRTC disable fails
    # and nothing else clears it).
    export WLR_NO_HARDWARE_CURSORS=1

    # True only for this boot's very first launch, never a relaunch or a
    # `systemctl restart greetd` -- /run/qs-greeter/booted is tmpfs so it
    # survives restarts within a boot but resets on a real reboot. Drives
    # the cage splash backdrop and Greeter.qml's Plymouth-continuity intro,
    # which should only ever play once per boot.
    if [ -e /run/qs-greeter/booted ]; then
      coel_greeter_boot=0
    else
      coel_greeter_boot=1
      touch /run/qs-greeter/booted
    fi

    # VT1's greeter is one persistent process, never relaunched per login
    # attempt, so a runtime theme switch has no "next launch" to be picked
    # up by -- this loop kills and relaunches cage+quickshell in place.
    while true; do
      # /var/lib (persistent), not /run: a /run-backed pointer would reset
      # on every reboot to the last-*rebuilt* theme instead of switched.
      # Falls back to activeBundle if empty or unknown.
      coel_greeter_config=${activeBundle.config}
      coel_greeter_splash=${activeBundle.cageSplash}
      coel_greeter_want=$(cat /var/lib/qs-greeter/active-theme 2>/dev/null || true)
      if [ -n "$coel_greeter_want" ]; then
        coel_greeter_picked=$(${pkgs.jq}/bin/jq -r --arg n "$coel_greeter_want" \
          '.[$n].config // empty' /etc/qs-greeter/configs.json 2>/dev/null || true)
        coel_greeter_picked_splash=$(${pkgs.jq}/bin/jq -r --arg n "$coel_greeter_want" \
          '.[$n].cageSplash // empty' /etc/qs-greeter/configs.json 2>/dev/null || true)
        if [ -n "$coel_greeter_picked" ] && [ -n "$coel_greeter_picked_splash" ]; then
          coel_greeter_config=$coel_greeter_picked
          coel_greeter_splash=$coel_greeter_picked_splash
        fi
      fi
      # Leaving COEL_CAGE_SPLASH* unset is a deliberate no-op for cage's
      # patch (cage-coel-backdrop.patch's coel_splash_init), not an error.
      if [ "$coel_greeter_boot" = 1 ]; then
        export COEL_CAGE_SPLASH=$coel_greeter_splash COEL_CAGE_SPLASH_W=730 COEL_CAGE_SPLASH_H=160
      else
        unset COEL_CAGE_SPLASH COEL_CAGE_SPLASH_W COEL_CAGE_SPLASH_H
      fi
      export COEL_GREETER_BOOT=$coel_greeter_boot

      # Quickshell must not connect before cage advertises an output (logs
      # "There are no outputs" and shows nothing) -- poll for a wl_output
      # instead of a fixed sleep, giving up after 2s. This used to be most
      # of the black gap between the boot splash and the login screen.
      #
      # Plain extend (cage's default): "-m last" is NOT "use eDP-1", it's
      # "whichever output connected most recently", which picked the
      # external monitor on this laptop. cage 0.3.0 has no flag to target a
      # named output, so extend's bounding box is used, with Greeter.qml
      # positioning itself within eDP-1's sub-rectangle.
      #
      # Backgrounded, not exec'd: this loop needs control back once cage
      # exits, whether a deliberate kill below or a crash.
      ${cage}/bin/cage -s -d -- \
        ${pkgs.bash}/bin/bash -c "for i in \$(${pkgs.coreutils}/bin/seq 40); do ${pkgs.wayland-utils}/bin/wayland-info -i wl_output 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q \"interface: .wl_output\" && break; ${pkgs.coreutils}/bin/sleep 0.05; done; exec ${pkgs.quickshell}/bin/quickshell -p \"$coel_greeter_config\"" &
      coel_greeter_pid=$!
      # Only the very first launch (above) is ever the boot one.
      coel_greeter_boot=0

      # Poll for the theme pointer changing; a change kills this instance so
      # the loop picks up the new theme next pass. Only kill+relaunch while
      # VT1 is the active VT: cage needs logind to report the session active
      # to acquire DRM/seat, which fails if the real desktop's VT is active
      # instead (the normal case when switching themes while logged in) --
      # this poll just waits until VT1 is looked at again.
      while kill -0 "$coel_greeter_pid" 2>/dev/null; do
        sleep 1
        coel_greeter_cur=$(cat /var/lib/qs-greeter/active-theme 2>/dev/null || true)
        coel_greeter_vt=$(cat /sys/class/tty/tty0/active 2>/dev/null || true)
        if [ "$coel_greeter_cur" != "$coel_greeter_want" ] && [ "$coel_greeter_vt" = "tty1" ]; then
          kill "$coel_greeter_pid" 2>/dev/null || true
          break
        fi
      done
      wait "$coel_greeter_pid" 2>/dev/null || true
      # Keeps a genuine crash loop from spinning the CPU; costs nothing on
      # the deliberate-kill path.
      sleep 0.2
    done
  '';
in
{
  # No-op until services.qs-greeter.enable is explicitly set elsewhere --
  # too high-stakes a flip (it's the login manager) to risk on import alone.
  options.services.qs-greeter.enable = lib.mkEnableOption ''
    the Quickshell-based greetd login screen (home/quickshell/greeter/)
  '';

  config = lib.mkIf cfg.enable {
    services.greetd = {
      enable = true;
      # Leaves VT1's mode alone instead of forcing text mode, which would
      # repaint the console over the boot splash (modules/boot-splash.nix).
      package = pkgs.greetd.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ../patches/greetd-keep-vt-mode.patch ];
      });
      settings.default_session = {
        command = "${greeterLauncher}";
        user = "greeter";
      };
    };

    # greetd defaults to Type=idle, deferring start until other boot jobs
    # finish (capped at 5s) to avoid interleaved console output; cage has
    # nothing covering that gap, so it showed a plain black screen instead.
    # Session output is already redirected to a log, so the interleaving
    # concern doesn't apply here.
    systemd.services.greetd.serviceConfig.Type = lib.mkForce "simple";

    environment.etc."qs-greeter/users.json".source = usersJson;
    environment.etc."qs-greeter/sessions.json".source = sessionsJson;
    environment.etc."qs-greeter/configs.json".source = greeterManifest;

    # cage needs real seat access for input/DRM; without this libseat fails
    # outright and "Terminate Plymouth Boot Screen" hangs.
    services.seatd.enable = true;
    users.users.greeter.extraGroups = [ "seat" ];

    # /var/lib/qs-greeter: active-theme pointer, persistent + group-writable
    # so no root/rebuild is needed to update it. /run/qs-greeter: "booted"
    # above, tmpfs on purpose.
    systemd.tmpfiles.rules = [
      "d /var/lib/qs-greeter 0775 greeter greeter -"
      "d /run/qs-greeter 0775 greeter greeter -"
    ];

    # The greeter user has no ~/.local/share/fonts -- these must be
    # system-wide for it to render at all.
    fonts.packages = [ pkgs.jetbrains-mono phosphorFont ];

    security.pam.services.greetd.enableGnomeKeyring = true;

    # Password FIRST, then fingerprint as a second required factor. fprintd
    # used to be `sufficient` and first, so a good scan ended auth before
    # pam_unix ever saw the password, leaving pam_gnome_keyring without it
    # and the login keyring locked on every fingerprint login. Now pam_unix
    # takes the password first, gnome_keyring uses it, fprintd must also
    # pass, then a final pam_unix actually verifies the password.
    #
    # Control value: success/unavailable fall through, anything else marks
    # the stack failed without being skipped by the later `sufficient`
    # pam_unix. authinfo_unavail=ignore lets an account with no enrolled
    # finger still log in with just its password.
    security.pam.services.greetd.rules.auth.fprintd = {
      order = config.security.pam.services.greetd.rules.auth.gnome_keyring.order + 10;
      control = lib.mkForce "[success=ok authinfo_unavail=ignore default=bad]";
    };
  };
}
