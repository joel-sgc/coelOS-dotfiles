# The apps this machine adds to the shared desktop. Longer pieces are in apps/.
{
  inputs,
  host,
  pkgs,
  pkgs-unstable,
  ...
}:

{
  imports = [ ./fortnite.nix ];

  ##############################################################################
  # System
  ##############################################################################

  environment.systemPackages = [
    pkgs.vlc
    pkgs-unstable.freecad
    pkgs.wireshark
  ];

  # Steam has to be a system option: it needs 32-bit graphics libraries,
  # controller udev rules and the FHS sandbox. Per-game settings: apps/steam.nix.
  programs.steam.enable = true;

  # WebKitGTK for OrcaSlicer-Nonplanar's AppImage, which embeds a webview and
  # needs libwebkit2gtk-4.1.so.0 (too big for appimage-run to include).
  programs.appimage.package = pkgs.appimage-run.override {
    extraPkgs = pkgs: [ pkgs.webkitgtk_4_1 ];
  };

  # For testing GlobalProtect's HIP compliance detection on a real .deb/.rpm
  # target (Palo Alto's Linux client is only built/tested for those) -- to
  # check whether the empty anti-malware/firewall detection
  # (modules/globalprotect/globalprotect-hip-investigation.md) is a
  # NixOS/vendoring quirk or a genuine cross-distro OPSWAT limitation.
  virtualisation.libvirtd.enable = true;
  virtualisation.spiceUSBRedirection.enable = true;
  programs.virt-manager.enable = true;
  virtualisation.podman.enable = true;

  users.users.${host.user.name}.extraGroups = [
    "libvirtd" # manage VMs without sudo
    "dialout" # serial ports: Arduino, Dynamixel
  ];

  ##############################################################################
  # User
  ##############################################################################

  home-manager.users.${host.user.name} = {
    imports = [
      inputs.steam-config-nix.homeModules.default
      ./apps/steam.nix
      ./apps/desktop-entries.nix
      ./apps/dynamixel-wizard.nix
      ./apps/stremiowt.nix
      ../../home/pnpm.nix # node + pnpm
    ];

    home.packages = with pkgs; [
      # Desktop apps
      # Built against mpv-unwrapped: it only needs libmpv, and the wrapped mpv
      # drags in yt-dlp -> deno -> rusty-v8, which can mean compiling V8 locally.
      (stremio-linux-shell.override { mpv = mpv-unwrapped; })
      gimp
      kicad
      rpi-imager

      # Development
      (vscode.fhsWithPackages (
        ps: with ps; [
          systemd
          libusb1
          stdenv.cc.cc
        ]
      ))
      devenv
      steam-run # run non-NixOS/dynamically-linked binaries: steam-run <cmd>
      uv
      go
      gcc
      jdk17_headless
      arduino-ide
      arduino-cli
      android-tools
      sqlite

      # Networking / VPN
      wireguard-tools
      proton-vpn
      # Also one-off FTP access to the Bambu Lab printer's SD card (implicit
      # FTPS, port 990). No persistent mount: the printer's FTP server returns
      # listings in a random order, so a FUSE mount lost files it had just
      # listed. Talk to it directly instead, e.g.:
      #   rclone delete ":ftp,host=<ip>,port=990,user=bblp,pass=<obscured>,tls=true,no_check_certificate=true:<path>" --retries 10 --low-level-retries 20 -P
      # (rclone obscure '<access code>' to get pass=; no_check_certificate
      # is needed since the printer's FTPS cert is self-signed with no
      # IP SANs).
      rclone

      # Security tools
      john
    ];

    services.flatpak = {
      packages = [
        "org.vinegarhq.Sober"
        "com.bambulab.BambuStudio"
        "com.orcaslicer.OrcaSlicer"
        "com.modrinth.ModrinthApp"
        "org.prismlauncher.PrismLauncher"
        # Native Rust/egui Discord client (cz.viceverse.serein). Not on
        # Flathub -- installed from ViceVerse's own flatpakref, which also
        # carries its repo's Url= so nix-flatpak can add that remote itself.
        # Logs in via its own webview and keeps the account token in the
        # Secret Service keyring, not through Discord's OAuth/bot API --
        # chosen deliberately over the official Electron client and over
        # Vesktop-style mods. Re-run `nix-prefetch-url` on the flatpakref
        # URL below if this sha256 ever goes stale.
        {
          flatpakref = "https://viceverse-cz.github.io/Serein/flatpak/serein.flatpakref";
          sha256 = "1ya81bdniq4rr0cn0cqs7qygxkrx9li9bwd7ycj50gmx34gnb9wn";
        }
      ];

      # ~/server is a link to the sshfs mount under /run/user
      # (home/server-mount.nix), which the sandbox cannot see unless it is
      # shared: without this the slicers' file pickers show a dead link.
      overrides = {
        "com.bambulab.BambuStudio".Context.filesystems = [ "xdg-run/server" ];
        "com.orcaslicer.OrcaSlicer".Context.filesystems = [ "xdg-run/server" ];
      };
    };

    # See apps/desktop-entries.nix on why the variable is needed.
    programs.zsh.shellAliases.orcaslicer = "env WEBKIT_DISABLE_DMABUF_RENDERER=1 flatpak run com.orcaslicer.OrcaSlicer";

    # "Open in Bambu Studio" links (Printables, MakerWorld) open in OrcaSlicer,
    # whose binary handles bambustudio:// itself.
    xdg.mimeApps.defaultApplications."x-scheme-handler/bambustudio" = [
      "com.orcaslicer.OrcaSlicer.desktop"
    ];

    # Chromium "install as app" sites (home/chromium.nix).
    coel.webapps = {
      slack = {
        name = "Slack";
        url = "https://app.slack.com/client/T0A6685TESC/";
        icon = ../../assets/webapp-icons/slack.png;
      };
      whatsapp = {
        name = "WhatsApp Web";
        url = "https://web.whatsapp.com/";
        icon = ../../assets/webapp-icons/whatsapp.png;
      };
      groupme = {
        name = "GroupMe";
        url = "https://web.groupme.com/";
        icon = ../../assets/webapp-icons/groupme.png;
      };
      onshape = {
        name = "Onshape";
        url = "https://cad.onshape.com/";
        icon = ../../assets/webapp-icons/onshape.png;
        hosts = [ "cad.onshape.com" ];
      };
    };
  };
}
