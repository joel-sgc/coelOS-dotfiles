{ pkgs, bwphone, ... }:

# modules/bitwarden-unlock in a VM with an emulated TPM: the hardened unit, the real polkit and systemd-creds, and who
# may use the socket. The stand-in extension is bitwarden_unlock/host.py. Polkit answers from a rule instead of a finger;
# the prompt itself is the shell's (home/quickshell/Polkit.qml).
#
#   python3 tests/run.py bitwarden-unlock-vm
{
  name = "bitwarden-unlock";

  nodes.machine = { config, ... }: {
    imports = [ ../../modules/bitwarden-unlock ];
    _module.args.inputs = { inherit bwphone; };
    services.coel-bitwarden-unlock = { enable = true; user = "alice"; };
    virtualisation.tpm.enable = true;
    users.users.alice = { isNormalUser = true; uid = 1000; extraGroups = [ "wheel" ]; };
    security.sudo.wheelNeedsPassword = false;
    users.users.mallory = { isNormalUser = true; uid = 1001; };
    environment.systemPackages = [ pkgs.expect (pkgs.python3.withPackages (p: [ p.cbor2 p.cryptography ])) ];
    # /tmp/approve stands for the finger
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("org.coelos.bitwarden-unlock.") == 0 && subject.user == "alice") {
          try { polkit.spawn(["${pkgs.coreutils}/bin/test", "-e", "/run/approve"]); return polkit.Result.YES; }
          catch (e) { return polkit.Result.NO; }
        }
      });
    '';
    environment.etc."data.json".source = ../../modules/bitwarden-unlock/bridge/tests/data.json;
    environment.etc."setup.exp".text = ''
      set timeout 60
      spawn coel-bitwarden-unlock setup 6e5f3b2a-0c1d-4e8f-9a7b-112233445566 --data /etc/data.json
      expect "master password: "
      send "correct horse \u00fc 1\r"
      expect "Done." {} timeout {exit 1} eof {exit 1}
    '';
    environment.etc."memscan.py".text = ''
      import base64, json, sys
      b64 = sys.argv[2].encode(); raw = base64.b64decode(b64)
      pid, data = sys.argv[1], b""
      for line in open(f"/proc/{pid}/maps"):
          span, perms = line.split()[:2]
          if perms[0] != "r" or "[v" in line: continue
          start, end = (int(x, 16) for x in span.split("-"))
          with open(f"/proc/{pid}/mem", "rb", 0) as mem:
              mem.seek(start)
              try: data += mem.read(end - start) + b"|"
              except OSError: pass
      pieces = lambda k: sum(data.count(k[i:i + 16]) for i in range(0, len(k) - 15, 8))
      print(json.dumps({"control": b"org.coelos.bitwarden-unlock.unlock" in data, "raw": pieces(raw), "base64": pieces(b64)}))
    '';
    environment.etc."host.py".source = ../bitwarden_unlock/host.py;
  };

  testScript = ''
    import base64, hashlib, json
    USER = "6e5f3b2a-0c1d-4e8f-9a7b-112233445566"
    KEY = base64.b64encode(hashlib.sha512(b"made up").digest()).decode()
    SETUP_KEY = base64.b64encode(bytes(range(64))).decode()  # in data.json
    STORE = "/var/lib/coel-bitwarden-unlock"

    def ask(kind, who="alice"):
        out = machine.succeed(f"su {who} -c 'python3 /etc/host.py coel-bitwarden-unlock {kind} {USER}'")
        return json.loads(out)

    machine.wait_for_unit("sockets.target")
    machine.wait_for_unit("polkit.service")
    t.assertEqual(ask("GetBiometricsStatus"), {"Ok": "NotEnabled"})

    machine.succeed(f"echo {KEY} | coel-bitwarden-unlock enroll {USER}")
    t.assertEqual(machine.succeed("coel-bitwarden-unlock list").strip(), USER)
    t.assertEqual(ask("GetBiometricsStatus"), {"Ok": "Available"})

    with subtest("no approval, no key"):
        t.assertEqual(ask("UnlockBiometrics"), {"Ok": {"user_key": None}})

    with subtest("approved"):
        machine.succeed("touch /run/approve")
        t.assertEqual(ask("UnlockBiometrics"), {"Ok": {"user_key": KEY}})
        t.assertEqual(ask("AuthenticateBiometrics"), {"Ok": True})

    with subtest("no copy of the key stays in the service's memory"):
        # Any 16 bytes of it, raw or base64. The action's name is in there for sure: proof that the scan works.
        found = json.loads(machine.succeed(f"python3 /etc/memscan.py $(systemctl show -p MainPID --value coel-bitwarden-unlock) {KEY}"))
        t.assertEqual(found, {"control": True, "raw": 0, "base64": 0})

    with subtest("the key survives a reboot, without anyone enrolling again"):
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("polkit.service")
        machine.succeed("touch /run/approve")
        t.assertEqual(ask("UnlockBiometrics"), {"Ok": {"user_key": KEY}})

    with subtest("nobody else gets near it"):
        machine.fail(f"su mallory -c 'python3 /etc/host.py coel-bitwarden-unlock GetBiometricsStatus {USER}'")
        machine.fail(f"su alice -c 'cat {STORE}/*'")
        machine.fail(f"su alice -c 'ls {STORE}'")
        machine.fail(f"grep -raF {KEY[:40]} {STORE}")
        machine.fail(f"journalctl | grep -F {KEY[:40]}")

    print(machine.succeed("systemctl show -p MemoryCurrent -p MemoryPeak coel-bitwarden-unlock"))
    print(machine.succeed("systemd-analyze security --no-pager coel-bitwarden-unlock | tail -1"))

    with subtest("forget"):
        machine.succeed(f"coel-bitwarden-unlock forget {USER}")
        t.assertEqual(ask("GetBiometricsStatus"), {"Ok": "NotEnabled"})

    with subtest("setup by the user, from the master password, through sudo"):
        # Planted ahead in the user's PATH, which sudo keeps: must never run.
        machine.succeed("mkdir /tmp/evil; chmod 777 /tmp/evil")
        machine.succeed("for p in sudo systemd-creds; do printf '#!/bin/sh\ntouch /tmp/evil/ran\n' > /tmp/evil/$p; chmod 755 /tmp/evil/$p; done")
        machine.succeed("su alice -c 'PATH=/tmp/evil:$PATH LANG=C.UTF-8 expect /etc/setup.exp'")
        machine.fail("test -e /tmp/evil/ran")
        t.assertEqual(machine.succeed(f"stat -c '%U %a' {STORE} {STORE}/*").split(), ["root", "700", "root", "600"])
        t.assertEqual(ask("UnlockBiometrics"), {"Ok": {"user_key": SETUP_KEY}})
  '';
}
