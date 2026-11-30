# Hardware trial of quickshare-direct (README.md). Nothing here starts by itself.
# Adapted from upstream's NixOS module, which can't be used as is: it has no
# package option (for the patch), autostarts an always-visible receiver, trusts
# the direct link entirely and changes Bluetooth settings at boot.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  cfg = config.services.quickshare-trial;
  pkg = import ./package.nix { inherit pkgs; inherit (inputs) quickshare-direct; };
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
  options.services.quickshare-trial = {
    enable = lib.mkEnableOption "the quickshare-direct hardware trial";
    user = lib.mkOption { type = lib.types.str; };
    wifiInterface = lib.mkOption { type = lib.types.str; };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ pkg ];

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
        if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "${cfg.user}" &&
            subject.local && (unit == "quickshare-ap.service" || unit == "quickshare-join.service") &&
            (verb == "start" || verb == "stop")) {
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

    # Same network: open everywhere, but only listened on while the receiver runs.
    networking.firewall.allowedTCPPorts = [ port upgradePort ];
    # The direct link: the helper puts its interface here while it exists.
    services.firewalld.zones.quickshare = {
      services = [ "dhcp" ]; # we hand the phone its address
      ports = map (p: { protocol = "tcp"; port = p; }) [ port upgradePort ];
    };

    hardware.wirelessRegulatoryDatabase = true;

    # Lets phones connect over Bluetooth and speeds up LE sends. Started by hand
    # for the trial; it lasts until Bluetooth restarts or a reboot.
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

    # The receiver: visible to everyone for as long as it runs.
    #   systemctl --user start|stop quickshare-direct
    systemd.user.services.quickshare-direct = {
      description = "Quick Share receiver (trial)";
      unitConfig.ConditionUser = cfg.user;
      path = with pkgs; [ libnotify xdg-utils wl-clipboard networkmanager systemd ];
      environment = {
        QSD_PORT = toString port;
        QSD_BWU_PORT = toString upgradePort;
        QSD_DIR = "%h/Downloads/QuickShare-trial";
      };
      serviceConfig.ExecStart = "${pkg}/bin/quickshare-direct";
    };
  };
}
