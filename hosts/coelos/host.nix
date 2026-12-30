# This machine's settings. Every option and its default: lib/host.nix.
{
  stateVersion = "26.05";

  user = {
    name = "joelsgc";
    description = "JoelSGC";
  };

  git = {
    name = "joel-sgc";
    email = "joeloultook@gmail.com";
  };

  region.timeZone = "America/Chicago";

  wifiInterface = "wlp1s0";

  features = {
    sshServer = true;
    guest = true;
    miracast = true;
    gcast = true;
    airplay = true;
    airdrop = true;
    localsend = true;
    quickshare = true;
    tailscale = true;
    vpn = true;
    serverMount = true;
  };

  tailscale = {
    ssh = true;
    acceptRoutes = true;
    exitNode = "100.98.151.60"; # jsgc-server
  };

  vpn = {
    name = "LUC";
    portal = "secureaccess.luc.edu";
    # The login is read from ~/.config/coel/vpn-username, not kept here.
    # 147.126.0.0/16 is LUC's public block (IP-gated library resources etc.).
    routes = [
      "10.0.0.0/8"
      "147.126.0.0/16"
    ];
  };

  phone.sshKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIINVGI473xFjWn5U2KDYXF+HRdEMKIZnyVfVzVYhJBPy coel-launcher"
  ];

  serverMount = {
    remote = "sftp@jsgc-server:/upload";
    identityFile = "id_ed25519_coelos_server";
  };

  server = {
    sshHost = "server";
    name = "jsgc-server";
  };

  askProxy = "http://jsgc-server:3128";
}
