"""`coel-hub lock`: when does it start a lock screen, and when is one already up?"""
import importlib.util
import os
import tempfile
import unittest
from unittest import mock

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
spec = importlib.util.spec_from_file_location("coel_hub", os.path.join(REPO, "scripts", "coel-hub.py"))
hub = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hub)


class LockTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env = mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": tmp.name})
        env.start()
        self.addCleanup(env.stop)

    def lock(self, running):
        """Run cmd_lock; return whether it started a lock screen."""
        def popen(*_args, **_kwargs):
            open(hub.lock_ready_marker("7"), "w").close()

        with mock.patch.object(hub, "own_session", return_value="7"), \
                mock.patch.object(hub, "active_session", return_value="other"), \
                mock.patch.object(hub, "lock_process_running", return_value=running), \
                mock.patch.object(hub.subprocess, "Popen", side_effect=popen) as started:
            self.assertEqual(hub.cmd_lock(None), 0)
        return started.called

    def test_starts_one_when_none_runs(self):
        self.assertTrue(self.lock(running=False))

    def test_leaves_a_running_lock_alone(self):
        self.assertFalse(self.lock(running=True))

    def test_a_released_lock_does_not_count(self):
        open(hub.lock_released_marker("7"), "w").close()
        self.assertTrue(self.lock(running=True))
        self.assertFalse(os.path.exists(hub.lock_released_marker("7")))


if __name__ == "__main__":
    unittest.main()
