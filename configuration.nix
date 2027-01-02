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
    ./modules/phone-link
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
    ./modules/claude-admin
    ./modules/bitwarden-unlock
    ./modules/secrets
  ]
  ++ lib.optionals host.features.vpn [
    ./modules/globalprotect-routes.nix
    ./modules/globalprotect-openconnect.nix
  ];

  # modules/greeter.nix is a no-op until this is set.
  services.qs-greeter.enable = true;

  # modules/plymouth-boot-sync; a no-op if the generation has no eac system.
  services.coel-plymouth-boot-sync.enable = true;

  # modules/claude-admin: polkit prompt (instead of a terminal sudo, which
  # has no TTY to answer in) for commands Claude Code's shell tool runs.
  services.coel-claude-admin.enable = true;

  # Load-bearing: coel-theme-switch (home/theme-cache.nix) polls polkitd's
  # journal for its agent-registered line before firing boot-sync above.
  # security.polkit.debug alone doesn't surface that line; polkitd's own
  # --log-level still defaults to "notice" and filters it regardless.
  security.polkit.debug = true;
  systemd.services.polkit.serviceConfig.ExecStart = lib.mkForce [
    ""
    "${config.security.polkit.package.out}/lib/polkit-1/polkitd --log-level=debug"
  ];

  # Login screen doubles as the lock screen on VT1; sessions run behind it on
  # their own VTs. See modules/session-hub.nix. Requires qs-greeter above.
  services.coel-hub.enable = true;

  # Guest account with a RAM-backed home wiped on logout, no admin/Nix
  # builds/VPN/network changes. See modules/guest.nix, home/guest.nix.
  services.coel-guest.enable = host.features.guest;

  # Rebuild / Update / Purge / rollback as background jobs on the pill.
  services.coel-job = {
    enable = true;
    user = host.user.name;
    flake = "${config.users.users.${host.user.name}.home}/.nixos";
  };

  # home/quickshell/services/HostConfig.qml. World-readable: no secrets.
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
  # Handoff to the login screen: modules/boot-splash.nix.

  # "quiet" alone only raises the console threshold to warning (4); it still
  # lets through err-level (3) lines like the kernel's harmless "virt/tdx:
  # TDX not supported by the host platform" notice, which flashes on screen
  # for a few seconds before Plymouth starts drawing. Drop the threshold one
  # more step to hide it too.
  boot.consoleLogLevel = 3;

  # No disk swap on this machine; compressed in-RAM swap instead.
  zramSwap.enable = true;

  ##############################################################################
  # Networking
  ##############################################################################

  networking.hostName = host.name;
  networking.networkmanager.enable = true;
  networking.firewall.checkReversePath = false; # Needed for ProtonVPN

  # firewalld stays alongside nftables for the AirDrop/QuickShare zones
  # (modules/airdrop, modules/quickshare); both satisfy LUC's HIP check.
  networking.nftables.enable = true;
  services.firewalld.enable = true;

  # Split-horizon DNS: Cloudflare as the general resolver, Tailscale/
  # GlobalProtect names scoped to their own per-link resolvers.
  services.resolved = {
    enable = true;
    settings.Resolve.DNS = [
      "1.1.1.1"
      "1.0.0.1"
    ];
    # Avahi below does mDNS for casting; resolved's own would fight it on
    # udp 5353 and announce this host on every network, campus wifi included.
    settings.Resolve.MulticastDNS = "no";
  };

  services.tailscale.enable = host.features.tailscale;
  # --operator lets the user run tailscale commands without sudo.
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

  # mDNS browsing for casting discovery (coel-cast-scan). Browse only;
  # publish off so this host isn't announced on shared campus wifi.
  services.avahi = {
    enable = true;
    openFirewall = true;
    publish.enable = false;
    nssmdns4 = false;
  };
  # Miracast (Wi-Fi Direct): the TV connects back to this RTSP control port.
  networking.firewall.allowedTCPPorts = lib.optional host.features.miracast 7236;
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

  # Personal server sshfs mount; the mount itself is a user service, not a
  # fileSystems entry (home/server-mount.nix) -- an fstab/automount entry
  # leaves a ghost directory and stalls anything that stats ~/server while
  # the server is down.
  programs.fuse.userAllowOther = host.features.serverMount;

  ##############################################################################
  # Desktop Environment
  ##############################################################################

  services.xserver.enable = true;

  # No longer implicit from a Plasma module: udisks2 backs udiskie/Dolphin
  # device handling, upower backs poweralertd and the panel's battery data.
  services.udisks2.enable = true;
  services.upower.enable = true;

  # No longer implicit from a Plasma module either; without these GTK/wx
  # apps fall back to DejaVu and render missing glyphs as boxes.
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

  # /etc/pam.d/login has the same fingerprint-blocks-password symptom as
  # hyprlock above, but no native fallback to disable fprintd outright, so
  # instead reorder it to run just after `unix`: a typed password then
  # authenticates immediately, and a lone fingerprint scan still falls
  # through to fprintd on unix's fast failure.
  security.pam.services.login.rules.auth.fprintd.order =
    config.security.pam.services.login.rules.auth.unix.order + 10;

  # Quickshell lock screen's auth backend (home/quickshell/lock/, native
  # PamContext in AuthBackend.qml). Two single-purpose stacks, not one
  # shared one, so pam_unix and pam_fprintd never share a stack -- same
  # ordering bug as above otherwise.
  security.pam.services.quickshell-lock.fprintAuth = false;
  security.pam.services.quickshell-lock-fp.unixAuth = false;

  # swayosd-server itself is gone (replaced by home/quickshell/Osd.qml), but
  # this udev rule is still what grants `video` write access to
  # /sys/class/backlight for the brightness controls to use without root.
  # libmtp's rules tag phones/players as MTP devices; without them Dolphin's
  # MTP support never lists an unlocked phone even though mtp-detect can.
  services.udev.packages = [ pkgs.swayosd pkgs.libmtp.out ];

  # Backs coel Files/GIO apps opening servers (sftp://, smb://, ...) and
  # phones (mtp://, afc://) as folders; mount helper in modules/files/coel_remote.py.
  services.gvfs.enable = true;

  # Portal backend matched per $XDG_CURRENT_DESKTOP so screen-sharing/file
  # pickers resolve to the actual running session, not whichever is found first.
  xdg.portal = {
    enable = true;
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
  # ignores it while plugged in). Power-key handling is separate, in Hyprland
  # (systemd-inhibit + coel-power-menu, home/hyprland.nix).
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
      # Write access to /run/qs-greeter/active-theme for coel-theme-switch
      # (modules/greeter.nix).
      "greeter"
    ]
    ++ lib.optional host.features.vpn "globalprotect";
    shell = pkgs.zsh;
  };

  programs.zsh.enable = true;

  ##############################################################################
  # Filesystem Support (HFS+ / APFS / NTFS / exFAT)
  ##############################################################################

  # Userspace tools only (mkfs.*, fsck.*, apfs-fuse); kernel mount support
  # for all four stays on regardless. All but ntfs off since no external-drive
  # work is active; flip back to true per-filesystem when needed.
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

  # Wraps Quickshell with QtMultimedia on its QML/plugin path for the UI
  # sounds (SoundBank.qml); without it they fall back to pw-play.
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

    # Dolphin + kio stack, no longer pulled in implicitly by a Plasma module.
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
  # The one exception is the phone launcher's key (host.phone.sshKeys), which
  # may run a single command and nothing else: modules/phone-link.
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
