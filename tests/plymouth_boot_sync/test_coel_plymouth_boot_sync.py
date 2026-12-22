"""coel-plymouth-boot-sync (modules/plymouth-boot-sync): the initrd
decompress/swap/repack cycle, theme validation, and every "nothing to do"
bail-out, against a synthetic fixture initrd (no root, no real ESP)."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

MODULE = os.path.join(os.path.dirname(__file__), "..", "..", "modules", "plymouth-boot-sync")
sys.path.insert(0, os.path.abspath(MODULE))
import coel_plymouth_boot_sync as c  # noqa: E402

THEME_HASH = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
INITRD_HASH = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"


def _pack_cpio(root):
    cpio_path = root + ".cpio"
    with open(cpio_path, "wb") as out:
        find_p = subprocess.Popen(["find", ".", "-mindepth", "1"], cwd=root, stdout=subprocess.PIPE)
        subprocess.run(["cpio", "-o", "-H", "newc"], stdin=find_p.stdout, cwd=root, stdout=out, check=True)
        find_p.stdout.close()
        find_p.wait()
    return cpio_path


def build_fixture_initrd(tmp, theme_files, microcode=b"FAKE-MICROCODE-SEGMENT"):
    """A synthetic initrd: microcode bytes + zstd(cpio(nix/store/.../coelos/*)).
    theme_files extracted read-only, same as a real cpio -idm would leave them."""
    root = os.path.join(tmp, "initrd-root")
    theme_dir = os.path.join(root, "nix", "store", f"{THEME_HASH}-plymouth-initrd-themes", "coelos")
    os.makedirs(theme_dir)
    for name, content in theme_files.items():
        path = os.path.join(theme_dir, name)
        with open(path, "wb") as f:
            f.write(content)
        os.chmod(path, 0o555)

    cpio_path = _pack_cpio(root)
    initrd_path = os.path.join(tmp, "fake-initrd")
    with open(initrd_path, "wb") as out:
        out.write(microcode)
        out.flush()
        subprocess.run(["zstd", "-q", "-c", cpio_path], stdout=out, check=True)
    return initrd_path, len(microcode)


def read_theme_files(initrd_path, microcode_len):
    """Inverse of build_fixture_initrd: returns {filename: bytes} from
    nix/store/*-plymouth-initrd-themes/coelos inside the given initrd."""
    with tempfile.TemporaryDirectory() as tmp:
        with open(initrd_path, "rb") as f:
            data = f.read()
        magic = data[microcode_len:microcode_len + 4]
        assert magic == c.ZSTD_MAGIC, f"expected zstd magic right after the microcode segment, got {magic!r}"
        zstd_path = os.path.join(tmp, "main.zst")
        with open(zstd_path, "wb") as f:
            f.write(data[microcode_len:])
        extract_dir = os.path.join(tmp, "root")
        os.makedirs(extract_dir)
        with open(zstd_path, "rb") as zf:
            zstd_p = subprocess.Popen(["zstd", "-dc"], stdin=zf, stdout=subprocess.PIPE)
            subprocess.run(["cpio", "-idm", "--no-absolute-filenames"], stdin=zstd_p.stdout, cwd=extract_dir)
            zstd_p.stdout.close()
            zstd_p.wait()
        theme_dir = os.path.join(extract_dir, "nix", "store", f"{THEME_HASH}-plymouth-initrd-themes", "coelos")
        result = {}
        for name in os.listdir(theme_dir):
            with open(os.path.join(theme_dir, name), "rb") as f:
                result[name] = f.read()
        return result


class PlymouthBootSync(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

        self.esp = os.path.join(self.tmp, "esp")
        self.kernels = os.path.join(self.esp, "kernels")
        os.makedirs(self.kernels)

        self.profile = os.path.join(self.tmp, "profile")
        self.eac_toplevel = os.path.join(self.profile, "specialisation", "eac")
        os.makedirs(self.eac_toplevel)

        c.ESP_EACNIX = self.esp
        c.KERNELS_DIR = self.kernels
        c.PROFILE_SYSTEM = self.profile
        c.SCRATCH_DIR = self.tmp

        self.bundle_dir = os.path.join(self.tmp, "bundle")
        os.makedirs(os.path.join(self.bundle_dir, "plymouth"))
        self.manifest_path = os.path.join(self.tmp, "manifest.json")
        with open(self.manifest_path, "w") as f:
            json.dump({"newtheme": self.bundle_dir}, f)

    def install_initrd(self, theme_files, toplevel=None):
        """Builds a fixture initrd, installs it as the given toplevel's (the
        eac specialisation's, by default) pristine store initrd, and
        installs the matching (pristine) copy on the fake ESP -- the state
        a real rebuild leaves behind."""
        toplevel = toplevel if toplevel is not None else self.eac_toplevel
        store_dir = os.path.join(self.tmp, "store", f"{INITRD_HASH}-initrd-linux-fake")
        os.makedirs(store_dir, exist_ok=True)
        initrd_path, microcode_len = build_fixture_initrd(store_dir, theme_files)
        store_initrd = os.path.join(store_dir, "initrd")
        os.replace(initrd_path, store_initrd)

        initrd_link = os.path.join(toplevel, "initrd")
        if os.path.lexists(initrd_link):
            os.remove(initrd_link)
        os.symlink(store_initrd, initrd_link)

        esp_name = c.store_file_name(store_initrd)
        esp_path = os.path.join(self.kernels, esp_name)
        shutil.copyfile(store_initrd, esp_path)
        return esp_path, microcode_len

    def write_bundle_file(self, name, content):
        with open(os.path.join(self.bundle_dir, "plymouth", name), "wb") as f:
            f.write(content)

    # ---- the real swap, end to end ----

    def test_swaps_in_the_new_theme_files_on_the_esp(self):
        esp_path, microcode_len = self.install_initrd({"coelos.script": b"old script", "bullet.png": b"old bullet"})
        self.write_bundle_file("coelos.script", b"new script")
        self.write_bundle_file("bullet.png", b"new bullet")

        c.main([self.manifest_path, "newtheme"])

        files = read_theme_files(esp_path, microcode_len)
        self.assertEqual(files["coelos.script"], b"new script")
        self.assertEqual(files["bullet.png"], b"new bullet")

    def test_works_with_eacnix_mode_system(self):
        """eacnix.mode = "system": no specialisation/eac subdir at all, the
        generation's own initrd already is the eac one."""
        shutil.rmtree(os.path.join(self.profile, "specialisation"))
        esp_path, microcode_len = self.install_initrd(
            {"coelos.script": b"old script"}, toplevel=self.profile
        )
        self.write_bundle_file("coelos.script", b"new script")

        c.main([self.manifest_path, "newtheme"])

        files = read_theme_files(esp_path, microcode_len)
        self.assertEqual(files["coelos.script"], b"new script")

    def test_repeated_calls_never_compound_on_a_previous_switch(self):
        """Always rebuilds from the pristine store initrd, not whatever the
        ESP currently holds -- so switching A -> B -> A ends up back at A's
        exact original content, not some A/B mix."""
        esp_path, microcode_len = self.install_initrd({"coelos.script": b"theme A"})
        self.write_bundle_file("coelos.script", b"theme B")
        c.main([self.manifest_path, "newtheme"])
        self.assertEqual(read_theme_files(esp_path, microcode_len)["coelos.script"], b"theme B")

        with open(self.manifest_path) as f:
            bundles = json.load(f)
        bundle_a = os.path.join(self.tmp, "bundle-a", "plymouth")
        os.makedirs(bundle_a)
        with open(os.path.join(bundle_a, "coelos.script"), "wb") as f:
            f.write(b"theme A")
        bundles["oldtheme"] = os.path.dirname(bundle_a)
        with open(self.manifest_path, "w") as f:
            json.dump(bundles, f)

        c.main([self.manifest_path, "oldtheme"])
        self.assertEqual(read_theme_files(esp_path, microcode_len)["coelos.script"], b"theme A")

    # ---- every "nothing to do" bail-out, none of them an error ----

    def test_no_eac_boot_path_installed_is_a_quiet_noop(self):
        shutil.rmtree(self.esp)
        c.main([self.manifest_path, "newtheme"])  # must not raise

    def test_no_eac_specialisation_is_a_quiet_noop(self):
        shutil.rmtree(os.path.join(self.profile, "specialisation"))
        c.main([self.manifest_path, "newtheme"])  # must not raise

    def test_esp_not_yet_installed_is_a_quiet_noop(self):
        # eac specialisation exists, but no rebuild has ever put its initrd
        # on the ESP yet.
        os.makedirs(os.path.join(self.tmp, "store", f"{INITRD_HASH}-initrd-linux-fake"), exist_ok=True)
        store_initrd = os.path.join(self.tmp, "store", f"{INITRD_HASH}-initrd-linux-fake", "initrd")
        with open(store_initrd, "wb") as f:
            f.write(b"irrelevant")
        os.symlink(store_initrd, os.path.join(self.eac_toplevel, "initrd"))
        c.main([self.manifest_path, "newtheme"])  # must not raise

    # ---- real errors ----

    def test_unknown_theme_name_exits(self):
        self.install_initrd({"coelos.script": b"x"})
        with self.assertRaises(SystemExit):
            c.main([self.manifest_path, "no-such-theme"])

    def test_missing_plymouth_subdir_exits(self):
        self.install_initrd({"coelos.script": b"x"})
        shutil.rmtree(os.path.join(self.bundle_dir, "plymouth"))
        with self.assertRaises(SystemExit):
            c.main([self.manifest_path, "newtheme"])

    def test_wrong_argument_count_exits(self):
        with self.assertRaises(SystemExit):
            c.main([self.manifest_path])


class StoreFileName(unittest.TestCase):
    def test_encodes_hash_name_and_filename(self):
        with tempfile.TemporaryDirectory() as tmp:
            store_dir = os.path.join(tmp, "abc123-initrd-linux-6.18")
            os.makedirs(store_dir)
            path = os.path.join(store_dir, "initrd")
            open(path, "wb").close()
            self.assertEqual(c.store_file_name(path), "abc123-initrd-linux-6.18-initrd")

    def test_resolves_through_a_symlink(self):
        with tempfile.TemporaryDirectory() as tmp:
            store_dir = os.path.join(tmp, "abc123-initrd-linux-6.18")
            os.makedirs(store_dir)
            real = os.path.join(store_dir, "initrd")
            open(real, "wb").close()
            link = os.path.join(tmp, "initrd-link")
            os.symlink(real, link)
            self.assertEqual(c.store_file_name(link), "abc123-initrd-linux-6.18-initrd")


if __name__ == "__main__":
    unittest.main()
