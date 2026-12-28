"""Rebuild from the local store only, setting aside whichever uncommitted
changes are the reason something needs network -- not every build that
needs *something* new is a network problem: a regular derivation is always
sandboxed with no network access at all, connectivity or not, so it builds
fine from cached sources regardless. Only a fixed-output derivation
(fetchurl, fetchFromGitHub, and the like) can reach network, and only when
its content isn't already in the store. `nix build --dry-run` never
executes a builder either way, so checking the plan for one of those is
itself always network-free.

Tries the flake as committed+uncommitted first. If that needs a fetch,
bisects the working tree, reverting one uncommitted file to its committed
content at a time until the fetch clears, then restoring whichever of those
turn out not to have mattered -- by content capture/restore, not `git
stash`'s own push/pop stack, since re-stashing a file mid-loop (when it
turns out still needed) shifts what the *next* pop actually targets and can
end up keeping the wrong file aside. Only once the final set is known does
it stash those (tagged "coel-rebuild-offline: <path>") for a plain `git
stash pop` once back online, then switches to that reduced config. If
reverting every uncommitted file still doesn't clear it, the problem
predates your pending edits -- restores them and reports what's missing
instead of guessing further.
"""
import json
import os
import subprocess
import sys

FLAKE = os.path.expanduser("~/.nixos")
HOST = "@host@"
TARGET = f".#nixosConfigurations.{HOST}.config.system.build.toplevel"
TAG = "coel-rebuild-offline:"


def run(argv, check=False):
    return subprocess.run(argv, cwd=FLAKE, text=True, capture_output=True, check=check)


def fetch_needing_drvs():
    """drvPaths a real build would need to fetch over the network.

    `--json` here only reports the outermost target, not its transitive
    closure (the human-readable "these N derivations will be built:" plan,
    printed either way, is the complete one) -- so this reads that plan
    back out of `--log-format internal-json` instead, which puts the same
    text in a parseable "msg" event per line rather than human formatting.
    """
    r = run(["nix", "build", TARGET, "--offline", "--dry-run",
             "--log-format", "internal-json", "--no-link"])
    if r.returncode != 0:
        print(r.stderr, file=sys.stderr)
        sys.exit("coel-rebuild-offline: evaluation failed -- not a network problem, see above")
    drvs = []
    for line in r.stderr.splitlines():
        if not line.startswith("@nix "):
            continue
        event = json.loads(line[len("@nix "):])
        msg = event.get("msg", "").strip() if event.get("action") == "msg" else ""
        if msg.startswith("/nix/store/") and msg.endswith(".drv"):
            drvs.append(msg)
    if not drvs:
        return []
    # Keyed by bare filename ("<hash>-<name>.drv"), not the full store path,
    # and (depending on version) wrapped in one more "derivations" level.
    info = json.loads(run(["nix", "derivation", "show", *drvs], check=True).stdout)
    derivations = info.get("derivations", info)
    return [drv for drv in drvs
            if any("hash" in out for out in
                   derivations[os.path.basename(drv)].get("outputs", {}).values())]


def dirty_files():
    """Paths git status shows as changed, best-effort on renames (rare for
    the small config edits this tool is meant for)."""
    entries = run(["git", "status", "--porcelain=v1", "-z"], check=True).stdout.split("\0")
    return [e[3:] for e in entries if e and not e.startswith("R")]


def tracked_in_head(path):
    return run(["git", "cat-file", "-e", f"HEAD:{path}"]).returncode == 0


def capture(path):
    """Current on-disk bytes, or None if a pending deletion (tracked in
    HEAD but absent from the working tree)."""
    full = os.path.join(FLAKE, path)
    return open(full, "rb").read() if os.path.exists(full) else None


def apply_capture(path, content):
    """Puts the working tree back to exactly what capture() saw."""
    full = os.path.join(FLAKE, path)
    if content is None:
        if os.path.exists(full):
            os.remove(full)
    else:
        with open(full, "wb") as fh:
            fh.write(content)


def revert_to_head(path):
    if tracked_in_head(path):
        run(["git", "checkout", "HEAD", "--", path], check=True)
    else:
        full = os.path.join(FLAKE, path)
        if os.path.exists(full):
            os.remove(full)


def stash_current(path):
    """Stashes whatever the working tree holds for path right now (expected
    to be its original dirty content), which also reverts path to HEAD."""
    run(["git", "stash", "push", "-u", "-m", f"{TAG} {path}", "--", path], check=True)


def pop_mine():
    """Pops only stashes this run pushed, so a pre-existing stash of the
    user's own is never touched. Safe in any order since the final stash
    step below never interleaves pushes with pops."""
    while True:
        top = run(["git", "stash", "list"]).stdout.split("\n", 1)[0]
        if TAG not in top:
            return
        run(["git", "stash", "pop"], check=True)


def switch():
    return subprocess.run(
        ["sudo", "nixos-rebuild", "switch", "--flake", f"{FLAKE}#{HOST}",
         "--offline", "--no-net", "--no-write-lock-file"],
        cwd=FLAKE,
    ).returncode


def main():
    missing = fetch_needing_drvs()
    if not missing:
        print("Nothing needs fetching -- rebuilding from the local store only.")
        sys.exit(switch())

    print(f"{len(missing)} derivation(s) need something not already in the store; "
          "checking whether your uncommitted changes are why.")
    files = dirty_files()
    if not files:
        sys.exit("coel-rebuild-offline: nothing's offline-buildable right now, and there are no "
                 "uncommitted changes to set aside -- this isn't fixable by isolating pending edits.")

    backup = {f: capture(f) for f in files}

    # Phase 1: revert one at a time until the fetch clears.
    reverted = []
    for f in files:
        revert_to_head(f)
        reverted.append(f)
        missing = fetch_needing_drvs()
        print(f"  set aside {f} ({len(missing)} still missing)")
        if not missing:
            break
    else:
        for f in reversed(reverted):
            apply_capture(f, backup[f])
        sys.exit("coel-rebuild-offline: even with every uncommitted change set aside, something "
                 "already committed needs network. Restored your changes -- nothing to do offline.")

    # Phase 2: restore whichever of those turn out not to matter.
    needed = []
    for f in reversed(reverted):
        apply_capture(f, backup[f])
        if fetch_needing_drvs():
            revert_to_head(f)
            needed.append(f)
        else:
            print(f"  {f} wasn't actually the problem, restored")
    needed.reverse()

    print("Rebuilding offline with these set aside (run `git stash pop` once you're back online):")
    for f in needed:
        apply_capture(f, backup[f])   # bring its real content back once more
        stash_current(f)              # ... then stash it, reverting it to HEAD again
        print(f"  {f}")

    status = switch()
    if status != 0:
        print("coel-rebuild-offline: switch failed -- restoring every change before exiting.",
              file=sys.stderr)
        pop_mine()
    sys.exit(status)


if __name__ == "__main__":
    main()
