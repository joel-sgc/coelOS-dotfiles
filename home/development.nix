{ pkgs, ... }:

# The shared minimum: git, and python3 (the panel's helper scripts call it).
# Compilers, SDKs and IDEs are per host (hosts/<name>/apps.nix).
{
  imports = [ ./git.nix ];

  home.packages = [ pkgs.python3 ];
}
