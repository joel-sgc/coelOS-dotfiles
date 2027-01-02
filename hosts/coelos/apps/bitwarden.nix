# The user's half of fingerprint unlock for the Bitwarden browser extension;
# the service itself is modules/bitwarden-unlock.
{ lib, osConfig, ... }:

let
  service = osConfig.services.coel-bitwarden-unlock;
in
lib.mkIf service.enable {
  # Which program Zen starts.
  home.file.".mozilla/native-messaging-hosts/com.8bit.bitwarden.json" = {
    source = service.manifest;
    force = true;
  };

  # `coel-bitwarden-unlock setup` needs one run of Bitwarden's desktop app,
  # which would then start itself at every login.
  xdg.configFile."autostart/bitwarden.desktop" = {
    text = "[Desktop Entry]\nType=Application\nName=Bitwarden\nHidden=true\n";
    force = true;
  };
}
