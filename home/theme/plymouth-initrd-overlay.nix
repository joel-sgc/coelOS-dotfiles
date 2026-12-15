# A small, standalone cpio archive that overrides this theme's Plymouth
# files inside an *already-built* initrd, without rebuilding it.
#
# Linux's initramfs unpacker accepts multiple cpio archives concatenated in
# one file (that's how microcode updates are layered on, and how
# /nix/store/<hash>-initrd-linux-*/initrd is itself built: a small
# uncompressed early-microcode cpio followed by the real, zstd-compressed
# root). A later archive's entries replace an earlier archive's entries at
# the same path, type included -- so appending this after the real initrd
# replaces /etc/plymouth/themes (a symlink into a per-build, per-theme
# /nix/store path there) with a plain directory holding this theme's own
# recolored files instead, no matter which generation's initrd it's
# appended to.
#
# Built once per theme (home/theme/precomputed.nix-style), consumed by
# modules/plymouth-boot-sync.nix's root helper, which regenerates each
# ESP-installed generation's initrd as `cat <pristine original> <this>`
# whenever coel-theme-switch runs -- so the boot-time splash can update
# without a rebuild, the one thing that used to be a hard "rebuild only"
# ceiling (modules/boot-splash.nix's own comment on why: there's no
# runtime-writable path early boot otherwise consults).
{ pkgs, lib, theme }:
let
  assets = import ./plymouth-assets.nix { inherit pkgs lib theme; };
  strip = lib.removePrefix "#";
  # Fixed and predictable -- not a /nix/store path, since this same overlay
  # has to work unmodified against whichever generation's initrd it lands
  # on, and don't carry their own per-generation store hash.
  fixedDir = "/etc/plymouth/themes/coelos";
in
pkgs.runCommand "coelos-plymouth-initrd-overlay.cpio.zst" { nativeBuildInputs = [ pkgs.cpio pkgs.zstd ]; } ''
  root=overlay-root
  mkdir -p "$root/etc/plymouth/themes/coelos"
  cp ${assets}/* "$root/etc/plymouth/themes/coelos/"
  cp ${../../assets/plymouth-theme}/coelos.plymouth "$root/etc/plymouth/themes/coelos/coelos.plymouth"
  chmod -R u+w "$root"

  sed -i \
    -e "s@^ImageDir=.*@ImageDir=${fixedDir}@" \
    -e "s@^ScriptFile=.*@ScriptFile=${fixedDir}/coelos.script@" \
    -e "s@^ConsoleLogBackgroundColor=.*@ConsoleLogBackgroundColor=0x${strip theme.base}@" \
    "$root/etc/plymouth/themes/coelos/coelos.plymouth"

  # newc, zstd-compressed: exactly how nixpkgs' own append-initrd-secrets
  # (nixos/modules/system/boot/stage-1.nix) appends extra content onto an
  # already-built initrd -- a second independent zstd frame, which zstd's
  # own frame-concatenation support (and so the kernel's initramfs
  # unpacker, which is what that mechanism depends on in production)
  # decompresses as a distinct following segment. Parent directories must
  # be listed before their children for the archive to unpack correctly;
  # find's default traversal already visits each directory before
  # descending into it, so no extra sorting is needed.
  cd "$root"
  find . -mindepth 1 | sed 's,^\./,,' | cpio -o -H newc | zstd -q -o $out
''
