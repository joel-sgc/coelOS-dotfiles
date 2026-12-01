{ config, pkgs, lib, ... }:

let
  # Chromium "install as app" sites, declared per host (coel.webapps in
  # hosts/<name>/apps.nix) instead of installed by hand.
  # Written straight to $XDG_DATA_HOME/applications via home.file rather than
  # xdg.desktopEntries, for the same ordering reason as home/desktop-entries.nix.
  # --app=URL (not --app-id) so nothing depends on PWA state in the profile.
  webapps = config.coel.webapps;


  mkWebapp =
    id: app:
    pkgs.makeDesktopItem {
      name = "webapp-${id}";
      desktopName = app.name;
      exec = "chromium --class=webapp-${id} --app=${app.url}";
      icon = app.icon;
      categories = [ "Network" ];
      startupNotify = true;
      extraConfig.StartupWMClass = "webapp-${id}";
    };

  # xdg has no "open this URL pattern in that app", only per-scheme
  # defaults. So http/https go to this router (home/mimeapps.nix), which
  # sends a webapp's hosts to its window and everything else to Zen, the
  # real default browser.
  urlRouter = pkgs.writeShellApplication {
    name = "coel-url-router";
    text = ''
      case "$1" in
      ${lib.concatStringsSep "\n" (
        lib.concatLists (
          lib.mapAttrsToList (
            id: app:
            map (
              h: ''https://${h}|https://${h}/*) exec ${pkgs.chromium}/bin/chromium --class=webapp-${id} --app="$1" ;;''
            ) app.hosts
          ) webapps
        )
      )}
      *) exec zen "$@" ;;
      esac
    '';
  };

  urlRouterEntry = pkgs.makeDesktopItem {
    name = "coel-url-router";
    desktopName = "URL Router";
    exec = "${urlRouter}/bin/coel-url-router %u";
    noDisplay = true;
    mimeTypes = [
      "x-scheme-handler/http"
      "x-scheme-handler/https"
    ];
  };
in
{
  options.coel.webapps = lib.mkOption {
    default = { };
    description = "Sites to install as Chromium apps. With none, Chromium is not installed.";
    type = lib.types.attrsOf (lib.types.submodule {
      options = {
        name = lib.mkOption { type = lib.types.str; };
        url = lib.mkOption { type = lib.types.str; };
        icon = lib.mkOption { type = lib.types.path; };
        hosts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Links to these hosts, clicked anywhere, open in this app.";
        };
      };
    });
  };

  config.home.file = lib.mapAttrs' (id: app: {
    name = ".local/share/applications/webapp-${id}.desktop";
    value.source = "${mkWebapp id app}/share/applications/webapp-${id}.desktop";
  }) webapps // {
    ".local/share/applications/coel-url-router.desktop".source =
      "${urlRouterEntry}/share/applications/coel-url-router.desktop";
  };

  config.programs.chromium = lib.mkIf (webapps != { }) {
    enable = true;
    package = pkgs.chromium;

    # No commandLineArgs for Wayland: nixpkgs' chromium wrapper already
    # switches to the native Wayland backend when NIXOS_OZONE_WL is set,
    # which home.nix sets globally.

    # Same pair as home/zen-browser.nix. Find IDs in the Chrome Web Store URL.
    # These are dropped in ~/.config/chromium/External Extensions/ and get
    # offered for install on the next launch (Chromium asks you to enable
    # them once from the toolbar menu).
    extensions = [
      # uBlock Origin *Lite*, not classic uBlock Origin: Chromium dropped
      # Manifest V2 entirely (we're on 150), and classic uBO is MV2 only,
      # so it would silently fail to load.
      { id = "ddkjiahejlhfcafbddmgiahcphecmpfh"; } # uBlock Origin Lite
      { id = "nngceckbapebfimnlniiiahkandclblb"; } # Bitwarden
    ];
  };
}
