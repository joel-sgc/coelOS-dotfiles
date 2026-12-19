{
  config,
  lib,
  pkgs,
  host,
  ...
}:

# Shared by every host. Per-machine settings: hosts/<name>/ (see lib/host.nix).

{
  imports = [
    ./modules/kdeconnect.nix
    ./modules/nix-ld.nix
    ./modules/filesystems.nix
    ./modules/greeter.nix
    ./modules/boot-splash.nix
    ./modules/session-hub.nix
    ./modules/guest.nix
    ./modules/tty.nix
    ./modules/miracast
    ./modules/gcast
    ./modules/airplay
    ./modules/airdrop
    ./modules/quickshare
    ./modules/localsend
    ./modules/system-job
    ./modules/disk-usage
    ./modules/lan
    ./modules/plymouth-boot-sync
  ]
  ++ lib.optionals host.features.vpn [
    ./modules/globalprotect-routes.nix
    ./modules/globalprotect-openconnect.nix
  ];

  # The Quickshell/greetd login screen (modules/greeter.nix is a no-op
  # until this is set).
  services.qs-greeter.enable = true;

  # Updates the eac boot path's Plymouth splash on every coel-theme-switch
  # (modules/plymouth-boot-sync); a no-op if there's no eac specialisation.
  services.coel-plymouth-boot-sync.enable = true;

  # Load-bearing: coel-theme-switch (home/theme-cache.nix) polls this
  # unit's journal for polkitd's "Registered Authentication Agent for
  # unix-session:N ... quickshell" line to know the panel's polkit agent
  # has finished re-registering after a restart, before it fires
  # coel-plymouth-boot-sync. security.polkit.debug alone only drops
  # --no-debug; polkitd's own --log-level still defaults to "notice" and
  # filters that line regardless.
  security.polkit.debug = true;
  systemd.services.polkit.serviceConfig.ExecStart = lib.mkForce [
    ""
    "${config.security.polkit.package.out}/lib/polkit-1/polkitd --log-level=debug"
  ];

  # The login screen stays on VT1 and is also the lock screen; sessions run on
  # their own VTs (7, 8) behind it. Locking (Super+L, the menus, the idle timer)
  # goes to the login screen, and coming back means signing in there. See
  # modules/session-hub.nix. Needs services.qs-greeter above (that is the
  # login screen); to switch back to the plain login, remove this line.
  services.coel-hub.enable = true;

  # A guest account (login screen: "guest", no password) whose home lives in RAM
  # and is wiped when it logs out. Not an admin, no Nix builds, no VPN, no
  # network changes. See modules/guest.nix and home/guest.nix.
  services.coel-guest.enable = host.features.guest;

  # Rebuild / Update / Purge / rollback as background jobs on the pill.
  services.coel-job = {
    enable = true;
    user = host.user.name;
    flake = "${config.users.users.${host.user.name}.home}/.nixos";
  };

  # What the Quickshell panel needs to know about this machine
  # (home/quickshell/services/HostConfig.qml). World-readable: no secrets or
  # account names.
  environment.etc."coel/host.json".text = builtins.toJSON {
    inherit (host) name features server;
    vpnName = host.vpn.name;
  };

  ##############################################################################
  # Boot / Bootloader
  ##############################################################################

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 0;

  boot.kernelParams = [
    "quiet"
    "splash"
  ];
  # Plymouth and its handoff to the login screen: modules/boot-splash.nix.

  # No disk swap on this machine. Compressed in-RAM swap gives the kernel
  # somewhere to put idle memory, so under pressure it doesn't drop cached
  # program files and re-read them from the SSD.
  zramSwap.enable = true;

  ##############################################################################
  # Networking
  ##############################################################################

  networking.hostName = host.name;
  networking.networkmanager.enable = true;
  networking.firewall.checkReversePath = false; # Needed for ProtonVPN

  # nftables/firewalld chosen over iptables-legacy per the LUC HIP-compliance
  # investigation (modules/globalprotect/globalprotect-hip-investigation.md).
  # Both run independently today and either alone satisfies LUC's HIP
  # firewall check; firewalld stays regardless for the AirDrop/QuickShare
  # zones (modules/airdrop, modules/quickshare).
  # networking.firewall.package = pkgs.iptables-legacy;
  networking.nftables.enable = true;
  services.firewalld.enable = true;

  # systemd-resolved for split-horizon DNS: Cloudflare as the general
  # resolver, while Tailscale's *.ts.net names and any LUC-internal names
  # GlobalProtect pushes get scoped to their own per-link resolvers instead
  # of a flat try-in-order chain. Enabling this also wires NetworkManager/
  # resolvconf to resolved automatically, so GlobalProtect's `resolvconf -a`
  # calls and Tailscale's own DNS registration keep working unchanged.
  services.resolved = {
    enable = true;
    settings.Resolve.DNS = [
      "1.1.1.1"
      "1.0.0.1"
    ];
    # Avahi (below) does the mDNS browsing for casting; resolved's own mDNS
    # would fight it over udp 5353 and also announces this host on every
    # network, campus wifi included.
    settings.Resolve.MulticastDNS = "no";
  };

  # Tailscale
  services.tailscale.enable = host.features.tailscale;
  # --operator lets the user run `tailscale up/down/set/...` without sudo.
  # Applied via a oneshot systemd unit (tailscaled-set, from the tailscale
  # module itself) after every boot.
  services.tailscale.extraSetFlags = lib.optionals host.features.tailscale (
    [ "--operator=${host.user.name}" ]
    ++ lib.optional host.tailscale.acceptRoutes "--accept-routes"
    ++ lib.optional host.tailscale.ssh "--ssh"
    ++ lib.optionals (host.tailscale.exitNode != "") [
      "--exit-node=${host.tailscale.exitNode}"
      "--exit-node-allow-lan-access"
    ]
  );
  networking.firewall.allowedUDPPorts = lib.optional host.features.tailscale 41641;
  networking.firewall.trustedInterfaces = lib.optional host.features.tailscale "tailscale0";

  # mDNS browsing for casting (Chromecast/AirPlay discovery, used by
  # coel-cast-scan). Browse only: nothing about
  # this machine is announced on the network (publish off) -- matters on
  # shared campus wifi. openFirewall opens udp 5353 for the replies.
  services.avahi = {
    enable = true;
    openFirewall = true;
    publish.enable = false;
    nssmdns4 = false;
  };
  # Miracast (Wi-Fi Direct): the TV connects back to the source's RTSP
  # control port.
  networking.firewall.allowedTCPPorts = lib.optional host.features.miracast 7236;
  # Miracast discovery/link daemon (modules/miracast, see its README.md).
  services.miracast.enable = host.features.miracast;
  services.miracast.interface = lib.mkIf host.features.miracast host.wifiInterface;

  # Google Cast sender (modules/gcast, see its README.md): coel-gcast scan / cast / stop.
  services.gcast.enable = host.features.gcast;

  # AirPlay sender (modules/airplay, see its README.md): coel-airplay scan / cast / stop.
  services.airplay.enable = host.features.airplay;

  # AirDrop via Owly (modules/airdrop, see its README.md).
  services.airdrop.enable = host.features.airdrop;

  # LocalSend (modules/localsend, see its README.md).
  services.coel-localsend = {
    enable = host.features.localsend;
    name = host.localsendName;
  };

  # Quick Share (modules/quickshare, see its README.md).
  services.quickshare = lib.mkIf host.features.quickshare {
    enable = true;
    user = host.user.name;
    wifiInterface = host.wifiInterface;
  };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;

  # Personal server sshfs mount
  programs.fuse.userAllowOther = host.features.serverMount;
  # The server mount itself is a user service, not a fileSystems entry: see
  # home/server-mount.nix (an fstab/automount entry leaves a ghost directory
  # and stalls anything that stats ~/server while the server is down).

  ##############################################################################
  # Desktop Environment
  ##############################################################################

  services.xserver.enable = true;

  # Services the Plasma module used to enable implicitly: udiskie
  # (home/udiskie.nix) and Dolphin's device handling need udisks2, and
  # battery/power data (poweralertd, the Quickshell panel) comes from UPower.
  services.udisks2.enable = true;
  services.upower.enable = true;

  # The Plasma module also supplied the system fonts and default families;
  # without them GTK/wx apps (OrcaSlicer, ...) fall back to DejaVu and
  # render missing glyphs as boxes.
  fonts.packages = [
    pkgs.noto-fonts
    pkgs.noto-fonts-cjk-sans
    pkgs.noto-fonts-color-emoji
    pkgs.hack-font
  ];
  fonts.fontconfig.defaultFonts = {
    monospace = [
      "Hack"
      "Noto Sans Mono"
    ];
    sansSerif = [ "Noto Sans" ];
    serif = [ "Noto Serif" ];
  };

  programs.hyprland = {
    enable = true;
    # Launch through UWSM: Hyprland runs as wayland-wm@*.service and the
    # session gets a real graphical-session.target / env import / cgroups.
    withUWSM = true;
    # Hyprland with the grid-aware three-finger swipe (see the patch's header and
    # TODO.md). Re-check the patch after every Hyprland update.
    package = pkgs.hyprland.overrideAttrs (o: {
      patches = (o.patches or [ ]) ++ [ ./patches/hyprland-grid-swipe.patch ];
    });
  };

  services.xserver.xkb = { inherit (host.region.keyboard) layout variant; };

  services.xserver.desktopManager.xterm.enable = false;
  services.xserver.excludePackages = [ pkgs.xterm ];

  # Linking Ghostty to DBus
  services.dbus.packages = [ pkgs.ghostty ];

  # Keyring (GNOME Keyring for Secret Service / credentials in VS Code, etc.)
  services.gnome.gnome-keyring.enable = true;

  # Required for hyprlock to authenticate. fprintAuth disabled here even
  # though fprintd.enable would default it to true: hyprlock has its own
  # independent native fingerprint backend (auth.fingerprint.enabled in
  # home/hypridle.nix; CPam/CFingerprint are separate, either succeeding
  # unlocks). Leaving pam_fprintd.so in this stack too was redundant and
  # actively wrong -- as a `sufficient` module listed before pam_unix, it
  # blocked the password check until its own fingerprint attempt resolved,
  # making a typed password feel like it needed a fingerprint scan too.
  security.pam.services.hyprlock.fprintAuth = false;

  # /etc/pam.d/login has the same "password waits on fingerprint" symptom
  # as hyprlock, but no independent native fingerprint path to fall back
  # on -- pam_fprintd is the only way it can check a fingerprint, so
  # disabling it here would remove fingerprint login entirely rather than
  # just unblocking the password field. Fix instead: reorder pam_fprintd to run just after the
  # real password check (`unix`), not before it, so a typed password
  # authenticates immediately and a lone fingerprint scan still falls
  # through unix's fast failure to reach pam_fprintd. Set as an offset from
  # unix's own order per the option's documented guidance, since the
  # absolute values are nixpkgs' internal detail.
  security.pam.services.login.rules.auth.fprintd.order =
    config.security.pam.services.login.rules.auth.unix.order + 10;

  # Auth backend for the Quickshell lock screen (home/quickshell/lock/,
  # replacing hyprlock -- see home/hypridle.nix for why hyprlock's config
  # stays as an unused manual fallback), driven by a native PamContext
  # (Quickshell.Services.Pam) in AuthBackend.qml -- not a `pamtester`
  # subprocess, which an earlier pass wrongly believed was necessary before
  # finding the real native binding. Two single-purpose stacks, not one
  # shared one -- keeps pam_unix and pam_fprintd from ever sharing a stack,
  # sidestepping the same ordering bug fixed above for hyprlock/login.
  security.pam.services.quickshell-lock.fprintAuth = false;
  security.pam.services.quickshell-lock-fp.unixAuth = false;

  # Grants the `video` group write access to /sys/class/backlight -- the
  # swayosd-server binary itself is gone (replaced by
  # home/quickshell/Osd.qml), but this udev rule is still what
  # PowerDropdown.qml's brightness slider and Osd.qml's own brightness
  # control both rely on to write there without running as root. Keeping
  # `pkgs.swayosd` here only as the source of that rule file, not because
  # anything actually runs it anymore.
  # libmtp's rules tag phones/players as MTP devices (ID_MTP_DEVICE,
  # ID_MEDIA_PLAYER). Dolphin's MTP support (kio-extras' kmtpd) only lists
  # devices carrying those tags, so without this an unlocked, working phone
  # never shows up there even though `mtp-detect` can read it.
  services.udev.packages = [ pkgs.swayosd pkgs.libmtp.out ];

  # gvfs: what lets coel Files (and any GIO app: the GTK file dialogs, VS Code...) open servers
  # (sftp://, smb://, dav://, ftp://, nfs://) and phones (mtp://, afc://) as folders. The mounts live
  # in the user's session and are driven by the helper in modules/files/coel_remote.py.
  services.gvfs.enable = true;

  # Per-desktop portal backend selection (matched against
  # $XDG_CURRENT_DESKTOP) instead of a flat default, so screen sharing/file
  # pickers resolve to the actual running session's portal rather than
  # whichever implementation is found first.
  xdg.portal = {
    enable = true;
    # (the hyprland portal is added by programs.hyprland, built against its package)
    extraPortals = [
      pkgs.xdg-desktop-portal-gtk
      (pkgs.callPackage ./modules/files/portal.nix { }) # coel Files as the file chooser
    ];
    config = {
      hyprland = {
        default = [
          "hyprland"
          "gtk"
        ];
        # coel Files in picker mode (home/files.nix); gtk is the fallback if it isn't installed
        "org.freedesktop.impl.portal.FileChooser" = [
          "coel"
          "gtk"
        ];
      };
      common.default = [ "gtk" ];
    };
  };

  ##############################################################################
  # Hardware
  ##############################################################################

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;
  # services.blueman.enable = true; # Optional GUI Bluetooth manager

  # Backs the power-profile switcher (powerprofilesctl).
  services.power-profiles-daemon.enable = true;

  services.printing.enable = true;

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    # jack.enable = true; # Uncomment for JACK applications
    # Never drop Bluetooth audio into handsfree just because an app opens the
    # mic (the laptop mic is used instead). The profile can still be picked by
    # hand in the audio popup's cards tab.
    wireplumber.extraConfig."51-no-bt-handsfree" = {
      "wireplumber.settings"."bluetooth.autoswitch-to-headset-profile" = false;
    };
  };

  services.libinput.enable = true;
  services.libinput.touchpad.naturalScrolling = true;
  services.fprintd.enable = true;

  # Suspends on lid-close even on AC power (systemd's default otherwise
  # ignores lid-close while plugged in). Power-key handling isn't touched
  # here -- Hyprland covers it separately (systemd-inhibit + coel-power-menu
  # in home/hyprland.nix).
  services.logind.settings.Login = {
    HandleLidSwitch = "suspend";
    HandleLidSwitchExternalPower = "suspend";
    HandleLidSwitchDocked = "ignore";
  };

  ##############################################################################
  # Users & Shell
  ##############################################################################

  nix.settings.trusted-users = [
    "root"
  ]
  ++ lib.optionals host.user.nixTrusted [
    "@wheel"
    host.user.name
  ];
  users.users.${host.user.name} = {
    isNormalUser = true;
    inherit (host.user) uid description;
    extraGroups = [
      "networkmanager"
      "wheel"
      "video"
      # Write access to /run/qs-greeter/active-theme (modules/greeter.nix) --
      # coel-theme-switch runs as this user and needs to flip the login
      # screen's runtime theme pointer without a rebuild or root.
      "greeter"
    ]
    ++ lib.optional host.features.vpn "globalprotect";
    shell = pkgs.zsh;
  };

  programs.zsh.enable = true;

  ##############################################################################
  # Filesystem Support (HFS+ / APFS / NTFS / exFAT)
  #
  # Toggles the userspace tools (mkfs.*, fsck.*, apfs-fuse) from
  # modules/filesystems.nix -- kernel-level read/write mount support for
  # all four stays on regardless of these. All disabled for now since none
  # of the external-drive work is currently active; flip back to true
  # per-filesystem whenever that tooling is needed again.
  ##############################################################################

  filesystemSupport = {
    ntfs.extraTools = true;
    hfs.extraTools = false;
    apfs.extraTools = false;
    exfat.extraTools = false;
  };

  ##############################################################################
  # System Packages & Nix Settings
  ##############################################################################

  nixpkgs.config.allowUnfree = true;

  # libvirtd's virtchd service (nixpkgs 26.05+) always pulls in
  # cloud-hypervisor, now flagged insecure: GHSA-v7p5-939x-236r (host file
  # exfiltration via guest-triggered QCOW2 metadata corruption). Don't run
  # untrusted VM images under it.
  nixpkgs.config.permittedInsecurePackages = [
    "cloud-hypervisor-53.1"
  ];

  # Quickshell with QtMultimedia on its QML/plugin path, for the UI sounds
  # (home/quickshell/services/SoundBank.qml: SoundEffect, preloaded, no
  # latency). A wrapper only, no rebuild. Without it the sounds fall back to
  # pw-play. home-manager shares these pkgs (useGlobalPkgs).
  nixpkgs.overlays = [
    (final: prev: {
      quickshell = prev.symlinkJoin {
        name = "quickshell-${prev.quickshell.version}";
        inherit (prev.quickshell) version meta;
        paths = [ prev.quickshell ];
        nativeBuildInputs = [ prev.makeWrapper ];
        postBuild = ''
          for b in $out/bin/*; do
            wrapProgram "$b" \
              --prefix NIXPKGS_QT6_QML_IMPORT_PATH : ${prev.qt6.qtmultimedia}/lib/qt-6/qml \
              --prefix QT_PLUGIN_PATH : ${prev.qt6.qtmultimedia}/lib/qt-6/plugins
          done
        '';
      };
    })
  ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Registers a binfmt_misc handler so `./foo.AppImage` just runs (the
  # kernel hands it to appimage-run automatically) instead of needing
  # `appimage-run ./foo.AppImage` by hand every time.
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  # NixOS turns text-to-speech on by default for graphical systems, and its
  # MBROLA voices are a 550 MB download. Nothing here uses it.
  services.speechd.enable = false;

  environment.systemPackages = [
    pkgs.micro
    pkgs.git
    pkgs.sshfs
    pkgs.arp-scan
    pkgs.iw # the panel's hotspot view lists associated stations

    # Dolphin, no longer pulled in by the Plasma module: kio-extras (sftp://,
    # trash:/, MTP...), kio-fuse (lets non-KDE apps open files from KIO
    # locations), kde-cli-tools (kioclient/"open with" helpers), thumbnailers
    # and breeze-icons as the icon fallback behind Papirus.
    pkgs.kdePackages.dolphin
    pkgs.kdePackages.kio-extras
    pkgs.kdePackages.kio-fuse
    pkgs.kdePackages.kde-cli-tools
    pkgs.kdePackages.ffmpegthumbs
    pkgs.kdePackages.kdegraphics-thumbnailers
    pkgs.kdePackages.breeze-icons

    # Basic CLI utilities NixOS doesn't ship by default (unlike most
    # distros' base install)
    pkgs.file
    pkgs.tree
    pkgs.binutils-unwrapped # strings, nm, objdump, readelf, etc.
    pkgs.unzip
    pkgs.zip
    pkgs.which
    pkgs.lsof
    pkgs.psmisc # killall, pstree, fuser
    pkgs.pciutils # lspci
    pkgs.usbutils # lsusb
    pkgs.dnsutils # dig, nslookup, host
    pkgs.ripgrep
    pkgs.fd
    pkgs.ncdu
    pkgs.jq

    pkgs.ffmpeg

    # Editor tooling (micro, VS Code's nix-ide) talks to these -- LSP +
    # semantic highlighting/diagnostics, and format-on-save, for .nix files.
    pkgs.nixd
    pkgs.nixfmt
    pkgs.dmidecode
  ];

  services.flatpak.enable = true;

  services.udev.extraRules = ''
    # The Bluetooth radio keeps ending up soft-blocked for no reason (seen
    # as "Failed to set mode: Failed (0x03)" in bluetoothd), and
    # systemd-rfkill then persists that across reboots. Nothing here
    # soft-blocks it on purpose (the panel toggles adapter power, not
    # rfkill), so clear it whenever it appears.
    SUBSYSTEM=="rfkill", ATTR{type}=="bluetooth", ACTION=="add|change", ATTR{soft}=="1", ATTR{soft}="0"

    # Virtual AP interface beside the station one (MT7925 allows 1 managed +
    # 1 AP on the same channel), so the hotspot doesn't drop the Wi-Fi link.
    SUBSYSTEM=="ieee80211", ACTION=="add", RUN+="${pkgs.iw}/bin/iw phy %k interface add hs0 type __ap"
  '';

  ##############################################################################
  # Other Services
  ##############################################################################

  services.openssh.enable = host.features.sshServer;
  # Key-only. No authorized_keys exist on purpose (nothing needs to ssh in), so
  # nobody can log in; add a key to ~/.ssh/authorized_keys if that changes.
  services.openssh.settings = {
    PasswordAuthentication = false;
    KbdInteractiveAuthentication = false;
    PermitRootLogin = "no";
  };

  programs.firefox.enable = false;

  ##############################################################################
  # Locale / Time
  ##############################################################################

  time.timeZone = host.region.timeZone;
  i18n.defaultLocale = host.region.locale;

  ##############################################################################
  # State Version
  ##############################################################################

  # This value determines the NixOS release from which the default settings
  # for stateful data, like file locations and database versions, were taken.
  # Leave this at the release version of the first install of this system.
  system.stateVersion = host.stateVersion;
}
