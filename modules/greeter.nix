{ config, lib, pkgs, ... }:

let
  cfg = config.services.qs-greeter;
  inherit (import ../home/theme/default.nix) activeName availableNames;
  paletteDir = ../home/theme/palettes;

  quickshellSrc = ../home/quickshell;
  phosphorFont = import ../home/quickshell-phosphor-font.nix { inherit pkgs; };

  # Users shown in the greeter -- normal (human) accounts only. The
  # greeter never reads /etc/passwd or anyone's home directory itself,
  # matching the "declared in Nix, read-only at runtime" goal.
  usersJson = pkgs.writeText "qs-greeter-users.json" (builtins.toJSON (
    lib.sort (a: b: (if a.passwordless then 1 else 0) < (if b.passwordless then 1 else 0) || (a.passwordless == b.passwordless && a.name < b.name)) (lib.mapAttrsToList (name: u: {
      inherit name;
      displayName = if (u.description or "") != "" then u.description else name;
      # An empty password (the guest): the login screen lets Enter through.
      passwordless = (u.hashedPassword or null) == "";
    }) (lib.filterAttrs (_: u: u.isNormalUser) config.users.users))
  ));

  # Sessions discovered from the real wayland-sessions/*.desktop files NixOS
  # installs (config.services.displayManager.sessionData.desktops), so
  # the Hyprland entries always match what's actually configured rather
  # than being hand-maintained here.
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
  # theme, not just the active one -- pregenerated on every rebuild so a
  # later runtime theme switch (coel-theme-switch, still to come) only ever
  # has to point the launcher at an already-built path, no rebuild of its
  # own. Each bundle is otherwise exactly what the single active-theme
  # greeterConfig/cageSplash used to build, just parameterized by theme
  # instead of reading the one resolved by home/theme/default.nix.
  greeterBundleFor =
    name:
    let
      theme = import (paletteDir + "/${name}.nix");
      palQml = pkgs.writeText "Pal.qml" (import ../home/theme/layers/pal-qml.nix { inherit theme; });
      # The "COEL OS" wordmark (Greeter.qml, AuthCard.qml via "../lock"),
      # recolored for this theme (home/theme/wordmark.nix).
      wordmark = import ../home/theme/wordmark.nix { inherit pkgs; color = theme.primary; };

      # The complete greeter Quickshell config, self-contained in the Nix
      # store -- the greeter runs as an unprivileged `greeter` system user
      # with no access to the user's home, so it can't share the lock
      # screen's live repo path the way lock-real-shell.qml does. Copies
      # the lock screen's own component source (home/quickshell/lock/,
      # plus its Phosphor.js/wordmark deps) so the greeter and lock screen
      # stay visually identical, per Greeter.qml's `import "../lock"`.
      config = pkgs.runCommand "qs-greeter-config-${name}" { } ''
        mkdir -p $out/sysPanel $out/assets $out/widgets
        cp -r ${quickshellSrc}/greeter $out/greeter
        cp -r ${quickshellSrc}/lock $out/lock
        cp ${quickshellSrc}/sysPanel/Phosphor.js $out/sysPanel/Phosphor.js
        cp ${wordmark} $out/assets/coelos-wordmark.png
        cp ${quickshellSrc}/greeter-shell.qml $out/shell.qml
        # Every lock/*.qml and greeter/*.qml file reaches the palette through
        # `import "../widgets"` (or "../../widgets") -- only Pal is actually
        # referenced, so that's the only type this needs to carry.
        cp ${palQml} $out/widgets/Pal.qml
        echo 'singleton Pal 1.0 Pal.qml' > $out/widgets/qmldir
        # Globals.qml: lock/components/ (AuthCard.qml, MediaWidget.qml)
        # reads Globals.eyeCandyOff via the root-relative `import "../.."`
        # every file outside home/quickshell/ needs to reach that
        # singleton. Without it also present at $out's root, that import
        # resolves to nothing and the whole greeter UI fails to load.
        #
        # Not a straight copy of home/quickshell/qmldir: that one also lists
        # Border/Launcher/Notifications/Osd/Polkit/Widgets, none of which
        # exist in this derivation's $out (only greeter/, lock/, and the two
        # asset files above are copied) -- a qmldir entry pointing at a
        # missing file would just trade one load failure for another. This
        # greeter root only ever needs the one singleton.
        cp ${quickshellSrc}/Globals.qml $out/Globals.qml
        echo 'singleton Globals 1.0 Globals.qml' > $out/qmldir
      '';

      # A backdrop instead of black, shown from cage's very first frame, so
      # the boot splash goes straight to that colour (modules/boot-splash.nix),
      # with the splash's wordmark on it until the greeter maps; and no
      # default pointer (the greeter sets its own once the mouse moves).
      # The boot splash's wordmark as raw pixels for that cage (premultiplied
      # ARGB8888, i.e. BGRA bytes; flattened onto the backdrop so alpha is
      # 255). Same file Plymouth draws, centred the same way, so the handoff
      # is invisible.
      #
      # ../assets/plymouth-theme/logo.png is the raw committed source --
      # still One Dark blue (#61AFEF) here, since the only place that ever
      # recolored it was modules/boot-splash.nix's own separate derivation
      # (the real Plymouth theme package), never this one. Confirmed live:
      # the logo flattened straight from that file stayed blue on every
      # login/lock screen regardless of theme, while only the backdrop
      # behind it (theme.base, below) changed -- recolor it here too, same
      # alpha-extraction technique (home/theme/wordmark.nix, modules/
      # boot-splash.nix's recolor()), before flattening.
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
  # store-path references it finds in its own text, so as long as this
  # manifest stays part of the system closure every bundle it names is both
  # actually built on a rebuild and GC-protected, the same trick
  # home/theme-cache.nix's manifest uses for the home-manager side. Read at
  # runtime by greeterLauncher below (via /var/lib/qs-greeter/active-theme) so a
  # theme switch never needs a rebuild of its own.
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
    # cage's stdout/stderr (kept via -d for troubleshooting) caused a brief
    # flash of console text right at cage startup since nothing is
    # compositing over the console yet -- routed to a log file the same way
    # GreeterBackend.qml's doLaunch() redirects the launched session.
    exec >/tmp/qs-greeter-cage.log 2>&1
    # Force logind, not seatd: libseat tries seatd first whenever
    # /run/seatd.sock exists, but seatd was only ever added to fix a
    # VM-only "socket missing" error -- on real hardware it left cage with
    # zero real outputs instead. logind is what this laptop's Hyprland/
    # Hyprland sessions already use successfully every day.
    export LIBSEAT_BACKEND=logind
    # Software cursor only: with the hardware cursor plane, cage leaves the
    # cursor sprite programmed on the display after the VT switch (its CRTC
    # disable fails), and the session's compositor never clears it, so a ghost
    # pointer stays on screen.
    export WLR_NO_HARDWARE_CURSORS=1

    # True only for this boot's very first greeter launch -- never for a
    # later one, whether that's this loop's own theme-switch relaunch below
    # or a fresh `systemctl restart greetd`. /run/qs-greeter/booted is
    # tmpfs: it persists across restarts within the same boot (so "already
    # shown the splash this boot" sticks) but is gone again after a real
    # reboot, so the next boot gets it fresh. Drives both the cage splash
    # backdrop below and Greeter.qml's own intro animation (COEL_GREETER_BOOT)
    # -- the Plymouth-continuity illusion only makes sense once, right after
    # Plymouth actually handed off, not replayed on every lock/login.
    if [ -e /run/qs-greeter/booted ]; then
      coel_greeter_boot=0
    else
      coel_greeter_boot=1
      touch /run/qs-greeter/booted
    fi

    # VT1's greeter is one persistent process, never relaunched per login
    # attempt or VT switch, so a runtime theme switch (coel-theme-switch)
    # has no "next launch" to be picked up by otherwise -- this loop
    # kills and relaunches cage+quickshell in place instead.
    while true; do
      # Which theme to show, resolved fresh on every loop iteration.
      # coel-theme-switch writes the chosen name to this pointer. On
      # /var/lib (persistent), not /run: a /run-backed pointer reset on
      # every reboot, silently reverting to the last-*rebuilt* theme
      # instead of the last-*switched* one. Falls back to activeBundle if
      # the pointer is empty or names a theme configs.json doesn't know.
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
      # The splash wordmark cage shows until the greeter's first frame, and
      # whether Greeter.qml itself should play its Plymouth-continuity
      # intro -- both boot-only (see coel_greeter_boot's own comment
      # above). Leaving COEL_CAGE_SPLASH*/unset is a deliberate no-op for
      # cage's patch (patches/cage-coel-backdrop.patch's coel_splash_init:
      # "if (!path || !ws || !hs) return;"), not a missing value it treats
      # as an error.
      if [ "$coel_greeter_boot" = 1 ]; then
        export COEL_CAGE_SPLASH=$coel_greeter_splash COEL_CAGE_SPLASH_W=730 COEL_CAGE_SPLASH_H=160
      else
        unset COEL_CAGE_SPLASH COEL_CAGE_SPLASH_W COEL_CAGE_SPLASH_H
      fi
      export COEL_GREETER_BOOT=$coel_greeter_boot

      # Quickshell must not connect before cage advertises an output (it logs
      # "There are no outputs" and shows nothing). This used to be a fixed
      # `sleep 1`, which was most of the black gap between the boot splash and
      # the login screen; now poll for a wl_output (normally there at once) and
      # start as soon as one exists, giving up after 2 s.
      #
      # Plain extend (cage's default -- no -m flag needed): "-m last" is
      # NOT "use eDP-1", it's "use whichever output was most recently
      # connected" -- on this laptop that picked the external monitor
      # instead of the laptop panel. cage 0.3.0 has no flag to target a
      # named output at all, so extend's combined bounding box is used
      # instead, with Greeter.qml sizing its window to that whole box and
      # positioning the UI within eDP-1's own sub-rectangle (see its own
      # comment).
      #
      # Backgrounded (not exec'd): this loop needs to regain control once
      # cage exits, whether that's a deliberate kill below or a crash.
      ${cage}/bin/cage -s -d -- \
        ${pkgs.bash}/bin/bash -c "for i in \$(${pkgs.coreutils}/bin/seq 40); do ${pkgs.wayland-utils}/bin/wayland-info -i wl_output 2>/dev/null | ${pkgs.gnugrep}/bin/grep -q \"interface: .wl_output\" && break; ${pkgs.coreutils}/bin/sleep 0.05; done; exec ${pkgs.quickshell}/bin/quickshell -p \"$coel_greeter_config\"" &
      coel_greeter_pid=$!
      # Only the very first launch (above) is ever the boot one.
      coel_greeter_boot=0

      # Poll for the pointer changing while this instance is up; a change
      # kills it so the loop above picks up the new theme on its next
      # pass. 1s is imperceptible and cheap enough to leave running for as
      # long as the login screen exists.
      #
      # Only kill+relaunch while VT1 is actually the active VT: cage needs
      # logind to report its session active to acquire the DRM/seat
      # backend, which fails if the real session's VT is active instead
      # (the normal case any time a theme switch happens while using the
      # desktop). The same 1s poll just waits until VT1 is looked at.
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
      # However cage just exited (a theme-switch kill or a real crash),
      # pause briefly before looping back -- keeps a genuine crash loop
      # from spinning the CPU, costs nothing on the deliberate-kill path.
      sleep 0.2
    done
  '';
in
{
  # Importing this file is a no-op on its own until
  # services.qs-greeter.enable is explicitly set true elsewhere -- this
  # module is the login manager, too high-stakes a flip to risk an
  # unrelated rebuild picking it up silently just by being imported.
  options.services.qs-greeter.enable = lib.mkEnableOption ''
    the Quickshell-based greetd login screen (home/quickshell/greeter/)
  '';

  config = lib.mkIf cfg.enable {
    services.greetd = {
      enable = true;
      # Leaves VT1's mode alone instead of forcing text mode, which would
      # repaint the console over the boot splash (modules/boot-splash.nix).
      # The session hosts' greetd (modules/session-hub.nix) builds on this one.
      package = pkgs.greetd.overrideAttrs (old: {
        patches = (old.patches or [ ]) ++ [ ../patches/greetd-keep-vt-mode.patch ];
      });
      settings.default_session = {
        command = "${greeterLauncher}";
        user = "greeter";
      };
    };

    # greetd's own unit defaults to Type=idle, which defers execution until
    # all other boot jobs are dispatched (systemd's documented behavior,
    # capped at 5s) to avoid interleaving console output -- cage has nothing
    # covering that gap, so it showed as a plain black screen. Session-launch output is already
    # redirected to a log file (GreeterBackend.qml doLaunch()), so the
    # interleaving concern Type=idle guards against doesn't apply here.
    systemd.services.greetd.serviceConfig.Type = lib.mkForce "simple";

    environment.etc."qs-greeter/users.json".source = usersJson;
    environment.etc."qs-greeter/sessions.json".source = sessionsJson;
    environment.etc."qs-greeter/configs.json".source = greeterManifest;

    # cage (a wlroots compositor, like Hyprland) needs real seat access for
    # input/DRM permissions -- without this, libseat fails outright and
    # "Terminate Plymouth Boot Screen" hangs waiting on a display manager
    # that never becomes ready.
    services.seatd.enable = true;
    users.users.greeter.extraGroups = [ "seat" ];

    # /var/lib/qs-greeter: the runtime theme pointer (active-theme) coel-
    # theme-switch writes, plus writable state for a future "remember
    # last user/session" feature (not used yet). Persistent and
    # group-writable so no root/rebuild is needed to update it.
    # /run/qs-greeter: just "booted" (above) -- tmpfs on purpose.
    systemd.tmpfiles.rules = [
      "d /var/lib/qs-greeter 0775 greeter greeter -"
      "d /run/qs-greeter 0775 greeter greeter -"
    ];

    # The greeter user has no ~/.local/share/fonts -- these must be
    # system-wide for it to render at all.
    fonts.packages = [ pkgs.jetbrains-mono phosphorFont ];

    # gnome-keyring PAM integration, so the login keyring unlocks with the
    # password typed at the greeter.
    security.pam.services.greetd.enableGnomeKeyring = true;

    # Password FIRST, then fingerprint as a second required factor.
    #
    # fprintd used to be `sufficient` and first in this stack, so a good scan
    # ended authentication before pam_unix ever saw the password -- and
    # pam_gnome_keyring (which unlocks the login keyring from that password)
    # never got it, leaving the keyring locked on every fingerprint login.
    # Now pam_unix (the "unix-early" rule) takes the password first,
    # gnome_keyring uses it, then fprintd must also pass, then the final
    # pam_unix (try_first_pass) actually verifies the password. A wrong
    # password still fails (that last pam_unix, then pam_deny), just after the
    # fingerprint step.
    #
    # The control value: success/unavailable fall through, anything else marks
    # the stack failed but keeps going (so the failure isn't skipped over by
    # the later `sufficient` pam_unix). authinfo_unavail=ignore means an
    # account with no enrolled finger (or fprintd down) still logs in with
    # just its password instead of being locked out.
    #
    # GreeterBackend.qml answers the one password prompt, then shows
    # fprintd's "place your finger" text as a status line.
    security.pam.services.greetd.rules.auth.fprintd = {
      order = config.security.pam.services.greetd.rules.auth.gnome_keyring.order + 10;
      control = lib.mkForce "[success=ok authinfo_unavail=ignore default=bad]";
    };
  };
}
