{ config, lib, pkgs, ... }:

with lib;

let
  cfg = config.filesystemSupport;
in
{
  ##############################################################################
  # Cross-platform filesystem support (HFS+ / APFS / NTFS / exFAT)
  #
  # Kernel-level mount support is always on (see `config` below); the
  # options here only toggle userspace convenience tools per filesystem --
  # see each option's own description for specifics.
  ##############################################################################

  options.filesystemSupport = {
    ntfs.extraTools = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install ntfs3g (mkfs.ntfs/mkntfs, ntfsfix, ntfsresize). The ntfs3
        kernel driver (actual read/write mount support) is mainline and
        stays available regardless of this option.
      '';
    };

    hfs.extraTools = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install hfsprogs (mkfs.hfsplus, fsck.hfsplus). The hfsplus kernel
        driver (actual read/write mount support) is mainline and stays
        available regardless of this option.
      '';
    };

    apfs.extraTools = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Install apfsprogs (mkfs.apfs, fsck.apfs -- experimental) and
        apfs-fuse (read-only fallback + `apfs-fuse -l` volume listing). The
        apfs kernel module itself -- the actual read/write mount capability
        -- is wired up unconditionally below and is unaffected by this
        option.
      '';
    };

    exfat.extraTools = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Install exfatprogs (mkfs.exfat, fsck.exfat). The exfat kernel
        driver (actual read/write mount support) is mainline and stays
        available regardless of this option. Defaults off since NTFS is
        the cross-platform format currently in use.
      '';
    };
  };

  config = {
    # Kernel-level support, unconditional. HFS+ is mainline; APFS needs the
    # out-of-tree module listed and built explicitly.
    #
    # HFS+: a journaled volume not cleanly unmounted from a Mac refuses an
    # rw mount unless forced: `mount -t hfsplus -o rw,force ...`.
    #
    # APFS: write support is experimental upstream (linux-apfs-rw, keep
    # backups), no FileVault support. A physical partition is usually an
    # APFS *container* holding multiple *volumes* -- `apfs-fuse -l` lists
    # them, pick one with `mount -t apfs -o vol=N ...`.
    #
    # Doesn't load under lockdown on Fedora's signed kernel
    # (hosts/coelos/fortnite.nix, eacnix.mode = "system"): it's unsigned and
    # locally built. Set that back to "specialisation" to get it back.
    boot.kernelModules = [ "hfsplus" "apfs" ];
    boot.extraModulePackages = [ config.boot.kernelPackages.apfs ];

    environment.systemPackages = with pkgs;
      optional cfg.ntfs.extraTools ntfs3g
      ++ optional cfg.hfs.extraTools hfsprogs
      ++ optionals cfg.apfs.extraTools [ apfsprogs apfs-fuse ]
      ++ optional cfg.exfat.extraTools exfatprogs;
  };
}
