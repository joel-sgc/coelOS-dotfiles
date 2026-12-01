{ ... }:

# Flatpak itself. Which apps are installed is per host
# (hosts/<name>/apps.nix: services.flatpak.packages).
{
  services.flatpak = {
    enable = true;

    # Automatically update flatpaks when you rebuild your system
    update.onActivation = true;
  };
}
