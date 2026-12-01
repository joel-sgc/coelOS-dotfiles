{ pkgs, lib, host, ... }:

{
  programs.gh = {
    enable = true;
    settings = {
      git_protocol = "https"; # Tells gh to use HTTPS instead of SSH
    };
  };

  programs.git = {
    enable = true;
    settings = {
      credential.helper = "${pkgs.gh}/bin/gh auth git-credential";
    }
    // lib.optionalAttrs (host.git.name != "") {
      user = { inherit (host.git) name email; };
    };
  };
}
