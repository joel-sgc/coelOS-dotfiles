#!/usr/bin/env python3
"""Fills in a real desktop screenshot for any theme that doesn't already
have one in assets/screenshots/ -- boots the REAL home.nix (real
Hyprland, real Quickshell panel, real widgets/border/wallpaper) in a
NixOS VM (tests/nixos/theme-screenshot.nix), auto-logged-in, with that
theme set in a throwaway copy of settings.toml (the real one is never
touched), and grabs one frame via QEMU's own screendump once the panel
is up. No live session, no manual capture.

Safe to re-run any time: a theme that already has a screenshot (real or
generated) is left untouched, so this only ever does work for a newly
registered theme.

Usage: scripts/coel-generate-theme-screenshots.py
"""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PALETTES_DIR = os.path.join(REPO, "home", "theme", "palettes")
SCREENSHOTS_DIR = os.path.join(REPO, "assets", "screenshots")

# Bare Nix path literals only, no quoting -- these need to resolve as real
# path values (not strings) so `import`/`getFlake` read them at eval time,
# and so ${...} interpolation inside the repoTree builder below actually
# copies them into the store before the sandboxed build runs.
EXPR_TEMPLATE = """
let
  repoPath = {repo};
  flake = builtins.getFlake (toString repoPath);
  pkgs = import flake.inputs.nixpkgs {{ system = "x86_64-linux"; }};
  lib = pkgs.lib;
  host = import (repoPath + "/lib/host.nix") {{
    inherit lib;
    name = "screenshot-vm";
    file = {host_file};
  }};
  repoTree = pkgs.runCommand "repo-theme-{name}" {{}} ''
    cp -r ${{repoPath}} $out
    chmod -R u+w $out
    rm -rf $out/.git
    install -m644 ${{{settings_file}}} $out/settings.toml
  '';
in
pkgs.testers.runNixOSTest (import (repoPath + "/tests/nixos/theme-screenshot.nix") {{
  inherit pkgs host repoTree;
  inherit (flake) inputs;
}})
"""


def build_screenshot(name, out_dir):
    settings_path = os.path.join(REPO, "settings.toml")
    with open(settings_path) as f:
        settings_text = f.read()
    new_settings_text, n = re.subn(
        r'(\[theme\]\s*\n\s*active\s*=\s*)"[^"]*"', rf'\1"{name}"', settings_text,
    )
    if n != 1:
        sys.exit(f"coel-generate-theme-screenshots: couldn't find [theme].active in {settings_path}")

    with tempfile.NamedTemporaryFile("w", suffix=".toml", delete=False) as f:
        f.write(new_settings_text)
        settings_tmp = f.name
    with tempfile.NamedTemporaryFile("w", suffix=".nix", delete=False) as f:
        f.write('{ user.name = "alice"; stateVersion = "26.05"; }')
        host_tmp = f.name

    expr = EXPR_TEMPLATE.format(repo=REPO, host_file=host_tmp, settings_file=settings_tmp, name=name)

    try:
        out = subprocess.run(
            ["nix", "build", "--impure", "--no-link", "--print-out-paths", "-L", "--expr", expr],
            cwd=REPO, check=True, capture_output=True, text=True,
        )
    finally:
        os.unlink(settings_tmp)
        os.unlink(host_tmp)
    store_out = out.stdout.strip().splitlines()[-1]
    shutil.copyfile(os.path.join(store_out, "frame.png"), os.path.join(out_dir, f"theme-{name}.png"))


def main():
    for palette_path in sorted(glob.glob(os.path.join(PALETTES_DIR, "*.nix"))):
        name = os.path.splitext(os.path.basename(palette_path))[0]
        dest = os.path.join(SCREENSHOTS_DIR, f"theme-{name}.png")
        if os.path.isfile(dest):
            print(f"skip {name} (already has a screenshot)")
            continue
        print(f"=== {name} ===")
        build_screenshot(name, SCREENSHOTS_DIR)
        print(f"saved {dest}")


if __name__ == "__main__":
    main()
