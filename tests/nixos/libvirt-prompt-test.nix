{ ... }:

# Managing system VMs without being in the libvirtd group (which is root without a prompt): libvirt must ask through
# polkit, work once approved, and say so when it was not.
#
#   python3 tests/run.py libvirt-prompt-vm
{
  name = "libvirt-prompt";

  nodes.machine = {
    virtualisation.libvirtd.enable = true;
    security.polkit.enable = true;
    users.users.alice = { isNormalUser = true; password = "made-up"; extraGroups = [ "wheel" ]; };
  };

  testScript = ''
    LIST = "virsh -c qemu:///system list --all"
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("libvirtd.socket")

    with subtest("nobody there to ask: an error, not silence"):
        code, out = machine.execute(f"su - alice -c '{LIST}' < /dev/null 2>&1")
        print(out)
        t.assertNotEqual(code, 0)
        t.assertIn("authentication", out)

    machine.wait_until_tty_matches("1", "login: ")
    machine.send_chars("alice\n")
    machine.wait_until_tty_matches("1", "Password: ")
    machine.send_chars("made-up\n")
    machine.wait_until_succeeds("pgrep -u alice bash")

    def try_with(password, name):
        machine.send_chars("clear\n")
        machine.sleep(2)  # an older "Password:" must be off the screen
        machine.send_chars(f"{LIST} > /tmp/{name} 2>&1; echo $? > /tmp/{name}.code\n")
        machine.wait_until_tty_matches("1", r"(?s)AUTHENTICATING FOR org.libvirt.unix.manage.*Password: ")
        machine.sleep(1)
        machine.send_chars(password + "\n")
        machine.wait_for_file(f"/tmp/{name}.code")
        machine.wait_until_succeeds(f"test -s /tmp/{name}.code")
        out = machine.succeed(f"cat /tmp/{name}")
        print(out)
        return int(machine.succeed(f"cat /tmp/{name}.code")), out

    with subtest("refused: an error, not silence"):
        code, out = try_with("wrong", "refused")
        t.assertNotEqual(code, 0)
        t.assertIn("error: failed to connect to the hypervisor", out)

    with subtest("unanswered: libvirt gives up after about 30 seconds, with an error"):
        machine.send_chars(f"clear; {LIST} > /tmp/waited 2>&1; echo $? > /tmp/waited.code\n")
        machine.wait_until_succeeds("test -s /tmp/waited.code", timeout=60)
        print(machine.succeed("cat /tmp/waited"))
        machine.succeed("grep -q 'error: failed to connect' /tmp/waited")

    with subtest("approved: works"):
        code, out = try_with("made-up", "approved")
        t.assertEqual(code, 0)
        t.assertIn("State", out)
  '';
}
