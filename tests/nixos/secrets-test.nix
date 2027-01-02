{ pkgs, lib ? pkgs.lib, ... }:

# modules/secrets and the VPN scripts on top of it, in a VM with an emulated TPM: the hardened unit, the real polkit and
# systemd-creds, and a whole coel-vpn-connect against a stand-in openconnect. Polkit answers from a rule instead of a
# finger.
#
#   python3 tests/run.py secrets-vm
let
  # Logs in like the portal (--authenticate), or plays the tunnel (root).
  openconnect = pkgs.writeShellScriptBin "openconnect" ''
    case "$*" in
      *--authenticate*)
        printf 'Password: '; read -r pw
        printf 'Challenge: '; read -r code
        printf '%s\n%s\n' "$pw" "$code" > /tmp/login
        echo "COOKIE='authcookie=1&user=alice'"; echo "HOST='10.9.9.9'" ;;
      *--version*) echo "OpenConnect version v9" ;;
      *) cat > /run/tunnel-cookie
        ${pkgs.iproute2}/bin/ip link add gpd0 type dummy
        ${pkgs.iproute2}/bin/ip addr add 10.9.9.1/32 dev gpd0
        ${pkgs.iproute2}/bin/ip link set gpd0 up
        exec sleep infinity ;;
    esac
  '';
  host = {
    user = { name = "alice"; uid = 1000; };
    vpn = { name = "Test"; portal = "vpn.test"; username = "alice"; routes = [ ]; };
  };
in
{
  name = "secrets";
  node.pkgs = lib.mkForce (pkgs.extend (_: _: { inherit openconnect; }));

  nodes.machine = { config, lib, ... }: {
    imports = [ ../../modules/secrets ../../modules/globalprotect-openconnect.nix ];
    _module.args.host = host;
    virtualisation.tpm.enable = true;
    users.users.alice = { isNormalUser = true; uid = 1000; };
    users.users.mallory = { isNormalUser = true; uid = 1001; };
    environment.systemPackages =
      [ pkgs.python3 pkgs.oath-toolkit ]
      ++ (import ../../home/globalprotect.nix { inherit pkgs lib host; osConfig = config; }).home.packages;
    # /run/approve stands for the finger
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("org.coelos.secrets.") == 0 && subject.user == "alice") {
          try { polkit.spawn(["${pkgs.coreutils}/bin/test", "-e", "/run/approve"]); return polkit.Result.YES; }
          catch (e) { return polkit.Result.NO; }
        }
      });
    '';
    environment.etc."memscan.py".source = ../secrets/memscan.py;
  };

  testScript = ''
    import base64, json
    PASSWORD = "made-up pa$$word 'n more"
    SEED = base64.b32encode(b"Made up seed 9182736").decode()
    STORE = "/var/lib/coel-secrets"

    def alice(command, code=0):
        got, out = machine.execute(f"su - alice -c {json.dumps(command).replace('$', chr(92) + '$')}")
        t.assertEqual(got, code, out)
        return out

    machine.wait_for_unit("sockets.target")
    machine.wait_for_unit("polkit.service")
    machine.succeed(f"cat > /tmp/password <<'X'\n{PASSWORD}\nX\necho {SEED} > /tmp/seed; chmod 644 /tmp/password /tmp/seed")

    with subtest("nothing stored: said without a prompt"):
        t.assertIn("GP_STATUS: no-password", alice("coel-vpn-connect 2>&1", 3))

    with subtest("storing needs approval"):
        alice("coel-vpn-set-password < /tmp/password", 4)
        machine.succeed("touch /run/approve")
        alice("coel-vpn-set-password < /tmp/password")
        shown = alice("coel-vpn-set-mfa-secret < /tmp/seed")
        t.assertRegex(shown, r"^code=\d{6}\n$")

    with subtest("the code is the right one"):
        def ours_and_theirs():
            both = machine.succeed(f"oathtool --totp -b {SEED}; su - alice -c 'coel-secrets get vpn'; oathtool --totp -b {SEED}").splitlines()
            t.assertEqual(both[1:2], [both[1]])
            values = dict(line.split("=", 1) for line in both[1:-1])
            t.assertEqual(values["password"], PASSWORD)
            return values["code"] in (both[0], both[-1])
        t.assertTrue(ours_and_theirs())

    with subtest("no approval: nothing released"):
        machine.succeed("rm /run/approve")
        t.assertEqual(alice("coel-secrets get vpn 2>/dev/null", 4), "")
        t.assertIn("GP_STATUS: not-approved", alice("coel-vpn-connect 2>&1", 6))

    with subtest("a whole connect, after a reboot"):
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("polkit.service")
        machine.succeed("touch /run/approve; loginctl enable-linger alice")
        machine.wait_for_file("/run/user/1000")
        out = alice("XDG_RUNTIME_DIR=/run/user/1000 coel-vpn-connect 2>&1")
        t.assertIn("GP_STATUS: connected", out)
        password, code = machine.succeed("cat /tmp/login").splitlines()
        t.assertEqual(password, PASSWORD)
        t.assertRegex(code, r"^\d{6}$")
        t.assertEqual(machine.succeed("cat /run/tunnel-cookie"), "authcookie=1&user=alice\n")
        alice("coel-vpn-disconnect")

    with subtest("no copy of the secrets stays in the service's memory"):
        b64 = lambda text: base64.b64encode(text.encode()).decode()
        alice("coel-secrets get vpn")
        pid = machine.succeed("systemctl show -p MainPID --value coel-secrets").strip()
        found = json.loads(machine.succeed(f"python3 /etc/memscan.py {pid} org.coelos.secrets {b64(PASSWORD)} {b64('Made up seed 9182736')} {b64(SEED)}"))
        t.assertEqual(found, {"control": True, "found": [0, 0, 0]})

    with subtest("nobody else gets near it"):
        machine.fail("su - mallory -c 'coel-secrets list'")
        alice(f"ls {STORE}", 2)
        t.assertEqual(sorted(machine.succeed(f"stat -c '%U %a' {STORE} {STORE}/*").split("\n")), ["", "root 600", "root 600", "root 700"])
        machine.fail(f"grep -raF -e 'made-up pa' -e {SEED} -e 'Made up seed' {STORE}")
        machine.fail(f"journalctl | grep -F -e 'made-up pa' -e {SEED}")

    with subtest("a planted session file runs nothing as root"):
        machine.succeed("printf '%s\n' \"COOKIE='x'\" 'touch /run/owned' \"HOST='\\$(touch /run/owned)'\" > /tmp/planted; chmod 644 /tmp/planted")
        alice("cp /tmp/planted /run/user/1000/coel-openconnect-luc-session; systemctl start openconnect-luc@1000.service")
        machine.wait_until_fails("systemctl is-active openconnect-luc@1000.service")
        machine.fail("test -e /run/owned")

    print(machine.succeed("systemctl show -p MemoryCurrent -p MemoryPeak coel-secrets"))
    print(machine.succeed("systemd-analyze security --no-pager coel-secrets | tail -1"))

    with subtest("forget"):
        alice("coel-vpn-forget-mfa-secret")
        t.assertEqual(alice("coel-secrets list"), "vpn.password\n")
  '';
}
