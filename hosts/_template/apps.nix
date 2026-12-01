# The apps this machine adds to the shared desktop (terminal, browser, editor,
# file manager and the shell are already there). Optional: delete this file if
# you want nothing extra. hosts/coelos/apps.nix is a full example.
{ host, pkgs, ... }:

{
  environment.systemPackages = [
    # pkgs.vlc
  ];

  # programs.steam.enable = true;
  # virtualisation.libvirtd.enable = true;
  # users.users.${host.user.name}.extraGroups = [ "libvirtd" "dialout" ];

  home-manager.users.${host.user.name} = {
    home.packages = with pkgs; [
      # vscode
      # gimp
    ];

    # services.flatpak.packages = [ "com.spotify.Client" ];

    # coel.webapps.example = {
    #   name = "Example";
    #   url = "https://example.com/";
    #   icon = ../../assets/webapp-icons/example.png;
    # };
  };
}
