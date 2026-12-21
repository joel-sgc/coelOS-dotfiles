{ config, pkgs, lib, ... }:

{
  # Battery/power notifications; a full DE provides this for free, bare
  # Hyprland doesn't.
  services.poweralertd.enable = true;
  # This Framework laptop exposes its one charger as *two* UPower
  # line-power devices, so every plug/unplug fires three Notify calls for
  # one physical event. "-i line power" drops both line-power alerts,
  # leaving just the battery one (which already conveys plug state + %);
  # low-battery warnings are a different message on the same device type,
  # so they're unaffected.
  services.poweralertd.extraArgs = [ "-i" "line power" ];

  # Same fix as home/udiskie.nix: this module hardcodes
  # graphical-session.target rather than respecting wayland.systemd.target,
  # so it's overridden to follow Hyprland's session target.
  systemd.user.services.poweralertd = {
    Unit = {
      After = lib.mkForce [ config.wayland.systemd.target ];
      PartOf = lib.mkForce [ config.wayland.systemd.target ];
    };
    Install.WantedBy = lib.mkForce [ config.wayland.systemd.target ];
  };
}
