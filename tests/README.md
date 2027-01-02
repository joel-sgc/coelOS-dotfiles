# Tests

Every test in the repo lives here, grouped by what it tests. One runner runs any of them from a CLI or a terminal UI, and
every test can also be loaded from Python **as data** (nothing prints or exits).

```
python3 tests/run.py                       # every fast suite (unit + integration; not slow, not manual)
python3 tests/run.py gcast hyprland-grid   # by suite id, group name or glob (miracast-*)
python3 tests/run.py --tui                 # pick suites in a terminal UI
python3 tests/run.py --list                # what exists and whether it can run here
python3 tests/run.py --all                 # also the slow ones (NixOS VM test, gstreamer integration)
python3 tests/run.py --json                # the full report as JSON
python3 tests/run.py --check               # is every test file registered?
```

Options: `-t unit|integration|slow` filter by tag, `-x PATTERN` exclude, `-j N` parallel suites (default 4), `-v` list
every test, `--nix auto|always|never` (see below). Exit status is 0 only when no suite failed.

The terminal UI: space toggles a suite, `a` all, `d` defaults, `n` none, `g` a whole group, `/` filters, enter runs, then
enter on a result shows its tests, failure messages and output, `r` reruns the failures, `b` goes back to the list.

## Layout

| directory | tests | needs |
|---|---|---|
| `lan/` | `coel-lan` (`modules/lan`): arp-scan parsing, per-network cache and names, a whole scan with a stand-in arp-scan. The modal and the capability wrapper need a rebuild to try | python |
| `disk_usage/` | `coel-du` (`modules/disk-usage`): ncdu export reading, scan excludes, delete guards, a real scan of a throwaway folder. The modal can't run in the sandbox; try it by hand | python, ncdu |
| `ask_screen/` | `scripts/coel-ask-screen.sh` (super+A) against stand-in screenshot, Claude and shell tools | bash, procps |
| `bluetooth_agent/` | the BlueZ pairing agent (`home/bluetooth-agent`) against a fake bluetoothd on a private bus | dbus-daemon, dbus-fast |
| `bitwarden_unlock/` | `modules/bitwarden-unlock`, slow. `bitwarden-unlock` (cargo, in the package build): a stand-in extension through proxy and service, `setup` on a terminal. `bitwarden-unlock-vm`: the hardened unit with a real polkit and an emulated TPM. `bitwarden-unlock-zen`: the installed Zen and extension ask for a made-up key; run it when unlocking broke after an extension update, or after bumping bwphone. The prompt itself needs a finger | nix; network and Zen for the last |
| `secrets/` | `modules/secrets`, slow. `secrets` (cargo, in the package build): prompts, refusals, codes. `secrets-vm`: the hardened unit with a real polkit and an emulated TPM, and `coel-vpn-connect` from start to tunnel against a stand-in openconnect. `memscan.py` is for the VM tests | nix |
| `globalprotect/` | the root half of the VPN (`openconnect-luc-run.sh`) against hostile session files | bash |
| `files/` | the file manager's helper (`modules/files`) on throwaway folders and files, the file chooser portal backend on a private D-Bus with a fake picker window (`files-portal`), and servers/phones through gvfs against a throwaway local sshd (`files-remote`, skipped without gvfs/sshd; not a flake check), and dragging in the real window on a headless Sway with a virtual mouse (`files-drag`). The picker window itself (`PickBar.qml`, `FilesWindow.qml`) can't run in the sandbox: it was driven under Xvfb + xdotool by hand | PyGObject; poppler, ffmpeg, ffmpegthumbnailer, libarchive for previews; dbus-daemon |
| `gcast/` | Google Cast protocol client, discovery, HLS server (+ `mock_cast.py`, the end-to-end `integration.py`) | openssl; gstreamer for the integration |
| `airplay/` | AirPlay (`modules/airplay`): mDNS discovery/paired-credentials parsing, the doubletake-log-line status state machine against canned output | — |
| `miracast/` | Wi-Fi Display logic, profiles, link-daemon helpers; shell end-to-end runs against mock wpa_supplicant / sink / portal | dbus-daemon, dbus-fast for the daemon and portal runs |
| `netwatch/` | `scripts/coel-netwatch.sh` (restart the panel when NetworkManager restarts) | bash |
| `phone_link/` | `modules/phone-link/coel-phone.sh`, the one command the phone launcher's SSH key may run (status, lock, ring, clip), against fake sysfs/proc and tools | bash |
| `share/` | `coel-shared` (`modules/share`) against a fake backend, clipboard and file chooser | python |
| `system_job/` | `coel-job` (`modules/system-job`): parsing, queue, whole jobs against fake Nix tools | python |
| `settings/` | `coel-settings` and `settings.toml` | python (tomllib) |
| `hyprland/` | workspace grid logic and the settings.lua TOML parser, under Lua 5.5 | lua |
| `quickshell/` | the overview's and the desktop's layout logic, the fingerprint tool parsing, the system job text, the share modal's logic and the launcher's row actions, under Node | node |
| `nixos/` | NixOS VM tests (slow): the session hub / VT guard, the boot splash -> login screen handoff, and libvirt asking for approval outside its group (`libvirt-prompt-vm`) | nix |
| `hyprland-swipe/` | synthetic trackpad swipes for a nested Hyprland | — |
| `coeltest/` | the runner itself, plus its own `meta` suite | — |

`home/theme/theme-test.sh` (`coel-theme-test`) is a visual check you run by eye; it stays where its package expects it and is
listed here as the manual suite `theme-visual`.

**Missing tools.** If a suite needs something that is not installed (lua, node, dbus-daemon, dbus-fast...), the default
`--nix auto` runs it inside `nix-shell -p <packages>`. `--nix never` skips such suites with the reason instead; `--nix always`
wraps every suite that declares packages.

## From Python

```python
import sys; sys.path.insert(0, "tests")
import coeltest

suites = coeltest.select(["gcast", "hyprland-grid"])     # ids, group names or globs; no arguments = the default set
report = coeltest.run(suites, jobs=4)                    # blocks, prints nothing
report["summary"]    # {"suites": 5, "suites_passed": 5, ..., "passed": 119, "failed": 0, "ok": True}
report["suites"][0]  # {"id", "status", "counts", "tests": [{"name", "status", "message", "duration"}], "output", ...}
coeltest.run_suite(coeltest.get("gcast-hls"))            # one suite
```

How each kind of test returns data (this is what "not a CLI" means here):

* **python**: a normal `unittest` module. The runner loads it, never executes it as a script, and collects one result per test.
* **lua**: `dofile()` the file and it **returns** `{passed, failed, results = {{name, ok, error}, ...}}`. Run as a script
  (`lua tests/hyprland/grid_test.lua`) it prints a summary and sets the exit status instead.
* **node**: `require()` the file and it **exports** `{passed, failed, results}`; run as a script it prints and exits.
* **shell / nixos**: scripts are CLIs by nature, so the runner reports their exit status and output as one result.

## Adding a test

1. Put the file in the matching directory (new component: new directory) and make sure it finds the code under test from
   its own location (`os.path.dirname(__file__)` + `..`, `..`, `modules/...`), not from the current directory.
2. Add a `Suite(...)` to `coeltest/registry.py`: kind, tags, what it needs (`cmds`, `pymods`) and which nixpkgs attributes
   provide them (`nix`). Fixtures/helpers go in `SUPPORT`.
3. `python3 tests/run.py --check` (and the `meta` suite) fail until every test-looking file is registered.
4. For a flake check, add a line to `checks` in `flake.nix` (`name = suite "<id>" [ tools ];`).

`nix flake check` runs the pure suites in the sandbox (hyprland-grid, hyprland-settings, overview-layout, desk-layout, fingerprint, launcher-actions, share, share-hub, localsend, netwatch, region-colors, ask-screen, disk-usage, disk-usage-view, lan, lan-view, settings, gcast-castv2/
discover/hls, miracast-wfd/profiles/linkd, test-runner, system-job, system-job-view, bitwarden-unlock, secrets, vpn-session); the ones that need a private D-Bus, gstreamer or a VM run through the runner.
