"""scripts/coel-netwatch.sh: restart the shell only when NetworkManager comes back."""

import os
import subprocess
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "scripts", "coel-netwatch.sh")
NM = "org.freedesktop.NetworkManager"
GONE = f"The name {NM} does not have an owner"


def owned(by):
    return f"The name {NM} is owned by {by}"


def runs(*lines, command=("echo", "restart")):
    """How many times the command ran for this `gdbus monitor` output."""
    out = subprocess.run(["bash", SCRIPT, *command], input="".join(line + "\n" for line in lines), text=True,
                         capture_output=True, timeout=20, env={**os.environ, "SETTLE": "0"}, check=True)
    return out.stdout.split().count("restart")


class NetwatchTest(unittest.TestCase):
    def test_a_running_networkmanager_is_left_alone(self):
        self.assertEqual(runs(f"Monitoring signals on object /x owned by {NM}", owned(":1.4")), 0)

    def test_a_restart_runs_it_once(self):
        self.assertEqual(runs(owned(":1.4"), GONE, owned(":1.9")), 1)

    def test_stopping_alone_does_nothing(self):
        self.assertEqual(runs(owned(":1.4"), GONE), 0)

    def test_the_same_owner_again_does_nothing(self):
        self.assertEqual(runs(owned(":1.4"), owned(":1.4")), 0)

    def test_every_restart_counts(self):
        self.assertEqual(runs(owned(":1.4"), GONE, owned(":1.9"), GONE, owned(":1.12")), 2)

    def test_starting_while_it_is_down_catches_its_return(self):
        self.assertEqual(runs(GONE, owned(":1.9")), 1)

    def test_other_names_and_signals_are_ignored(self):
        self.assertEqual(runs(owned(":1.4"), "The name org.bluez is owned by :1.7",
                              f"/org/freedesktop/NetworkManager: {NM}.DeviceAdded (objectpath '/x',)"), 0)

    def test_a_failing_command_does_not_stop_the_watch(self):
        out = subprocess.run(["bash", SCRIPT, "false"], input="\n".join([owned(":1"), owned(":2"), owned(":3")]) + "\n",
                             text=True, capture_output=True, timeout=20, env={**os.environ, "SETTLE": "0"})
        self.assertEqual(out.stderr.count("failed"), 2)


if __name__ == "__main__":
    unittest.main()
