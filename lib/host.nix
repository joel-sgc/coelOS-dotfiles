# Loads hosts/<name>/host.nix over the defaults below. These are every setting
# a host can have; a key that isn't listed here is an error, so typos fail the
# build instead of being silently ignored.
#
# The defaults are what a fork gets: nothing personal, optional features off.
{ lib, name, file }:

let
  # null = must be set by the host.
  defaults = {
    system = "x86_64-linux";
    stateVersion = null; # the NixOS release first installed on this machine

    user = {
      name = null; # use your existing account name, or set a password for the new one
      uid = 1000;
      description = "";
      # Lets you (and the wheel group) change Nix daemon settings: root-equivalent.
      nixTrusted = false;
    };

    # Empty = leave git unconfigured.
    git = { name = ""; email = ""; };

    region = {
      timeZone = "UTC";
      locale = "en_US.UTF-8";
      keyboard = { layout = "us"; variant = ""; };
    };

    # `ip link` shows it. Needed by miracast and quickshare.
    wifiInterface = "";

    features = {
      sshServer = false;
      guest = false; # passwordless guest account on the login screen
      miracast = false;
      gcast = false;
      airplay = false;
      airdrop = false;
      localsend = false;
      quickshare = false;
      tailscale = false; # configured below
      vpn = false; # GlobalProtect, configured below
      serverMount = false; # configured below
    };

    localsendName = "CoelOS";

    tailscale = {
      ssh = false;
      acceptRoutes = false;
      exitNode = ""; # IP, MagicDNS name or node ID; empty = none
    };

    # The phone launcher's link to this machine (modules/phone-link): public keys that may run
    # coel-phone (status, lock, ring, clip) over SSH and nothing else. Needs features.sshServer.
    phone = {
      sshKeys = [ ]; # e.g. "ssh-ed25519 AAAA... coel-launcher"; empty = off
      # OpenSSH also listens here. Tailscale SSH (tailscale.ssh) takes over port 22 on the tailnet
      # address, so the phone cannot reach OpenSSH, and its key, there.
      sshPort = 2222;
    };

    vpn = {
      name = ""; # shown in keyring labels
      portal = "";
      username = ""; # empty = read ~/.config/coel/vpn-username (keeps it out of git)
      routes = [ ]; # ranges that go through the VPN even with a Tailscale exit node
    };

    serverMount = {
      remote = ""; # sshfs source, e.g. "user@host:/path"; mounted at ~/server
      identityFile = "id_ed25519"; # file name in ~/.ssh
    };

    # The desktop's server card: CPU, RAM and disk over ssh. Empty = no card.
    server = {
      sshHost = ""; # an alias in ~/.ssh/config, or user@host
      name = ""; # shown on the card; defaults to sshHost
    };

    # HTTP proxy for coel-ask-screen; empty = connect directly.
    askProxy = "";
  };

  merge = path: base: over:
    let
      unknown = lib.subtractLists (lib.attrNames base) (lib.attrNames over);
    in
    if unknown != [ ] then
      throw "hosts/${name}/host.nix: unknown setting `${path}${lib.head unknown}` (see lib/host.nix)"
    else
      lib.mapAttrs (
        k: v:
        let
          set = over.${k} or v;
        in
        if lib.isAttrs v then
          merge "${path}${k}." v (over.${k} or { })
        else if set == null then
          throw "hosts/${name}/host.nix: `${path}${k}` must be set"
        else
          set
      ) base;

  host = merge "" defaults (import file);

  need = cond: msg: lib.assertMsg cond "hosts/${name}/host.nix: ${msg}";
  f = host.features;
in
assert need (!(f.miracast || f.quickshare) || host.wifiInterface != "")
  "features.miracast and features.quickshare need wifiInterface";
assert need (!f.vpn || host.vpn.portal != "")
  "features.vpn needs vpn.portal";
assert need (!f.serverMount || host.serverMount.remote != "")
  "features.serverMount needs serverMount.remote";
host // { inherit name; }
