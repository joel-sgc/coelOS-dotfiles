{
  description = "CoelOS Nix configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # Frozen nixpkgs for hand-vendored/out-of-band packages (Ultraleap, the
    # GlobalProtect FHS env) -- building them from the moving `nixpkgs`
    # input re-unpacks/re-patchelfs them on every `nix flake update`. Bump
    # by hand (expect one rebuild) only when newer libs are actually wanted.
    nixpkgs-pinned.url = "github:NixOS/nixpkgs/2f5a153c270b70cb0f8c11f46d96d6d3bc39f4e3";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Pinned by commit: Zen ships UI changes between releases. Bump on purpose.
    zen-browser = {
      url = "github:youwen5/zen-browser-flake/a2f628a11f83d9d05c90164a52470e558a826d69";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Quick Share (modules/quickshare), patched there. Pinned by commit
    # (release qsd-v0.1.5): review the diff, root scripts included, before bumping.
    quickshare-direct = {
      url = "github:papshmeare/quickshare-direct/34ed9447f175089ec94a87868574f55f024da6d1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-flatpak.url = "github:gmodena/nix-flatpak";

    # Fortnite boot path (hosts/coelos/fortnite.nix). Pinned by commit: it puts
    # code in the boot chain, so review the diff before bumping. Its lanzaboote
    # input is only for its own tests.
    eacnix = {
      url = "github:samos667/eacnix/f9b97b448fa2e8cb806f3ba542bdb75addc94dcb";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.lanzaboote.follows = "";
    };

    # AirDrop (modules/airdrop). Pinned to a release: bump the tag by hand.
    owly = {
      url = "github:t4t5/owly/v0.4.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The Bitwarden extension's protocol (modules/bitwarden-unlock). Pinned by
    # commit: it handles the vault key, so review the diff before bumping.
    bwphone = {
      url = "github:rafiibrahim8/bwphone/9a7a60f1b510ab21ba22a87c01f2b210a03ce3e5";
      flake = false;
    };

    # Declarative per-game Steam config (Proton version, launch options,
    # DLL overrides, mod files). Steam has no home-manager module of its
    # own; this one patches Steam's config files for us. See hosts/coelos/apps/steam.nix.
    steam-config-nix = {
      url = "github:different-name/steam-config-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      nixpkgs,
      nixpkgs-unstable,
      home-manager,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      system = "x86_64-linux"; # for the checks; each host sets its own

      # One system per folder in hosts/ (the folder name is the hostname);
      # folders starting with "_" are templates.
      hostNames = lib.attrNames (
        lib.filterAttrs (n: type: type == "directory" && !lib.hasPrefix "_" n) (builtins.readDir ./hosts)
      );

      mkHost =
        name:
        let
          dir = ./hosts + "/${name}";
          host = import ./lib/host.nix {
            inherit lib name;
            file = dir + "/host.nix";
          };
          pkgsFrom =
            input:
            import input {
              inherit (host) system;
              config.allowUnfree = true;
            };
        in
        lib.nixosSystem {
          inherit (host) system;
          specialArgs = {
            inherit inputs host;
            pkgs-unstable = pkgsFrom nixpkgs-unstable;
            pkgs-pinned = pkgsFrom inputs.nixpkgs-pinned;
          };
          modules = [
            ./configuration.nix
            (dir + "/hardware.nix")
            home-manager.nixosModules.home-manager

            {
              home-manager.useGlobalPkgs = true;
              home-manager.useUserPackages = true;

              home-manager.users.${host.user.name} = import ./home.nix;
              # Also reaches the guest, whose profile shares these modules.
              home-manager.sharedModules = [ { coel.askProxy = lib.mkDefault host.askProxy; } ];

              home-manager.extraSpecialArgs = {
                inherit inputs host;
                pkgs-pinned = pkgsFrom inputs.nixpkgs-pinned;
                pkgs-unstable = pkgsFrom nixpkgs-unstable;
              };
            }
          ]
          ++ lib.optional (builtins.pathExists (dir + "/apps.nix")) (dir + "/apps.nix");
        };
    in
    {
      # Unit tests, run by `nix flake check` or one at a time with
      # `nix build .#checks.x86_64-linux.<name>`. They are the same suites as
      # `python3 tests/run.py <name>` (see tests/README.md); the sandbox gets the
      # interpreter each one needs (Lua 5.5 is the version Hyprland embeds).
      checks.${system} =
        let
          checkPkgs = nixpkgs.legacyPackages.${system};
          suite = name: tools:
            checkPkgs.runCommand "${name}-tests" { nativeBuildInputs = [ checkPkgs.python3 ] ++ tools; } ''
              export PYTHONDONTWRITEBYTECODE=1
              cd ${./.}
              python3 tests/run.py ${name} --nix never > "$TMPDIR/results.txt" || { cat "$TMPDIR/results.txt"; exit 1; }
              cat "$TMPDIR/results.txt"
              cp "$TMPDIR/results.txt" $out
            '';
          filesSuite =
            name: tools:
            (suite name tools).overrideAttrs {
              nativeBuildInputs = [ (checkPkgs.python3.withPackages (p: [ p.pygobject3 ])) ] ++ tools;
              GI_TYPELIB_PATH = lib.makeSearchPath "lib/girepository-1.0" [
                checkPkgs.glib.out
                checkPkgs.gobject-introspection
                checkPkgs.gdk-pixbuf.out
              ];
              XDG_DATA_DIRS = "${checkPkgs.shared-mime-info}/share"; # file types
            };
        in
        {
          hyprland-grid = suite "hyprland-grid" [ checkPkgs.lua5_5 ];
          hyprland-settings = suite "hyprland-settings" [ checkPkgs.lua5_5 ];
          overview-layout = suite "overview-layout" [ checkPkgs.nodejs ];
          desk-layout = suite "desk-layout" [ checkPkgs.nodejs ];
          fingerprint = suite "fingerprint" [ checkPkgs.nodejs ];
          launcher-actions = suite "launcher-actions" [ checkPkgs.nodejs ];
          settings = suite "settings" [ ];
          session-hub-lock = suite "session-hub-lock" [ ];
          share = suite "share" [ checkPkgs.nodejs ];
          share-hub = suite "share-hub" [ ];
          localsend = suite "localsend" [ checkPkgs.openssl ];
          netwatch = suite "netwatch" [ ];
          phone-link = suite "phone-link" [ checkPkgs.util-linux ];
          region-colors = suite "region-colors" [ checkPkgs.nodejs ];
          ask-screen = suite "ask-screen" [ checkPkgs.procps ];
          files-view = suite "files-view" [ checkPkgs.nodejs ];
          # The file helper needs an interpreter with PyGObject, ahead of the plain one.
          files-list = filesSuite "files-list" [ ];
          files-ops = filesSuite "files-ops" [ checkPkgs.curl checkPkgs.libarchive ];
          files-portal = filesSuite "files-portal" [ checkPkgs.dbus ];
          files-devices = filesSuite "files-devices" [ ];
          # the real window on a headless compositor, driven by a virtual mouse
          files-drag = (filesSuite "files-drag" [ checkPkgs.sway-unwrapped checkPkgs.quickshell checkPkgs.wtype ]).overrideAttrs {
            nativeBuildInputs = [
              (checkPkgs.python3.withPackages (p: [ p.pygobject3 p.pywayland ]))
              checkPkgs.sway-unwrapped
              checkPkgs.quickshell
              checkPkgs.wtype
            ];
            FONTCONFIG_FILE = checkPkgs.makeFontsConf { fontDirectories = [ checkPkgs.jetbrains-mono ]; };
            COEL_TEST_WAYLAND_XML = "${checkPkgs.wayland-scanner}/share/wayland/wayland.xml";
            COEL_TEST_POINTER_XML = "${checkPkgs.wlr-protocols}/share/wlr-protocols/unstable/wlr-virtual-pointer-unstable-v1.xml";
          };
          files-apps = filesSuite "files-apps" [ ];
          files-props = filesSuite "files-props" [ ];
          files-git = filesSuite "files-git" [ checkPkgs.git ];
          files-thumbs = filesSuite "files-thumbs" (
            with checkPkgs;
            [
              poppler-utils
              ffmpeg-headless
              ffmpegthumbnailer
              imagemagick
            ]
          );
          files-preview = filesSuite "files-preview" (
            with checkPkgs;
            [
              poppler-utils
              ffmpeg-headless
              ffmpegthumbnailer
              imagemagick
              libarchive
            ]
          );
          # `cargo test` as part of the package builds: the patched library, our backend.
          quickshare-bridge = checkPkgs.callPackage ./modules/quickshare/bridge.nix {
            inherit (inputs) quickshare-direct;
          };
          quickshare = import ./modules/quickshare/package.nix {
            pkgs = checkPkgs;
            inherit (inputs) quickshare-direct;
          };
          # `cargo test`, as part of the package build.
          airdrop-bridge = checkPkgs.callPackage ./modules/airdrop/bridge.nix { inherit (inputs) owly; };
          bitwarden-unlock = checkPkgs.callPackage ./modules/bitwarden-unlock/bridge.nix { inherit (inputs) bwphone; };
          # The real app, in the version hosts/coelos installs.
          bitwarden = (suite "bitwarden" [ ]).overrideAttrs {
            nativeBuildInputs = [
              (checkPkgs.python3.withPackages (p: [ p.dbus-fast ]))
              nixpkgs-unstable.legacyPackages.${system}.bitwarden-desktop
              checkPkgs.xorg-server
              checkPkgs.xwininfo
              checkPkgs.dbus
            ];
            FONTCONFIG_FILE = checkPkgs.makeFontsConf { fontDirectories = [ checkPkgs.jetbrains-mono ]; };
          };
          disk-usage = suite "disk-usage" [ checkPkgs.ncdu ];
          disk-usage-view = suite "disk-usage-view" [ checkPkgs.nodejs ];
          lan = suite "lan" [ ];
          lan-view = suite "lan-view" [ checkPkgs.nodejs ];
          system-job = suite "system-job" [ ];
          system-job-view = suite "system-job-view" [ checkPkgs.nodejs ];
          gcast-castv2 = suite "gcast-castv2" [ checkPkgs.openssl ];
          gcast-discover = suite "gcast-discover" [ ];
          gcast-hls = suite "gcast-hls" [ ];
          airplay-discover = suite "airplay-discover" [ ];
          airplay-engine = suite "airplay-engine" [ ];
          miracast-wfd = suite "miracast-wfd" [ ];
          miracast-profiles = suite "miracast-profiles" [ ];
          miracast-linkd = suite "miracast-linkd" [ ];
          plymouth-boot-sync = suite "plymouth-boot-sync" [ checkPkgs.cpio checkPkgs.zstd checkPkgs.findutils ];
          test-runner = suite "meta" [ ];
        };

      nixosConfigurations = lib.genAttrs hostNames mkHost;
    };
}
