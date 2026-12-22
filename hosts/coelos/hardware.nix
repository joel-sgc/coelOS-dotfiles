# This laptop (Framework 13, AMD): things that don't apply to other machines.
{ pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/fnlock/nixos/fnlock.nix
    # On trial: returns the EC to the patched RW firmware at boot after an EC
    # reset. Each jump counts toward the TPM lockout limit (modules/fnlock/
    # README.md). Remove this line to turn it off.
    ../../modules/fnlock/nixos/ec-jump-rw.nix
  ];

  boot.initrd.kernelModules = [ "amdgpu" ];

  environment.systemPackages = [ pkgs.framework-tool ];

  # No WWAN/cellular modem on this machine -- ModemManager has nothing to
  # manage ("mmcli -L" reports no modems found), just idles for nothing.
  systemd.services.ModemManager.enable = false;

  # The USB-C hub dongle on xhci 0000:c3:00.3 reset itself every ~10s once
  # the Ethernet link carried traffic ("Tx status -71", then a SuperSpeed
  # reset), dropping the shared connection to the Raspberry Pi. Turning off
  # USB3 link power management (U1/U2) on that controller's ports fixed it.
  # Glob so it doesn't depend on the bus number.
  systemd.tmpfiles.rules = [
    "w /sys/bus/pci/devices/0000:c3:00.3/usb*/*-0:1.0/usb*-port*/usb3_lpm_permit - - - - 0"
  ];

  services.udev.extraRules = ''
    # Dolphin lists both the raw LUKS container partition ("Encrypted Drive",
    # nvme0n1p2/p3) and the unlocked mapping on top of it ("Internal Drive",
    # dm-0/dm-1) -- the same storage twice. Hide the raw containers (matched by
    # the LUKS UUIDs from hardware-configuration.nix) from UDisks/Solid; the
    # unlocked volumes stay visible and nothing about unlocking/mounting changes.
    ENV{ID_FS_TYPE}=="crypto_LUKS", ENV{ID_FS_UUID}=="e5e26cad-5394-4351-a7b4-d2f44f8f4972", ENV{UDISKS_PRESENTATION_HIDE}="1", ENV{UDISKS_IGNORE}="1"
    ENV{ID_FS_TYPE}=="crypto_LUKS", ENV{ID_FS_UUID}=="2ad05545-2e7b-4191-93ad-3f654549bb9d", ENV{UDISKS_PRESENTATION_HIDE}="1", ENV{UDISKS_IGNORE}="1"
  '';

  # The MT7925's AP vif (configuration.nix's "hs0" udev rule, for the hotspot)
  # shares phy0's PCI path with the real station interface, so both compute
  # the same path-derived name ("wlp1s0"). Pinning the station vif's Name=
  # below isn't enough on its own: hs0 still registers "wlp1s0" as an
  # *altname* from that same path policy (altnames share the name
  # namespace), and whichever of the two interfaces processes first claims
  # it -- so the station vif's rename silently loses the race and falls
  # back to the kernel's raw "wlan0", breaking anything pinned to
  # host.wifiInterface. Fix: stop hs0 from registering the path-based
  # altname at all (it already gets its real name explicitly from the `iw`
  # command, so it never needed one), freeing "wlp1s0" for the station vif's
  # Name= to actually apply.
  systemd.network.links."10-wifi-station" = {
    matchConfig.PermanentMACAddress = "46:0f:b4:f8:2f:db";
    linkConfig.Name = "wlp1s0";
  };

  systemd.network.links."10-wifi-hotspot" = {
    matchConfig.PermanentMACAddress = "44:0f:b4:f8:2f:db";
    linkConfig = {
      Name = "hs0";
      AlternativeNamesPolicy = "database mac";
    };
  };
}
