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
      # recolored for this theme (home/theme/wordmark.nix) -- a plain `cp`
      # of the static asset left it permanently One Dark blue (#61AFEF),
      # confirmed live surviving two full theme switches since nothing had
      # ever recolored it.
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
        # `import "../widgets"` (or "../../widgets"), so that needs to resolve
        # too -- only Pal is actually referenced (confirmed: no Box/Mono/
        # TextButton/etc. usage in lock/ or greeter/), so that's the only type
        # this needs to carry.
        cp ${palQml} $out/widgets/Pal.qml
        echo 'singleton Pal 1.0 Pal.qml' > $out/widgets/qmldir
        # Globals.qml (home/quickshell/Globals.qml) -- lock/components/
        # (AuthCard.qml, MediaWidget.qml) reads Globals.eyeCandyOff for its
        # rounding, via the root-relative `import "../.."` every file outside
        # home/quickshell/ itself needs to reach that singleton. Without it
        # also present at $out's root, that import resolves to nothing,
        # "Globals" is undefined, and the whole greeter UI fails to load --
        # confirmed live as a black screen with a blinking cursor (cage
        # running, quickshell crashed on top of it).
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
    # Plymouth actually handed off; confirmed live it was replaying on every
    # single lock/login, with no boot to continue from, showing the logo in
    # whatever color it was recolored to for a frame before correcting.
    if [ -e /run/qs-greeter/booted ]; then
      coel_greeter_boot=0
    else
      coel_greeter_boot=1
      touch /run/qs-greeter/booted
    fi

    # VT1's greeter is one persistent process, not relaunched per login
    # attempt (modules/session-hub.nix's own header comment: "always
    # running ... never starts a session itself") -- ordinary VT switches
    # don't touch it either, confirmed live via cage's own log ("Disabling
    # seat"/"DRM FD paused" then "Enabling seat"/"DRM FD resumed" on switch
    # away and back, never an exit). So a runtime theme switch
    # (coel-theme-switch, home/theme-cache.nix writing the pointer below)
    # has no "next launch" to be picked up by otherwise: this loop is what
    # gives it one, deliberately killing and relaunching cage+quickshell in
    # place, entirely inside this already-privileged `greeter`-user process
    # tree (no cross-user signal, no polkit action, no systemd unit
    # restart of any kind -- greetd.service itself is never touched).
    while true; do
      # Which theme to show, resolved fresh on every loop iteration.
      # coel-theme-switch writes the chosen name to this pointer,
      # group-writable by the "greeter" group so it needs neither a
      # rebuild nor root. On /var/lib (persistent), not /run: confirmed
      # live that a /run-backed pointer survived a coel-theme-switch fine
      # but reset on the very next reboot (the same one needed to test the
      # boot-time splash), silently reverting the login screen to the
      # last-*rebuilt* theme instead of the last-*switched* one -- the
      # live Plymouth splash (/var/lib/coel-plymouth) never had that
      # problem since it was already on persistent storage, so this
      # matches it instead. configs.json has every theme's already-built
      # bundle (modules/greeter.nix's greeterManifest), so resolving one is
      # just a lookup, never a build. An empty/missing pointer, or a name
      # configs.json doesn't know (e.g. a theme added since the last
      # rebuild), falls back to activeBundle -- whatever settings.toml
      # named as of the last rebuild -- so a bad or stale pointer can
      # never leave the login screen unable to start.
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
      # Plain extend (cage's default -- no -m flag needed): confirmed live
      # that "-m last" is NOT "use eDP-1", it's "use whichever output was
      # most recently connected" (cage -h's own wording) -- on this laptop
      # eDP-1 is connected before any external monitor, so "last" actually
      # picked the external monitor instead, showing the greeter there
      # instead of the laptop panel. cage 0.3.0 has no flag to target a
      # specific named output at all (confirmed via cage -h: just
      # extend/last, nothing else), so there's no way to ask it for eDP-1
      # directly. Back to extend's combined bounding box across every
      # connected output instead, with Greeter.qml now sizing its window to
      # that whole combined box and positioning the actual UI within just
      # eDP-1's own sub-rectangle inside it (see its own comment) -- rather
      # than fighting cage's output selection, which this cage version
      # simply doesn't expose.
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
      # pass. 1s is imperceptible for a "switch, then go look" workflow and
      # cheap enough to just leave running for as long as the login screen
      # exists.
      #
      # Two bugs confirmed live here, both now fixed:
      #  - This read /run/qs-greeter/active-theme, a path nothing writes to
      #    any more (coel-theme-switch writes /var/lib/qs-greeter/active-theme,
      #    see that file's own comment on why) -- so it read empty forever,
      #    which never equals coel_greeter_want, so every single launch
      #    looked "changed" within one second and got killed immediately:
      #    an infinite crash loop, not merely a failure to update.
      #  - Killing cage only makes sense when VT1 is the one actually on
      #    screen -- cage needs logind to report its session active to
      #    acquire the DRM/seat backend at all (confirmed live: "Timeout
      #    waiting session to become active" / "Unable to create the
      #    wlroots backend" on every relaunch attempted while the real
      #    session's own VT, not VT1, was the active one, i.e. the normal
      #    case any time a theme switch happens while actually using the
      #    desktop). Woken by the same 1s poll, not a separate watcher: a
      #    pending change just waits here until VT1 is actually looked at.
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
    # theme-switch writes and greeterLauncher reads, plus writable state
    # for a future "remember last user/session" feature (not used yet).
    # Persistent and 0775 so any "greeter" group member (the human user,
    # via configuration.nix's extraGroups) can write the pointer with no
    # root/rebuild needed, and it survives a reboot (see active-theme's
    # own comment on why that matters).
    #
    # /run/qs-greeter: just "booted" (above) -- tmpfs on purpose, since
    # that marker's whole point is resetting every real reboot.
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
