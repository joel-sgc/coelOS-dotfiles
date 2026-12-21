# This laptop (Framework 13, AMD): things that don't apply to other machines.
{ pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/fnlock/nixos/fnlock.nix
    # On trial (started Oct 2026): returns the EC to the patched RW firmware at
    # boot after an EC reset. Each jump is an unclean power-off that counts
    # toward the TPM lockout limit -- see modules/fnlock/README.md. Remove this
    # line to turn it off; the service is a no-op while the EC is already on RW.
    ../../modules/fnlock/nixos/ec-jump-rw.nix
  ];

  boot.initrd.kernelModules = [ "amdgpu" ];

  environment.systemPackages = [ pkgs.framework-tool ];

  # No WWAN/cellular modem on this machine -- ModemManager has nothing to
  # manage ("mmcli -L" reports no modems found), just idles for nothing.
  systemd.services.ModemManager.enable = false;

  # The USB-C hub dongle (VIA hub 2109:0817 + Realtek r8152 Ethernet + card
  # reader) on xhci 0000:c3:00.3 reset itself every ~10 s the moment the Ethernet
  # link carried traffic (kernel: "Tx status -71", then "usb 6-1: reset
  # SuperSpeed USB device"), which kept dropping the shared connection to the
  # Raspberry Pi. Turning USB3 link power management (U1/U2) off on that
  # controller's ports stopped it. Glob so it does not depend on the bus number.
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
}
