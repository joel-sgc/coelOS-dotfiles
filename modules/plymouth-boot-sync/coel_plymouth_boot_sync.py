#!/usr/bin/env python3
"""Update the eac boot path's own already-installed Plymouth splash for
the *current* generation, in place -- no rebuild, no new boot entry.
Run as root via pkexec (modules/plymouth-boot-sync's polkit action,
triggered by coel-theme-switch, home/theme-cache.nix).

Usage: coel-plymouth-boot-sync <manifest.json> <theme-name>

Always rebuilds from the pristine /nix/store initrd (never from whatever
is currently on the ESP), so repeated calls for different themes never
compound -- each call starts over from the untouched original.

Why this technique (decompress, swap this theme's files in at the same
path inside the initrd, recompress, overwrite the ESP copy) rather than
something simpler: confirmed live (scripts/coel-plymouth-test-boot.py, the
throwaway tool this was proven against first) that appending a small
overlay cpio segment -- simpler, and how nixpkgs' own
append-initrd-secrets extends an initrd without a rebuild -- doesn't work
here, because /etc/plymouth/themes inside the initrd is a symlink into a
per-generation /nix/store path, and cpio extraction won't replace a
symlink with a directory. Swapping the files at that resolved store path
instead (same file, same type) is the same safe pattern
append-initrd-secrets itself relies on, just computed per-run since the
hash differs by generation.
"""
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile

ESP_EACNIX = "/boot/EFI/eacnix"
KERNELS_DIR = os.path.join(ESP_EACNIX, "kernels")
ZSTD_MAGIC = bytes.fromhex("28b52ffd")


def log(msg):
    print(f"coel-plymouth-boot-sync: {msg}", file=sys.stderr)


def store_file_name(path):
    """Same encoding as eacnix-boot.py's own: `/nix/store/<hash>-<name>/<file>`
    -> `<hash>-<name>-<file>` -- so this finds exactly the file eacnix-boot
    already installed for this generation, without guessing."""
    real = os.path.realpath(path)
    return f"{os.path.basename(os.path.dirname(real))}-{os.path.basename(real)}"


def main():
    if len(sys.argv) != 3:
        sys.exit(f"usage: {sys.argv[0]} <manifest.json> <theme-name>")
    manifest_path, theme_name = sys.argv[1], sys.argv[2]
    if os.geteuid() != 0:
        sys.exit("coel-plymouth-boot-sync: must run as root")

    # The only input that crosses into root -- validated against a fixed,
    # build-time list, same precedent as modules/system-job/coel_job.py's
    # own parse_job().
    with open(manifest_path) as f:
        bundles = json.load(f)
    if theme_name not in bundles:
        sys.exit(f"coel-plymouth-boot-sync: unknown theme {theme_name!r}")
    plymouth_dir = os.path.join(bundles[theme_name], "plymouth")
    if not os.path.isdir(plymouth_dir):
        sys.exit(f"coel-plymouth-boot-sync: {plymouth_dir} doesn't exist")

    if not os.path.isdir(ESP_EACNIX):
        log("no eac boot path installed on this system, nothing to do")
        return
    # /nix/var/nix/profiles/system, not /run/current-system: a specialisation
    # is never its own profile generation, only a subdirectory of the base
    # one, so the profile link is always the base toplevel regardless of
    # which specialisation is currently booted. /run/current-system isn't --
    # booted into eac itself, it IS the eac toplevel already, which has no
    # specialisation/eac of its own (no self-nesting), so looking there
    # would wrongly report "no eac specialisation" every time you're
    # actually running it.
    toplevel = os.path.realpath("/nix/var/nix/profiles/system")
    eac_toplevel = os.path.join(toplevel, "specialisation", "eac")
    if not os.path.isdir(eac_toplevel):
        log("this generation has no eac specialisation, nothing to do")
        return
    initrd = os.path.realpath(os.path.join(eac_toplevel, "initrd"))

    esp_name = store_file_name(initrd)
    esp_path = os.path.join(KERNELS_DIR, esp_name)
    if not os.path.isfile(esp_path):
        log(f"{esp_path} isn't installed yet -- run a real rebuild first, nothing to do")
        return

    with tempfile.TemporaryDirectory(dir="/var/tmp") as tmp:
        data = open(initrd, "rb").read()
        zoff = data.find(ZSTD_MAGIC, 0, 8 * 1024 * 1024)
        if zoff < 0:
            sys.exit("coel-plymouth-boot-sync: couldn't find the zstd-compressed segment")
        microcode = data[:zoff]
        zstd_path = os.path.join(tmp, "main.zst")
        with open(zstd_path, "wb") as f:
            f.write(data[zoff:])

        extract_dir = os.path.join(tmp, "root")
        os.makedirs(extract_dir)
        with open(zstd_path, "rb") as zf:
            zstd_p = subprocess.Popen(["zstd", "-dc"], stdin=zf, stdout=subprocess.PIPE)
            cpio_p = subprocess.run(
                ["cpio", "-idm", "--no-absolute-filenames"], stdin=zstd_p.stdout, cwd=extract_dir
            )
            zstd_p.stdout.close()
            zstd_p.wait()
            if zstd_p.returncode != 0 or cpio_p.returncode != 0:
                sys.exit("coel-plymouth-boot-sync: extracting the original initrd failed")

        matches = glob.glob(os.path.join(extract_dir, "nix/store/*-plymouth-initrd-themes/coelos"))
        if len(matches) != 1:
            sys.exit(f"coel-plymouth-boot-sync: expected exactly one theme dir in the initrd, found {len(matches)}")
        target = matches[0]
        # cpio extracts files read-only (mode 555); confirmed live that a
        # plain copy-over fails with Permission denied without this.
        subprocess.run(["chmod", "-R", "u+w", target], check=True)
        for name in os.listdir(plymouth_dir):
            shutil.copyfile(os.path.join(plymouth_dir, name), os.path.join(target, name))

        repacked_cpio = os.path.join(tmp, "repacked.cpio")
        with open(repacked_cpio, "wb") as out:
            find_p = subprocess.Popen(["find", ".", "-mindepth", "1"], cwd=extract_dir, stdout=subprocess.PIPE)
            cpio_p = subprocess.run(["cpio", "-o", "-H", "newc"], stdin=find_p.stdout, cwd=extract_dir, stdout=out)
            find_p.stdout.close()
            find_p.wait()
            if cpio_p.returncode != 0:
                sys.exit("coel-plymouth-boot-sync: repacking the cpio archive failed")

        new_initrd = os.path.join(tmp, "new-initrd")
        with open(new_initrd, "wb") as out:
            out.write(microcode)
            zc = subprocess.run(["zstd", "-q", "-c", repacked_cpio], stdout=out)
            if zc.returncode != 0:
                sys.exit("coel-plymouth-boot-sync: recompressing failed")

        tmp_dest = esp_path + ".coel-sync.tmp"
        shutil.copyfile(new_initrd, tmp_dest)
        os.replace(tmp_dest, esp_path)
        log(f"updated {esp_path} for {theme_name}")


if __name__ == "__main__":
    main()
