# Tweaks that only make sense on this machine (drivers, udev rules, firmware).
# See hosts/coelos/hardware.nix for examples. Fine to leave empty.
{ ... }:

{
  imports = [ ./hardware-configuration.nix ];
}
