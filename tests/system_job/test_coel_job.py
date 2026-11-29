"""coel-job (modules/system-job): request parsing, Nix log folding, error and
summary parsing, generation selection, the queue, and whole jobs run against
fake nix / nixos-rebuild / nix-env commands in a temp directory."""

import getpass
import json
import os
import pwd
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

MODULE = os.path.join(os.path.dirname(__file__), "..", "..", "modules", "system-job")
sys.path.insert(0, os.path.abspath(MODULE))
import coel_job as c  # noqa: E402


def nix(**ev):
    return "@nix " + json.dumps(ev)


class Requests(unittest.TestCase):
    def test_accepts_the_fixed_list(self):
        self.assertEqual(c.parse_job(["rebuild"]), {"kind": "rebuild"})
        self.assertEqual(c.parse_job(["switch", "411"]), {"kind": "switch", "arg": 411})
        self.assertEqual(c.parse_job(["purge", "5", "--optimise"]), {"kind": "purge", "arg": 5, "optimise": True})

    def test_rejects_everything_else(self):
        for bad in ([], ["rm"], ["rebuild", "--flake=/tmp/x"], ["switch"], ["switch", "-1"], ["switch", "1;id"],
                    ["purge", "0"], ["purge", "5", "-d"], ["boot", "../1"], ["update", "1"]):
            with self.assertRaises(ValueError, msg=bad):
                c.parse_job(bad)


class Log(unittest.TestCase):
    def test_counts_downloads_and_building_list(self):
        now = [100.0]
        log = c.NixLog(clock=lambda: now[0])
        log.feed(nix(action="start", id=1, type=104, level=0, text=""))
        log.feed(nix(action="start", id=2, type=103, level=0, text=""))
        log.feed(nix(action="start", id=9, type=102, level=0, text=""))
        log.feed(nix(action="result", id=1, type=105, fields=[142, 380, 3, 0]))
        log.feed(nix(action="result", id=2, type=105, fields=[37, 96, 0, 0]))
        log.feed(nix(action="result", id=9, type=106, fields=[101, 840]))
        log.feed(nix(action="start", id=3, type=101, level=4, text="downloading"))
        log.feed(nix(action="result", id=3, type=105, fields=[312, 500, 0, 0]))
        text = log.feed(nix(action="start", id=4, type=105, level=3, fields=[
            "/nix/store/" + "a" * 32 + "-linux-6.18.65.drv", "", 1, 1], text="building 'linux'"))
        self.assertEqual(text, ["building 'linux'"])
        now[0] = 141.0
        self.assertEqual(log.builds, (142, 380))
        self.assertEqual(log.copies, (37, 96))
        self.assertEqual(log.download, (312, 840))
        self.assertEqual(log.building(), [{"name": "linux", "version": "6.18.65", "seconds": 41}])
        self.assertEqual(log.feed(nix(action="result", id=4, type=101, fields=["CC vm.o"])), ["linux> CC vm.o"])
        log.feed(nix(action="stop", id=4))
        self.assertEqual(log.building(), [])

    def test_messages_are_stripped_and_errors_kept(self):
        log = c.NixLog()
        out = log.feed(nix(action="msg", level=0, msg="\x1b[31;1merror:\x1b[0m boom"))
        self.assertEqual(out, ["error: boom"])
        self.assertEqual(log.errors, ["error: boom"])
        self.assertEqual(log.feed(nix(action="msg", level=5, msg="chatter")), [])
        self.assertEqual(log.feed("@nix {broken"), ["@nix {broken"])
        self.assertEqual(log.feed("plain line"), ["plain line"])


class Errors(unittest.TestCase):
    def setUp(self):
        self.repo = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.repo)
        os.mkdir(os.path.join(self.repo, "home"))
        with open(os.path.join(self.repo, "home", "q.nix"), "w") as f:
            f.write("{\n  home.packages = [\n    quickshel\n  ];\n}\n")

    def test_eval_error_maps_the_store_path_to_the_repo(self):
        src = "/nix/store/" + "b" * 32 + "-source"
        msg = ("error:\n       … while evaluating the option\n         at /nix/store/%s-source/lib/modules.nix:9:1:\n"
               "       error: undefined variable 'quickshel'\n       at %s/home/q.nix:3:5:\n            3| quickshel"
               % ("c" * 32, src))
        e = c.parse_error([msg], src, self.repo)
        self.assertEqual((e["type"], e["file"], e["line"], e["col"]), ("eval", "home/q.nix", 3, 5))
        self.assertEqual(e["message"], "undefined variable 'quickshel'")
        self.assertEqual([(x["n"], x["hit"]) for x in e["excerpt"]], [(2, False), (3, True), (4, False)])
        self.assertEqual(e["frames"], 1)

    def test_build_error(self):
        msg = ("error: Cannot build '/nix/store/%s-quickshell-0.2.1.drv'.\n       Reason: builder failed with exit code 2.\n"
               "       Last 3 log lines:\n       > [ 88%%] Building\n       > ipc.cpp:212:18: error: no member\n"
               "       > make: *** Error 1\n       For full logs, run:" % ("d" * 32))
        e = c.parse_error([msg, "error: 1 dependency failed"])
        self.assertEqual((e["type"], e["drv"], e["exit"]), ("build", "quickshell-0.2.1", 2))
        self.assertEqual(e["logTail"][e["highlight"]], "ipc.cpp:212:18: error: no member")

    def test_anything_else_is_the_last_line_unparsed(self):
        e = c.parse_error(["error: writing to file: No space left on device"])
        self.assertEqual((e["type"], e["message"]), ("other", "writing to file: No space left on device"))
        self.assertEqual(c.parse_error([])["message"], "no error message")


class Summaries(unittest.TestCase):
    def test_nvd(self):
        text = ("<<< a\n>>> b\nVersion changes:\n[U.]  #01  linux   6.18.40 -> 6.18.44\n"
                "[C*]  #02  cups  2.4.19 x2 -> 2.4.20\nAdded packages:\n[A.]  #01  nvd  0.2.4\n"
                "Removed packages:\n[R.]  #01  yt-dlp  2026.10.26\n"
                "Closure size: 10 -> 11 (2 paths added, 1 paths removed, delta +1, disk usage -243.2MiB).\n")
        d = c.parse_nvd(text)
        self.assertEqual([u["name"] for u in d["updated"]], ["linux", "cups"])
        self.assertEqual(d["updated"][0]["to"], "6.18.44")
        self.assertEqual(d["added"], [{"name": "nvd", "from": "", "to": "0.2.4"}])
        self.assertEqual(d["removed"][0]["from"], "2026.10.26")
        self.assertEqual(d["disk"], "-243.2MiB")

    def test_units(self):
        self.assertEqual(c.parse_units(["restarting the following units: a.service, b.service",
                                        "starting the following units: b.service, c.timer", "x"]),
                         ["a.service", "b.service", "c.timer"])

    def test_lock_inputs(self):
        def lock(rev, when):
            return {"root": "root", "nodes": {
                "root": {"inputs": {"nixpkgs": "nixpkgs", "pin": "pin"}},
                "nixpkgs": {"locked": {"rev": rev, "lastModified": when}, "original": {}},
                "pin": {"locked": {"rev": "p", "lastModified": 0}, "original": {"rev": "p"}}}}
        now = 100 * 86400
        out = {i["name"]: i for i in c.lock_inputs(lock("a", now - 9 * 86400), lock("b", now - 7200), now)}
        self.assertEqual((out["nixpkgs"]["moved"], out["nixpkgs"]["old"], out["nixpkgs"]["new"]),
                         (True, "1 week", "2 hours"))
        self.assertEqual((out["pin"]["moved"], out["pin"]["pinned"]), (False, True))

    def test_reboot_only_when_boot_parts_change(self):
        root = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, root)

        def system(name, kernel, systemd):
            d = os.path.join(root, name)
            os.mkdir(d)
            os.symlink("/s/x-linux-%s/bzImage" % kernel, os.path.join(d, "kernel"))
            os.symlink("/s/initrd", os.path.join(d, "initrd"))
            os.symlink("/s/mod-" + kernel, os.path.join(d, "kernel-modules"))
            os.symlink("/s/systemd-" + systemd, os.path.join(d, "systemd"))
            return d
        old = system("old", "6.1", "1")
        self.assertEqual(c.needs_reboot(old, system("same", "6.1", "1")), "")
        self.assertEqual(c.needs_reboot(old, system("k", "6.2", "1")), "6.2")
        self.assertEqual(c.needs_reboot(old, system("s", "6.1", "2")), "systemd")


class Generations(unittest.TestCase):
    def test_purge_spares_current_and_booted(self):
        self.assertEqual(c.doomed(range(1, 11), 3, current=10, booted=10), [1, 2, 3, 4, 5, 6, 7])
        self.assertEqual(c.doomed(range(1, 11), 3, current=2, booted=4), [1, 3, 5, 6, 7])
        self.assertEqual(c.doomed([5, 6], 5, current=6, booted=0), [])

    def test_reachable_and_roots(self):
        graph = {"/nix/store/a": {"references": ["/nix/store/b"], "deriver": "/nix/store/a.drv"},
                 "/nix/store/b": {"references": ["/nix/store/b"]}, "/nix/store/a.drv": {"references": []},
                 "/nix/store/dead": {"references": ["/nix/store/b"]}}
        roots = c.parse_roots(["/p/system-1-link -> /nix/store/dead", "/run/x -> /nix/store/a", "{censored}", ""],
                              {"/p/system-1-link"})
        self.assertEqual(roots, {"/nix/store/a"})
        self.assertEqual(c.reachable(roots, graph), {"/nix/store/a", "/nix/store/b", "/nix/store/a.drv"})


class StateDir(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp)
        self.state = os.path.join(self.tmp, "state")
        os.mkdir(self.state)
        patch = mock.patch.object(c, "STATE_DIR", self.state)
        patch.start()
        self.addCleanup(patch.stop)

    def read(self, name):
        with open(os.path.join(self.state, name)) as f:
            return json.load(f)


class Queue(StateDir):
    def start(self, active, argv=("rebuild",)):
        with mock.patch.object(c, "unit_active", lambda: active), \
             mock.patch.object(c.subprocess, "run", return_value=mock.Mock(returncode=0)) as run, \
             mock.patch.dict(os.environ, {"PKEXEC_UID": "1000"}):
            self.assertEqual(c.root_main(list(argv), "/exec"), 0)
        return run

    def test_idle_starts_the_unit(self):
        run = self.start(False)
        argv = run.call_args[0][0]
        self.assertEqual(argv[:2], ["systemd-run", "--unit=coel-job"])
        self.assertIn("--setenv=SUDO_UID=1000", argv)
        self.assertEqual(json.loads(argv[-1]), {"kind": "rebuild"})
        self.assertTrue(os.path.exists(c.path("accepting")))

    def test_busy_queues_then_the_executor_drains_and_closes(self):
        self.start(False)
        run = self.start(True, ("purge", "5"))
        run.assert_not_called()
        self.assertEqual(c.queue_pop(), {"kind": "purge", "arg": 5, "optimise": False})
        self.assertIsNone(c.queue_pop())
        self.assertFalse(os.path.exists(c.path("accepting")))


# --- whole jobs against fake tools ------------------------------------------

FAKE_REBUILD = r"""#!/bin/sh
echo "nixos-rebuild $*" >> "$FAKE/calls"
case "$1" in
build)
  if [ -f "$FAKE/slow" ]; then : > "$FAKE/building"; exec sleep 30; fi
  if [ -f "$FAKE/fail" ]; then
    echo '@nix {"action":"msg","level":0,"msg":"error: writing: No space left on device"}' >&2; exit 1; fi
  echo '@nix {"action":"start","id":1,"type":104,"level":0,"text":""}' >&2
  echo '@nix {"action":"result","id":1,"type":105,"fields":[2,2,0,0]}' >&2
  echo /nix/store/new-system ;;
switch) echo "restarting the following units: pipewire.service"
  ln -sfn system-3-link "$FAKE/profiles/system" ;;
esac
"""
FAKE_NVD = """#!/bin/sh
printf 'Version changes:\\n[U.]  #01  linux  1 -> 2\\nClosure size: 1 -> 1 (disk usage +1.0MiB).\\n'
"""
FAKE_NIX_ENV = """#!/bin/sh
echo "nix-env $*" >> "$FAKE/calls"
case "$3" in
--switch-generation) ln -sfn "system-$4-link" "$2" ;;
--delete-generations) p="$2"; shift 3; for n in "$@"; do rm "$p-$n-link"; done ;;
esac
"""
FAKE_LOG = """#!/bin/sh
echo "$(basename "$0") $*" >> "$FAKE/calls"
"""
FAKE_RUNUSER = """#!/bin/sh
while [ "$1" != -- ]; do shift; done; shift; exec "$@"
"""


class Jobs(StateDir):
    def setUp(self):
        super().setUp()
        self.bin = os.path.join(self.tmp, "bin")
        self.profiles = os.path.join(self.tmp, "profiles")
        self.flake = os.path.join(self.tmp, "flake")
        for d in (self.bin, self.profiles, self.flake):
            os.mkdir(d)
        sh = shutil.which("sh")
        for name, text in {"nixos-rebuild": FAKE_REBUILD, "nvd": FAKE_NVD, "nix-env": FAKE_NIX_ENV,
                           "nix": FAKE_LOG, "nix-store": FAKE_LOG, "runuser": FAKE_RUNUSER}.items():
            file = os.path.join(self.bin, name)
            with open(file, "w") as f:
                f.write(text.replace("#!/bin/sh", "#!" + sh, 1))
            os.chmod(file, 0o755)
        for n in (1, 2, 3):
            system = os.path.join(self.tmp, "system%d" % n)
            os.makedirs(os.path.join(system, "bin"))
            switch = os.path.join(system, "bin", "switch-to-configuration")
            with open(switch, "w") as f:
                f.write('#!%s\necho "switch-to-configuration %d $1" >> "$FAKE/calls"\n[ ! -f "$FAKE/fail" ]\n' % (sh, n))
            os.chmod(switch, 0o755)
            os.symlink(system, os.path.join(self.profiles, "system-%d-link" % n))
        self.profile = os.path.join(self.profiles, "system")
        os.symlink("system-2-link", self.profile)
        self.env = {"PATH": self.bin + os.pathsep + os.environ["PATH"], "FAKE": self.tmp,
                    "COEL_JOB_DIR": self.state, "COEL_JOB_PROFILE": self.profile}
        for patch in (mock.patch.dict(os.environ, self.env), mock.patch.object(c, "PROFILE", self.profile),
                      mock.patch.object(c, "estimate", lambda keep: {"bytes": 0})):
            patch.start()
            self.addCleanup(patch.stop)
        self.config = {"user": pwd.getpwuid(os.getuid()).pw_name, "flake": self.flake, "host": "h"}

    def calls(self):
        with open(os.path.join(self.tmp, "calls")) as f:
            return f.read()

    def flag(self, name):
        open(os.path.join(self.tmp, name), "w").close()

    def run_job(self, *argv):
        ok = c.Executor(self.config).run_one(c.parse_job(list(argv)))
        return ok, self.read("state.json")

    def test_rebuild(self):
        ok, s = self.run_job("rebuild")
        self.assertTrue(ok, s.get("error"))
        self.assertEqual(s["status"], "done")
        r = s["result"]
        self.assertEqual((r["generation"], r["units"]), (3, ["pipewire.service"]))
        self.assertEqual(r["diff"]["updated"][0]["name"], "linux")
        states = {p["name"]: p["state"] for p in s["phases"]}
        self.assertEqual(states, {"authorize": "done", "evaluate": "done", "build": "done",
                                  "download": "skip", "switch": "done"})
        self.assertIn("nixos-rebuild switch --store-path /nix/store/new-system", self.calls())
        self.assertIn("flake lock", self.calls())
        self.assertEqual(self.read("history.json")["3"]["kind"], "rebuild")
        self.assertEqual(s["flake"], self.flake)

    def test_failed_build_changes_nothing_and_drops_the_queue(self):
        self.flag("fail")
        c.queue_push({"kind": "purge", "arg": 1})
        ok, s = self.run_job("rebuild")
        self.assertFalse(ok)
        self.assertEqual((s["status"], s["error"]["type"], s["error"]["unchanged"]), ("failed", "other", True))
        self.assertIn("No space left", s["error"]["message"])
        self.assertEqual(self.read("queue.json"), [])
        self.assertNotIn("switch --store-path", self.calls())

    def test_switch_and_boot(self):
        ok, s = self.run_job("switch", "1")
        self.assertTrue(ok, s.get("error"))
        self.assertEqual((s["result"]["generation"], s["result"]["previous"]), (1, 2))
        self.assertIn("switch-to-configuration 1 switch", self.calls())
        self.assertEqual(os.readlink(self.profile), "system-1-link")

    def test_failed_boot_restores_the_profile(self):
        self.flag("fail")
        ok, _ = self.run_job("boot", "1")
        self.assertFalse(ok)
        self.assertEqual(os.readlink(self.profile), "system-2-link")

    def test_missing_generation(self):
        ok, s = self.run_job("switch", "9")
        self.assertFalse(ok)
        self.assertIn("no longer exists", s["error"]["message"])

    def test_purge_keeps_current_and_refreshes_the_boot_menu(self):
        ok, s = self.run_job("purge", "1")
        self.assertTrue(ok, s.get("error"))
        self.assertEqual(sorted(os.listdir(self.profiles)), ["system", "system-2-link", "system-3-link"])
        self.assertEqual((s["result"]["deleted"], s["result"]["kept"]), (1, 2))
        calls = self.calls()
        self.assertLess(calls.index("--delete-generations 1"), calls.index("nix-store --gc"))
        self.assertIn("switch-to-configuration 2 boot", calls)
        self.assertNotIn("--optimise", calls)

    def test_sigterm_cancels(self):
        self.flag("slow")
        config = os.path.join(self.tmp, "config.json")
        with open(config, "w") as f:
            json.dump(self.config, f)
        p = subprocess.Popen([sys.executable, "-B", os.path.join(os.path.abspath(MODULE), "coel_job.py"),
                              "exec", config, '{"kind": "rebuild"}'], env=dict(os.environ), start_new_session=True)
        try:
            deadline = time.time() + 20
            while not os.path.exists(os.path.join(self.tmp, "building")):
                self.assertLess(time.time(), deadline)
                time.sleep(0.05)
            os.killpg(p.pid, signal.SIGTERM)   # what stopping the unit does
            self.assertEqual(p.wait(timeout=20), 0)
        finally:
            if p.poll() is None:
                os.killpg(p.pid, signal.SIGKILL)
        self.assertEqual(self.read("state.json")["status"], "cancelled")
        self.assertFalse(os.path.exists(c.path("accepting")))


if __name__ == "__main__":
    unittest.main()
