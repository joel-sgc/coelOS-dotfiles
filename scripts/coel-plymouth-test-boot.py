#!/usr/bin/env python3
"""Build a TEST eac boot entry with a freshly-recolored Plymouth splash
baked into a repacked initrd. One-off manual tool, not wired into
coel-theme-switch -- doesn't touch any real generation's entry or initrd,
only adds one new, separate entry + initrd file to boot once and check it
actually works, before anything relies on this. Must run as root (writes
to /boot/EFI/eacnix, which is root-only).

Usage: sudo python3 coel-plymouth-test-boot.py <theme-name>

Reads the active system's own eac specialisation (kernel, pristine
initrd, init=, kernel params) and that theme's already-built Plymouth
asset bundle (coel-theme-switch's own manifest, ~/.config/coel/themes.json
-- each bundle's plymouth/ subdir holds coelos.script + the 6 PNGs, built
by home/theme/plymouth-assets.nix / home/theme/precomputed.nix).

How it works: decompresses the real initrd, finds this exact generation's
own plymouth-initrd-themes store path by searching the extracted tree
directly (confirmed live that `nix-store -qR` can't see it -- the
/nix/store path only appears as plain text inside the compressed cpio
content Nix's build-time reference scanner never gets to look inside of,
so it isn't tracked as a closure reference at all; that hash is per-
generation regardless, so this can't be done once and reused anyway),
swaps in the chosen theme's recolored files *at that same path* (same
file, same type -- the pattern nixpkgs' own append-initrd-secrets proves
is safe, not the symlink-replacing-a-directory trick that failed in
testing), repacks and recompresses, and writes it under a new filename
alongside a new BLS entry. Nothing already on the ESP is modified or
removed.
"""
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile

ESP_EACNIX = "/boot/EFI/eacnix"
ENTRIES_DIR = os.path.join(ESP_EACNIX, "entries")
KERNELS_DIR = os.path.join(ESP_EACNIX, "kernels")
ZSTD_MAGIC = bytes.fromhex("28b52ffd")


def log(msg):
    print(f"coel-plymouth-test-boot: {msg}", file=sys.stderr)


def run(argv, **kw):
    return subprocess.run(argv, check=True, **kw)


def store_file_name(path):
    """Same encoding as eacnix-boot.py's own: `/nix/store/<hash>-<name>/<file>`
    -> `<hash>-<name>-<file>` -- so this reuses whatever eacnix-boot already
    installed under that exact name, rather than copying it again."""
    real = os.path.realpath(path)
    return f"{os.path.basename(os.path.dirname(real))}-{os.path.basename(real)}"


def main():
    if len(sys.argv) != 2:
        sys.exit(f"usage: {sys.argv[0]} <theme-name>")
    theme_name = sys.argv[1]
    if os.geteuid() != 0:
        sys.exit("coel-plymouth-test-boot: must run as root (sudo)")

    home = os.environ.get("SUDO_USER_HOME") or os.path.expanduser(f"~{os.environ.get('SUDO_USER', '')}")
    manifest_path = os.path.join(home, ".config/coel/themes.json")
    with open(manifest_path) as f:
        bundles = json.load(f)
    if theme_name not in bundles:
        sys.exit(f"coel-plymouth-test-boot: unknown theme {theme_name!r} -- available: {', '.join(bundles)}")
    plymouth_dir = os.path.join(bundles[theme_name], "plymouth")
    if not os.path.isdir(plymouth_dir):
        sys.exit(f"coel-plymouth-test-boot: {plymouth_dir} doesn't exist")
    log(f"theme assets: {plymouth_dir}")

    toplevel = os.path.realpath("/run/current-system")
    eac_toplevel = os.path.join(toplevel, "specialisation", "eac")
    kernel = os.path.realpath(os.path.join(eac_toplevel, "kernel"))
    initrd = os.path.realpath(os.path.join(eac_toplevel, "initrd"))
    with open(os.path.join(eac_toplevel, "kernel-params")) as f:
        params = f.read().strip()
    log(f"kernel: {kernel}")
    log(f"pristine initrd: {initrd}")

    with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
        data = open(initrd, "rb").read()
        zoff = data.find(ZSTD_MAGIC, 0, 8 * 1024 * 1024)
        if zoff < 0:
            sys.exit("coel-plymouth-test-boot: couldn't find the zstd-compressed segment")
        micro_path = os.path.join(tmp, "microcode.cpio")
        zstd_path = os.path.join(tmp, "main.zst")
        open(micro_path, "wb").write(data[:zoff])
        open(zstd_path, "wb").write(data[zoff:])
        log(f"microcode segment: {zoff} bytes, main (zstd) segment: {len(data) - zoff} bytes")

        extract_dir = os.path.join(tmp, "root")
        os.makedirs(extract_dir)
        with open(zstd_path, "rb") as zf:
            zstd_p = subprocess.Popen(["zstd", "-dc"], stdin=zf, stdout=subprocess.PIPE)
            cpio_p = subprocess.run(
                ["cpio", "-idm", "--no-absolute-filenames"],
                stdin=zstd_p.stdout, cwd=extract_dir,
            )
            zstd_p.stdout.close()
            zstd_p.wait()
            if zstd_p.returncode != 0 or cpio_p.returncode != 0:
                sys.exit("coel-plymouth-test-boot: extracting the original initrd failed")
        log("extracted the original initrd")

        matches = glob.glob(os.path.join(extract_dir, "nix/store/*-plymouth-initrd-themes/coelos"))
        if not matches:
            sys.exit("coel-plymouth-test-boot: no */plymouth-initrd-themes/coelos found in the extracted initrd")
        if len(matches) > 1:
            sys.exit(f"coel-plymouth-test-boot: found more than one candidate, aborting: {matches}")
        target = matches[0]
        log(f"theme path inside the initrd: {target[len(extract_dir):]}")
        # cpio extracts files read-only (mode 555); confirmed live that a
        # plain copy-over fails with Permission denied without this.
        run(["chmod", "-R", "u+w", target])
        for name in os.listdir(plymouth_dir):
            shutil.copyfile(os.path.join(plymouth_dir, name), os.path.join(target, name))
        log(f"swapped in {theme_name}'s recolored files at {target}")

        repacked_cpio = os.path.join(tmp, "repacked.cpio")
        with open(repacked_cpio, "wb") as out:
            find_p = subprocess.Popen(["find", ".", "-mindepth", "1"], cwd=extract_dir, stdout=subprocess.PIPE)
            cpio_p = subprocess.run(["cpio", "-o", "-H", "newc"], stdin=find_p.stdout, cwd=extract_dir, stdout=out)
            find_p.stdout.close()
            find_p.wait()
            if cpio_p.returncode != 0:
                sys.exit("coel-plymouth-test-boot: repacking the cpio archive failed")
        log(f"repacked: {os.path.getsize(repacked_cpio)} bytes")

        new_initrd = os.path.join(tmp, "new-initrd")
        with open(new_initrd, "wb") as out:
            out.write(open(micro_path, "rb").read())
            zc = subprocess.run(["zstd", "-q", "-c", repacked_cpio], stdout=out)
            if zc.returncode != 0:
                sys.exit("coel-plymouth-test-boot: recompressing failed")
        log(f"new initrd: {os.path.getsize(new_initrd)} bytes (original was {len(data)})")

        os.makedirs(KERNELS_DIR, exist_ok=True)
        os.makedirs(ENTRIES_DIR, exist_ok=True)
        dest_initrd_name = f"coel-test-{theme_name}-initrd"
        dest_initrd = os.path.join(KERNELS_DIR, dest_initrd_name)
        tmp_dest = dest_initrd + ".tmp"
        shutil.copyfile(new_initrd, tmp_dest)
        os.replace(tmp_dest, dest_initrd)
        log(f"wrote {dest_initrd}")

        kernel_esp_name = store_file_name(kernel)
        kernel_esp_path = os.path.join(KERNELS_DIR, kernel_esp_name)
        if not os.path.isfile(kernel_esp_path):
            sys.exit(
                f"coel-plymouth-test-boot: expected kernel already on the ESP at "
                f"{kernel_esp_path} (same one eacnix-boot installs normally) -- "
                "run a real `nixos-rebuild switch` at least once first"
            )

        entry_path = os.path.join(ENTRIES_DIR, "coel-test-plymouth.conf")
        entry_text = (
            f"title NixOS EAC (TEST: {theme_name} splash)\n"
            "version 999999\n"
            f"linux /EFI/eacnix/kernels/{kernel_esp_name}\n"
            f"initrd /EFI/eacnix/kernels/{dest_initrd_name}\n"
            f"options init={eac_toplevel}/init {params}\n"
        )
        tmp_entry = entry_path + ".tmp"
        with open(tmp_entry, "w") as f:
            f.write(entry_text)
        os.replace(tmp_entry, entry_path)
        log(f"wrote {entry_path}:")
        sys.stderr.write(entry_text)

    log("done -- nothing existing was touched. Reboot into the firmware boot menu "
        f'(F12 or similar) and pick "NixOS EAC (TEST: {theme_name} splash)" to try it. '
        "To remove this test entry afterward: delete both files just listed above.")


if __name__ == "__main__":
    main()
