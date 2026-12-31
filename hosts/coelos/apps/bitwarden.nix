# Fingerprint unlock for the Bitwarden browser extension. By default through
# Bitwarden's desktop app, kept running in the tray: extension -> this app ->
# polkit prompt. The package itself is in ../apps.nix. With
# services.coel-bitwarden-unlock on (modules/bitwarden-unlock), that service
# answers instead and the app no longer starts by itself.
{
  config,
  lib,
  osConfig,
  pkgs,
  pkgs-unstable,
  ...
}:

let
  service = osConfig.services.coel-bitwarden-unlock;
in
{
  # Zen looks for native messaging hosts in here. The app writes its own
  # manifest on every start, but only if the folder already exists.
  home.file.".mozilla/.keep".text = "";

  # Both replace files the app wrote: which program Zen starts, and the app's
  # own start at login.
  home.file.".mozilla/native-messaging-hosts/com.8bit.bitwarden.json" = lib.mkIf service.enable {
    source = service.manifest;
    force = true;
  };
  xdg.configFile."autostart/bitwarden.desktop" = lib.mkIf service.enable {
    text = "[Desktop Entry]\nType=Application\nName=Bitwarden\nHidden=true\n";
    force = true;
  };

  # The name matters. The app's "Start automatically on login" is on by
  # default and writes ~/.config/autostart/bitwarden.desktop with a fixed store
  # path; systemd generates a unit from it under this same name, which this one
  # overrides. Under another name both would run, and the second start pops the
  # window up at login.
  systemd.user.services."app-bitwarden@autostart" = lib.mkIf (!service.enable) {
    Unit = {
      Description = "Bitwarden, in the tray for browser fingerprint unlock";
      After = [ config.wayland.systemd.target ];
      PartOf = [ config.wayland.systemd.target ];
      # Restarting it drops the unlocked vault key, so a rebuild that updates
      # it would ask for the master password again. Updates wait for a login.
      X-SwitchMethod = "keep-old";
    };
    Service = {
      # Started before the panel, it never gets a tray icon. The "-" lets it
      # start anyway if no panel shows up.
      ExecStartPre = "-${pkgs.glib}/bin/gdbus wait --session --timeout 30 org.kde.StatusNotifierWatcher";
      ExecStart = "${pkgs-unstable.bitwarden-desktop}/bin/bitwarden --autostart"; # starts hidden
      Restart = "on-failure";
    };
    Install.WantedBy = [ config.wayland.systemd.target ];
  };
}
