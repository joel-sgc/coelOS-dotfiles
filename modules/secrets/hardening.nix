# serviceConfig for a root service that handles secrets encrypted by
# systemd-creds (guard/): no core dumps, no swap, no network, and the TPM as
# the only device.
{
  LimitCORE = 0;
  MemorySwapMax = 0;
  PrivateNetwork = true;
  RestrictAddressFamilies = [ "AF_UNIX" ];
  IPAddressDeny = "any";

  StateDirectoryMode = "0700";
  UMask = "0077";

  CapabilityBoundingSet = "";
  DevicePolicy = "closed";
  DeviceAllow = [ "/dev/tpmrm0 rw" ];
  LockPersonality = true;
  MemoryDenyWriteExecute = true;
  NoNewPrivileges = true;
  PrivateTmp = true;
  ProtectClock = true;
  ProtectControlGroups = true;
  ProtectHome = true;
  ProtectHostname = true;
  ProtectKernelLogs = true;
  ProtectKernelModules = true;
  ProtectKernelTunables = true;
  ProtectSystem = "strict";
  RestrictNamespaces = true;
  RestrictRealtime = true;
  RestrictSUIDSGID = true;
  SystemCallArchitectures = "native";
  SystemCallFilter = [ "@system-service" ];
}
