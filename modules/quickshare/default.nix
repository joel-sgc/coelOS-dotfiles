# Quick Share: coel-quickshare, the backend of coel-share (modules/share), and
# quickshare-direct's root helpers for the direct link. See README.md.
# Adapted from upstream's NixOS module, which can't be used as is: it has no
# package option (for the patches), runs an always-visible receiver, trusts the
# direct link entirely and changes Bluetooth settings at boot.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.services.quickshare;
  pkg = import ./package.nix { inherit pkgs; inherit (inputs) quickshare-direct; };
  bridge = pkgs.callPackage ./bridge.nix { inherit (inputs) quickshare-direct; };
  port = 46257; # incoming transfers
  upgradePort = 46258; # the move to a faster link

  helper = script: {
    path = with pkgs; [
      iw iproute2 hostapd dnsmasq busybox gawk gnused gnugrep coreutils systemd nftables procps
      config.networking.networkmanager.package
      config.services.firewalld.package
    ];
    serviceConfig = {
      Type = "simple";
      ExecStart = "${pkgs.bash}/bin/bash ${pkg}/libexec/${script}";
      # If the helper dies after leaving the Wi-Fi network, reconnect.
      ExecStopPost = [ "-${pkgs.bash}/bin/sh ${pkg}/libexec/quickshare-reconnect" ];
      RuntimeDirectoryMode = "0750";
    };
  };
in
{
  imports = [ ../share ];

  options.services.quickshare = {
    enable = lib.mkEnableOption "Quick Share sending and receiving";
    user = lib.mkOption { type = lib.types.str; };
    wifiInterface = lib.mkOption { type = lib.types.str; };
  };

  config = lib.mkIf cfg.enable {
    services.coel-share = {
      enable = true;
      backends.quickshare = [
        "${pkgs.coreutils}/bin/env"
        "QSD_BWU_PORT=${toString upgradePort}"
        "${bridge}/bin/coel-quickshare"
        "--port"
        (toString port)
      ];
    };

    environment.systemPackages = [ pkg ]; # `quickshare-direct`, for debugging

    # Root helpers, started on demand by the receiver / sender.
    systemd.services.quickshare-ap = lib.recursiveUpdate (helper "quickshare-ap") {
      description = "Temporary direct Wi-Fi link for Quick Share transfers";
      environment = { QS_STA = cfg.wifiInterface; QS_AP = "ap0"; QS_GROUP = "users"; QS_MODE = "p2p"; QS_SINGLE_CHANNEL = "auto"; };
      serviceConfig.RuntimeDirectory = "quickshare";
    };
    systemd.services.quickshare-join = lib.recursiveUpdate (helper "quickshare-join") {
      description = "Join a phone's Wi-Fi Direct group for a Quick Share transfer";
      environment = { QS_STA = cfg.wifiInterface; QS_CLI = "qsc0"; QS_USER = cfg.user; QS_SINGLE_CHANNEL = "auto"; };
      serviceConfig.RuntimeDirectory = "quickshare-join";
    };

    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        var unit = action.lookup("unit"), verb = action.lookup("verb");
        // The backend runs outside a login session (a user service), so no
        // `subject.local` here.
        if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "${cfg.user}" &&
            (((unit == "quickshare-ap.service" || unit == "quickshare-join.service") &&
              (verb == "start" || verb == "stop")) ||
             (unit == "quickshare-bt-connectable.service" && verb == "start"))) {
          return polkit.Result.YES;
        }
      });
    '';

    # NetworkManager stays off the link interfaces, and wpa_supplicant isn't
    # restarted (dropping Wi-Fi) when they appear.
    networking.networkmanager.unmanaged =
      [ "interface-name:ap0" "interface-name:qsc0" "interface-name:p2p-${cfg.wifiInterface}-*" ];
    services.udev.extraRules = lib.mkAfter ''
      ACTION=="add|remove", SUBSYSTEM=="net", KERNEL=="ap0", RUN="${pkgs.coreutils}/bin/true"
      ACTION=="add|remove", SUBSYSTEM=="net", KERNEL=="qsc0", RUN="${pkgs.coreutils}/bin/true"
      ACTION=="add|remove", SUBSYSTEM=="net", KERNEL=="p2p-${cfg.wifiInterface}-*", RUN="${pkgs.coreutils}/bin/true"
    '';

    # Same network: open everywhere, but only listened on while visible.
    networking.firewall.allowedTCPPorts = [ port upgradePort ];
    # The direct link: the helper puts its interface here while it exists.
    services.firewalld.zones.quickshare = {
      services = [ "dhcp" ]; # we hand the phone its address
      ports = map (p: { protocol = "tcp"; port = p; }) [ port upgradePort ];
    };

    hardware.wirelessRegulatoryDatabase = true;

    # Lets phones connect over Bluetooth and speeds up LE sends. The backend
    # starts it when it becomes visible; it lasts until Bluetooth restarts.
    systemd.services.quickshare-bt-connectable = {
      description = "Make Bluetooth connectable (Quick Share)";
      after = [ "bluetooth.service" ];
      wants = [ "bluetooth.service" ];
      path = with pkgs; [ bluez coreutils ];
      environment.QS_LE_CONN_INTERVAL = "6 12";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/sh ${pkg}/libexec/quickshare-bt-setup";
      };
    };
  };
}
