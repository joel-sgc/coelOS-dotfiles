"""The list of test suites. Add a suite here when you add a test file (the `meta` suite fails if one is missing).

A suite is one test file (or one script) plus what it needs to run:

  kind    python | lua | node | shell | nixos | manual
            python  a unittest module (loaded, never run as a script) -> one result per test
            lua     dofile()d by a driver; the file RETURNS {passed, failed, results}
            node    require()d by a driver; the file EXPORTS {passed, failed, results}
            shell   a script; its exit status is the result (one result)
            nixos   a command (nix build of a NixOS VM test); exit status is the result
            manual  documented here so it is not lost, but never run by the runner
  tags    unit (fast, no environment) | integration (spawns processes / private buses) | slow (minutes, opt-in via --all)
  cmds    executables that must exist; pymods: python modules that must import
  nix     nixpkgs attributes to wrap the run in `nix-shell -p ...` when something in cmds/pymods is missing
"""

import json
import os
import tempfile
from dataclasses import dataclass, field

TESTS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = os.path.dirname(TESTS)


@dataclass
class Suite:
    id: str
    title: str
    group: str
    kind: str
    path: str                                   # relative to tests/ (or to the repo for `repo_path` suites)
    tags: tuple = ("unit",)
    cmds: tuple = ()
    pymods: tuple = ()
    nix: tuple = ()
    args: tuple = ()
    timeout: int = 300
    repo_path: bool = False                     # `path` is relative to the repo root instead of tests/
    note: str = ""                              # shown for manual suites / extra context
    prepare: object = None                      # callable(tmpdir) -> env dict, run before the suite
    command: tuple = ()                         # nixos: the full command, with {repo} / {tests} placeholders

    @property
    def abspath(self):
        return os.path.join(REPO if self.repo_path else TESTS, self.path)

    @property
    def runnable(self):
        return self.kind != "manual"

    @property
    def default(self):
        return self.runnable and "slow" not in self.tags


def _settings_json_env(tmp):
    """hyprland-settings also compares Lua's parse of the real settings.toml with Python's tomllib."""
    import tomllib
    src = os.path.join(REPO, "settings.toml")
    out = os.path.join(tmp, "settings.json")
    with open(src, "rb") as f, open(out, "w") as g:
        json.dump(tomllib.load(f), g)
    return {"COEL_TEST_JSON": out, "COEL_TEST_FILE": src}


DBUS_PY = ("dbus", "python3Packages.dbus-fast")

SUITES = [
    Suite("bluetooth-agent", "Bluetooth pairing agent (BlueZ Agent1, ops, socket protocol)", "bluetooth", "python",
          "bluetooth_agent/test_coel_bt_agent.py", ("integration",), cmds=("dbus-daemon",), pymods=("dbus_fast",), nix=DBUS_PY),

    Suite("bitwarden-unlock", "Bitwarden unlock service: a stand-in extension through proxy and service, prompts, refusals (cargo)", "bitwarden",
          "nixos", "modules/bitwarden-unlock/bridge/tests/flow.rs", ("slow",), cmds=("nix",), timeout=1800, repo_path=True,
          command=("nix", "build", "--no-link", "--print-out-paths", "-L", "path:{repo}#checks.x86_64-linux.bitwarden-unlock")),
    Suite("bitwarden-unlock-vm", "Bitwarden unlock service: hardened unit, real polkit and TPM storage (NixOS VM test)", "bitwarden", "nixos",
          "nixos/bitwarden-unlock-test.nix", ("slow",), cmds=("nix",), timeout=1800,
          command=("nix", "build", "--impure", "--no-link", "--print-out-paths", "--expr",
                   'let f = builtins.getFlake "path:{repo}"; pkgs = import f.inputs.nixpkgs { system = "x86_64-linux"; }; '
                   'in pkgs.testers.runNixOSTest (import {tests}/nixos/bitwarden-unlock-test.nix { inherit pkgs; inherit (f.inputs) bwphone; })')),

    Suite("bitwarden-unlock-zen", "Bitwarden unlock service: the installed Zen and extension ask it for a made-up key (network)", "bitwarden",
          "python", "bitwarden_unlock/test_zen.py", ("slow",), cmds=("nix", "zen"), timeout=600),

    Suite("secrets", "Protected secrets: prompts, refusals, sign-in codes, odd requests (cargo)", "secrets", "nixos",
          "modules/secrets/service/tests/flow.rs", ("slow",), cmds=("nix",), timeout=1800, repo_path=True,
          command=("nix", "build", "--no-link", "--print-out-paths", "-L", "path:{repo}#checks.x86_64-linux.secrets")),
    Suite("secrets-vm", "Protected secrets: hardened unit, TPM storage and a whole VPN login against a stand-in (NixOS VM test)", "secrets",
          "nixos", "nixos/secrets-test.nix", ("slow",), cmds=("nix",), timeout=1800,
          command=("nix", "build", "--impure", "--no-link", "--print-out-paths", "--expr",
                   'let f = builtins.getFlake "path:{repo}"; pkgs = import f.inputs.nixpkgs { system = "x86_64-linux"; }; '
                   'in pkgs.testers.runNixOSTest (import {tests}/nixos/secrets-test.nix { inherit pkgs; })')),

    Suite("libvirt-prompt-vm", "libvirt asks for approval outside the libvirtd group, and says so when refused (NixOS VM test)", "libvirt",
          "nixos", "nixos/libvirt-prompt-test.nix", ("slow",), cmds=("nix",), timeout=1800,
          command=("nix", "build", "--impure", "--no-link", "--print-out-paths", "--expr",
                   'let f = builtins.getFlake "path:{repo}"; pkgs = f.nixosConfigurations.coelos.pkgs; '
                   'in pkgs.testers.runNixOSTest (import {tests}/nixos/libvirt-prompt-test.nix { })')),

    Suite("vpn-session", "VPN: nothing in the user's session file runs as root or reaches openconnect as an option", "globalprotect", "python",
          "globalprotect/test_luc_run.py", cmds=("bash",)),

    Suite("gcast-castv2", "Google Cast: CASTV2 protocol client vs mock device", "gcast", "python",
          "gcast/test_castv2.py", ("unit",), cmds=("openssl",), nix=("openssl",)),
    Suite("gcast-discover", "Google Cast: mDNS discovery parsing", "gcast", "python", "gcast/test_discover.py"),
    Suite("gcast-hls", "Google Cast: HLS server", "gcast", "python", "gcast/test_hls.py"),
    Suite("gcast-integration", "Google Cast: engine end to end vs mock device (needs gstreamer + x264/hlssink2/fdkaac)", "gcast",
          "python", "gcast/integration.py", ("integration", "slow"), cmds=("gst-launch-1.0", "openssl"),
          nix=("gst_all_1.gstreamer", "gst_all_1.gst-plugins-base", "gst_all_1.gst-plugins-good",
               "gst_all_1.gst-plugins-bad", "gst_all_1.gst-plugins-ugly", "openssl")),

    Suite("airplay-discover", "AirPlay: mDNS discovery parsing + paired-credentials check", "airplay", "python",
          "airplay/test_discover.py"),
    Suite("airplay-engine", "AirPlay: doubletake log-line status state machine", "airplay", "python",
          "airplay/test_engine.py", ("integration",)),

    Suite("miracast-wfd", "Miracast: Wi-Fi Display protocol logic", "miracast", "python", "miracast/test_wfd.py"),
    Suite("miracast-profiles", "Miracast: per-sink profiles", "miracast", "python", "miracast/test_profiles.py"),
    Suite("miracast-linkd", "Miracast: link daemon helpers", "miracast", "python", "miracast/test_miracast_linkd.py"),
    Suite("miracast-integration", "Miracast: daemon + CLI vs mock wpa_supplicant on a private bus", "miracast", "shell",
          "miracast/run-integration.sh", ("integration",), cmds=("dbus-daemon", "python3"), pymods=("dbus_fast",), nix=DBUS_PY),
    Suite("miracast-portal", "Miracast: portal_capture vs mock portal (session, fd passing, cancel)", "miracast", "shell",
          "miracast/run-portal-test.sh", ("integration",), cmds=("dbus-daemon", "python3"), pymods=("dbus_fast",), nix=DBUS_PY),
    Suite("miracast-engine-e2e", "Miracast: source engine vs mock sink (negotiation only)", "miracast", "shell",
          "miracast/engine_e2e.sh", ("integration",), cmds=("python3",)),

    Suite("settings", "coel-settings: settings.toml read/write/sync", "settings", "python", "settings/test_coel_settings.py"),

    Suite("session-hub-lock", "Session hub: when `coel-hub lock` starts a lock screen", "session-hub", "python",
          "session-hub/test_coel_hub_lock.py"),

    Suite("hyprland-grid", "Hyprland: workspace grid logic (Lua 5.5, fake host)", "hyprland", "lua", "hyprland/grid_test.lua",
          cmds=("lua",), nix=("lua5_5",)),
    Suite("hyprland-settings", "Hyprland: settings.lua TOML parser (+ real settings.toml vs tomllib)", "hyprland", "lua",
          "hyprland/settings_test.lua", cmds=("lua",), nix=("lua5_5",), prepare=_settings_json_env),

    Suite("overview-layout", "Quickshell: workspace overview layout logic (Node)", "quickshell", "node", "quickshell/layout.test.js",
          cmds=("node",), nix=("nodejs",)),

    Suite("system-job", "System jobs: coel-job parsing, queue and whole runs against fake nix tools", "system-job",
          "python", "system_job/test_coel_job.py", ("unit",)),
    Suite("system-job-view", "Quickshell: system job chip, glance and preview text (Node)", "system-job", "node",
          "quickshell/system-job.test.js", cmds=("node",), nix=("nodejs",)),
    Suite("desk-layout","Quickshell: desktop card layout (recipes, pins, mode pins) (Node)", "quickshell", "node",
          "quickshell/desk-layout.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("fingerprint", "Quickshell: fprintd output parsing for the enrollment modal (Node)", "quickshell", "node",
          "quickshell/fingerprint.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("launcher-actions", "Quickshell: what a launcher row does, and one row per program (Node)", "quickshell", "node",
          "quickshell/launcher-actions.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("share", "Quickshell: share modal's network choice and grid movement (Node)", "quickshell", "node",
          "quickshell/share.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("share-hub", "File sharing: the coel-shared hub against a fake backend", "share", "python",
          "share/test_coel_shared.py"),

    Suite("localsend", "LocalSend backend: two instances on loopback, and hostile requests", "share", "python",
          "localsend/test_coel_localsend.py", cmds=("openssl",), nix=("openssl",)),

    Suite("airdrop-bridge", "AirDrop backend: radio policy and probe parsing (cargo, in modules/airdrop/bridge)", "share",
          "nixos", "modules/airdrop/bridge/src/policy.rs", ("slow",), cmds=("nix",), timeout=1800, repo_path=True,
          command=("nix", "build", "--no-link", "--print-out-paths", "-L",
                   "path:{repo}#checks.x86_64-linux.airdrop-bridge")),

    Suite("quickshare", "Quick Share: the patched library, incoming file names included (cargo)", "share", "nixos",
          "modules/quickshare/safe-filenames.patch", ("slow",), cmds=("nix",), timeout=1800, repo_path=True,
          command=("nix", "build", "--no-link", "--print-out-paths", "-L",
                   "path:{repo}#checks.x86_64-linux.quickshare")),

    Suite("files-list", "File manager helper: folder listing over its JSON protocol", "files", "python",
          "files/test_coel_files.py", ("integration",), pymods=("gi",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf")),

    Suite("files-preview", "File manager helper: previews of text, folders, images, PDFs, videos and archives", "files",
          "python", "files/test_coel_preview.py", ("integration",), pymods=("gi",),
          cmds=("pdftoppm", "pdfinfo", "ffmpeg", "ffprobe", "ffmpegthumbnailer", "bsdtar"),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf", "poppler-utils",
               "ffmpeg", "ffmpegthumbnailer", "libarchive")),

    Suite("files-thumbs", "File manager helper: the shared thumbnail cache", "files", "python",
          "files/test_coel_thumbs.py", ("integration",), pymods=("gi",), cmds=("pdftoppm", "ffmpeg", "ffmpegthumbnailer"),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf", "poppler-utils",
               "ffmpeg", "ffmpegthumbnailer")),

    Suite("files-git", "File manager helper: git status of a folder, on throwaway repositories", "files", "python",
          "files/test_coel_git.py", ("integration",), pymods=("gi",), cmds=("git",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf", "git")),

    Suite("files-ops", "File manager helper: copy, move, trash, rename, create, drops, conflicts and undo data", "files", "python",
          "files/test_coel_ops.py", ("integration",), pymods=("gi",), cmds=("curl", "bsdtar"),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf", "curl", "libarchive")),

    Suite("files-props", "File manager helper: properties, folder sizes and permission changes", "files", "python",
          "files/test_coel_props.py", ("integration",), pymods=("gi",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf")),

    Suite("files-apps", "File manager helper: which apps open a file, and what to run", "files", "python",
          "files/test_coel_apps.py", ("integration",), pymods=("gi",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf")),

    Suite("files-portal", "File picker: the portal backend that opens Files for an app's Open / Save dialog", "files", "python",
          "files/test_coel_portal.py", ("integration",), pymods=("gi",), cmds=("dbus-daemon",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "dbus")),

    Suite("files-remote", "File manager helper: servers and phones through gvfs (the real thing against a local sshd when gvfs is installed)", "files", "python",
          "files/test_coel_remote.py", ("integration",), pymods=("gi",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf", "gvfs", "openssh", "dbus")),

    Suite("files-drag", "File manager: dragging files in the real window on a headless Wayland compositor", "files", "python",
          "files/test_coel_drag.py", ("integration",), pymods=("gi", "pywayland"), cmds=("sway", "quickshell", "wtype"),
          nix=("python3", "python3Packages.pygobject3", "python3Packages.pywayland", "gobject-introspection", "glib", "gdk-pixbuf",
               "sway-unwrapped", "quickshell", "wtype", "wlr-protocols", "wayland-scanner")),

    Suite("files-devices", "File manager helper: drives, the Trash's state, and restoring or deleting for good", "files", "python",
          "files/test_coel_devices.py", ("integration",), pymods=("gi",),
          nix=("python3", "python3Packages.pygobject3", "gobject-introspection", "glib", "gdk-pixbuf")),

    Suite("files-view", "Quickshell: the file manager's locations, sorting, filtering and breakpoints (Node)", "files", "node",
          "quickshell/files.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("disk-usage", "Disk usage: coel-du on ncdu exports, delete guards, a whole scan and remove", "disk-usage", "python",
          "disk_usage/test_coel_du.py", cmds=("ncdu",), nix=("ncdu",)),
    Suite("disk-usage-view", "Quickshell: disk usage sizes, treemap layout and removal rules (Node)", "disk-usage", "node",
          "quickshell/disk-usage.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("lan", "Network map: coel-lan reading arp-scan, the cache, names and a whole scan (stand-in arp-scan)", "lan", "python",
          "lan/test_coel_lan.py"),
    Suite("lan-view", "Quickshell: network map layout, names and filtering (Node)", "lan", "node",
          "quickshell/lan.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("ask-screen", "super+A script: region, tooltip, cancel (stand-in tools)", "ask-screen", "python",
          "ask_screen/test_ask_screen.py", cmds=("bash", "pgrep"), nix=("procps",)),

    Suite("region-colors", "Quickshell: the region picker's default colours (Node)", "quickshell", "node",
          "quickshell/region-colors.test.js", cmds=("node",), nix=("nodejs",)),

    Suite("netwatch", "Panel restart when NetworkManager restarts (fake gdbus output)", "netwatch", "python",
          "netwatch/test_netwatch.py", cmds=("bash",)),

    Suite("phone-link", "Phone link: the forced command's verbs (status, lock, ring, clip) against fake files and tools", "phone_link", "python",
          "phone_link/test_coel_phone.py", cmds=("bash", "base64", "setsid"), nix=("util-linux",)),

    Suite("quickshare-bridge", "Quick Share backend: transfer states and time limits (cargo)", "share", "nixos",
          "modules/quickshare/bridge/src/track.rs", ("slow",), cmds=("nix",), timeout=1800, repo_path=True,
          command=("nix", "build", "--no-link", "--print-out-paths", "-L",
                   "path:{repo}#checks.x86_64-linux.quickshare-bridge")),

    Suite("session-hub","Session hub / VT guard / greetd (NixOS VM test, minutes)", "nixos", "nixos", "nixos/session-hub-test.nix",
          ("slow",), cmds=("nix",), timeout=1800,
          command=("nix", "build", "--impure", "--no-link", "--print-out-paths", "--expr",
                   'let f = builtins.getFlake "path:{repo}"; pkgs = import f.inputs.nixpkgs { system = "x86_64-linux"; }; '
                   'in pkgs.testers.runNixOSTest {tests}/nixos/session-hub-test.nix')),

    Suite("boot-seam", "Boot splash -> login screen with no black frame (NixOS VM test, minutes)", "nixos", "nixos", "nixos/boot-seam-test.nix",
          ("slow",), cmds=("nix",), timeout=1800,
          command=("nix", "build", "--impure", "--no-link", "--print-out-paths", "-L", "--expr",
                   'let f = builtins.getFlake "path:{repo}"; pkgs = import f.inputs.nixpkgs { system = "x86_64-linux"; }; '
                   'in pkgs.testers.runNixOSTest {tests}/nixos/boot-seam-test.nix')),

    Suite("meta", "Test runner: every test file is registered, every registered path exists", "meta", "python",
          "coeltest/test_registry.py"),

    Suite("hyprland-swipe", "Hyprland grid-swipe patch (synthetic trackpad swipes in a nested Hyprland)", "hyprland", "manual",
          "hyprland-swipe", ("manual",),
          note="Build tests/hyprland-swipe/plugin.nix against the patched Hyprland and load it into a throwaway nested Hyprland; see TODO.md."),
    Suite("theme-visual", "Theme check: palette, notifications, rofi, borders, hyprlock (look at it)", "theme", "manual",
          "home/theme/theme-test.sh", ("manual",), repo_path=True, note="Interactive and visual: run `coel-theme-test`."),
    Suite("plymouth-boot-sync", "Theme switch: boot-time Plymouth splash swap against a synthetic initrd", "theme",
          "python", "plymouth_boot_sync/test_coel_plymouth_boot_sync.py", ("unit",), cmds=("cpio", "zstd", "find"),
          nix=("cpio", "zstd", "findutils")),
]

# Files in tests/ that are fixtures / helpers, not suites.
SUPPORT = {
    "gcast/mock_cast.py", "miracast/mock_portal.py", "miracast/mock_sink.py", "miracast/mock_wpa.py", "miracast/portal_e2e.py",
    "miracast/integration.sh", "hyprland-swipe/plugin.nix", "hyprland-swipe/swipetest.cpp",
    "bitwarden_unlock/host.py", "secrets/memscan.py",
}
