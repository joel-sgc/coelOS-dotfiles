"""coel-files previews (modules/files/coel_preview.py), asked for over the helper's protocol on throwaway files."""

import os
import shutil
import struct
import subprocess
import sys
import tarfile
import unittest
import zlib
from urllib.parse import unquote, urlsplit

from test_coel_files import HelperCase


def png(width, height):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + b"\x80\x80\x80" * width for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def jpeg(width, height, orientation=None):
    """A JPEG, with the EXIF tag cameras use to say which way up it goes (1 as stored, 6 and 8 a quarter turn)."""
    import gi
    gi.require_version("GdkPixbuf", "2.0")
    from gi.repository import GdkPixbuf
    picture = GdkPixbuf.Pixbuf.new(GdkPixbuf.Colorspace.RGB, False, 8, width, height)
    picture.fill(0x808080FF)
    data = bytes(picture.save_to_bufferv("jpeg", [], [])[1])
    if orientation is None:
        return data
    # Exif header, a big-endian TIFF with one entry: tag 0x0112 (orientation), a short
    tiff = b"MM\0*" + struct.pack(">IHHHIHHI", 8, 1, 0x0112, 3, 1, orientation, 0, 0)
    body = b"Exif\0\0" + tiff
    return data[:2] + b"\xff\xe1" + struct.pack(">H", len(body) + 2) + body + data[2:]


def pdf(title):
    objects = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
               b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 300]>>", b"<</Title(" + title + b")>>"]
    out, offsets = b"%PDF-1.4\n", []
    for n, body in enumerate(objects, 1):
        offsets.append(len(out))
        out += b"%d 0 obj\n%s\nendobj\n" % (n, body)
    table = b"xref\n0 5\n0000000000 65535 f \n" + b"".join(b"%010d 00000 n \n" % o for o in offsets)
    return out + table + b"trailer\n<</Size 5/Root 1 0 R/Info 4 0 R>>\nstartxref\n%d\n%%%%EOF\n" % len(out)


class Previews(HelperCase):
    def preview(self, name, req=1):
        self.send({"op": "preview", "req": req, "uri": (self.dir / name).as_uri()})
        return self.reply(timeout=30)

    def picture(self, reply):
        path = unquote(urlsplit(reply["picture"]).path)
        with open(path, "rb") as f:
            self.assertEqual(f.read(4), b"\x89PNG")
        return path

    def test_text_whatever_it_is_called(self):
        (self.dir / "notes").write_text("one\n\ttwo\n")
        (self.dir / "app.ts").write_text("let a = 1;\n")
        r = self.preview("notes")
        self.assertEqual((r["type"], r["lines"], r["more"]), ("text", ["one", "    two"], False))
        self.assertEqual(self.preview("app.ts")["type"], "text")

    def test_long_text_is_cut_between_characters(self):
        (self.dir / "long.txt").write_text("é" * 100_000)
        r = self.preview("long.txt")
        self.assertEqual((r["type"], r["more"], len(r["lines"])), ("text", True, 1))
        self.assertLessEqual(len(r["lines"][0]), 400)

    def test_binary_and_3d_get_no_preview(self):
        (self.dir / "blob").write_bytes(bytes(range(256)))
        (self.dir / "part.stl").write_text("solid part\nendsolid\n")
        self.assertEqual(self.preview("blob")["type"], "none")
        self.assertEqual(self.preview("part.stl")["type"], "none")

    def test_a_pipe_is_never_opened(self):
        os.mkfifo(self.dir / "pipe")
        self.assertEqual(self.preview("pipe")["type"], "none")
        os.symlink("/dev/zero", self.dir / "zero")
        self.assertEqual(self.preview("zero")["type"], "none")

    def test_a_missing_file(self):
        self.assertEqual(self.preview("gone")["type"], "none")

    def test_a_folder(self):
        (self.dir / "d").mkdir()
        (self.dir / "d" / "b.txt").write_text("xx")
        (self.dir / "d" / ".hidden").touch()
        (self.dir / "d" / "z").mkdir()
        r = self.preview("d")
        self.assertEqual([(i["name"], i["dir"]) for i in r["items"]], [("z", True), ("b.txt", False)])
        self.assertEqual((r["type"], r["count"], r["more"]), ("folder", 2, False))

    @unittest.skipUnless(shutil.which("magick"), "needs ImageMagick")
    def test_a_webp_is_converted_and_measured(self):
        if subprocess.run(["magick", "-size", "1600x800", "xc:gray", str(self.dir / "a.webp")]).returncode:
            self.skipTest("this ImageMagick has no WebP")
        r = self.preview("a.webp")
        self.assertEqual((r["type"], r["width"], r["height"]), ("image", 1600, 800))
        self.assertTrue(unquote(urlsplit(r["picture"]).path).endswith(".png"))

    def test_an_image_is_measured(self):
        (self.dir / "a.png").write_bytes(png(7, 5))
        r = self.preview("a.png")
        self.assertEqual((r["type"], r["width"], r["height"]), ("image", 7, 5))
        self.assertEqual(r["picture"], (self.dir / "a.png").as_uri())

    def test_a_photo_taken_sideways_is_measured_the_way_it_is_seen(self):
        for n, (orientation, size) in enumerate(((None, (40, 20)), (1, (40, 20)), (3, (40, 20)), (6, (20, 40)), (8, (20, 40))), 1):
            (self.dir / f"p{n}.jpg").write_bytes(jpeg(40, 20, orientation))
            r = self.preview(f"p{n}.jpg", req=n)
            self.assertEqual((r["type"], r["width"], r["height"]), ("image", *size), f"orientation {orientation}")

    def test_the_orientation_tag_is_read_either_byte_order_and_junk_is_ignored(self):
        sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "modules", "files"))
        from coel_preview import exif_orientation
        little = b"II*\0" + struct.pack("<IHHHIHHI", 8, 1, 0x0112, 3, 1, 8, 0, 0)
        body = b"Exif\0\0" + little
        self.assertEqual(exif_orientation(b"\xff\xd8\xff\xe1" + struct.pack(">H", len(body) + 2) + body), 8)
        whole = jpeg(40, 20, 6)
        self.assertEqual(exif_orientation(whole), 6)
        for junk in (b"", b"\xff\xd8", b"\x89PNG....", whole[:12], whole[:25], jpeg(4, 4), jpeg(4, 4, 99),
                     b"\xff\xd8\xff\xe1\0\x08Exif\0\0", b"\xff\xd8\xff\xe0\0\0"):
            self.assertEqual(exif_orientation(junk), 1, junk[:20])

    def test_a_broken_jpeg_still_gets_an_answer(self):
        (self.dir / "bad.jpg").write_bytes(jpeg(40, 20, 6)[:60])
        self.assertEqual(self.preview("bad.jpg")["type"], "image")

    def test_a_pdf_page_title_and_cache(self):
        (self.dir / "a report.pdf").write_bytes(pdf(b"Lab 6"))
        r = self.preview("a report.pdf")
        self.assertEqual((r["type"], r["pages"], r["title"]), ("pdf", 1, "Lab 6"))
        first = self.picture(r)
        self.assertTrue(first.startswith(str(self.dir / ".cache" / "coel-files")))
        made = os.stat(first).st_ino
        self.assertEqual(os.stat(self.picture(self.preview("a report.pdf", 2))).st_ino, made)
        self.assertEqual(os.listdir(os.path.dirname(first)), [os.path.basename(first)])

    def test_a_broken_pdf_still_answers(self):
        (self.dir / "bad.pdf").write_bytes(b"%PDF-1.4 nothing here")
        r = self.preview("bad.pdf")
        self.assertEqual((r["type"], r["picture"], r["pages"]), ("pdf", "", 0))

    def test_inside_an_archive(self):
        (self.dir / "inner.txt").write_text("x")
        with tarfile.open(self.dir / "a.tar.gz", "w:gz") as tar:
            tar.add(self.dir / "inner.txt", "top/inner.txt")
        r = self.preview("a.tar.gz")
        self.assertEqual((r["type"], r["items"], r["count"], r["more"]), ("archive", ["top/inner.txt"], 1, False))

    def test_a_huge_archive_listing_is_cut_off(self):
        with tarfile.open(self.dir / "many.tar", "w") as tar:
            for i in range(20_000):
                tar.addfile(tarfile.TarInfo(f"folder/file-with-a-longish-name-{i:06}"))
        r = self.preview("many.tar")
        self.assertEqual((r["type"], len(r["items"]), r["more"]), ("archive", 100, True))

    def test_a_broken_archive(self):
        (self.dir / "bad.zip").write_bytes(b"not a zip")
        self.assertEqual(self.preview("bad.zip")["type"], "none")

    def test_a_video_frame(self):
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=5", "-t", "1",
                        "-c:v", "mpeg4", str(self.dir / "clip.mp4")], check=True)
        r = self.preview("clip.mp4")
        self.assertEqual((r["type"], r["width"], r["height"], r["codec"]), ("video", 64, 48, "mpeg4"))
        self.assertAlmostEqual(r["seconds"], 1, delta=0.3)
        self.picture(r)

    def test_a_newer_preview_replaces_the_older(self):
        (self.dir / "a.pdf").write_bytes(pdf(b"A"))
        (self.dir / "b.txt").write_text("b")
        self.send({"op": "preview", "req": 1, "uri": (self.dir / "a.pdf").as_uri()},
                  {"op": "preview", "req": 2, "uri": (self.dir / "b.txt").as_uri()})
        self.assertEqual(self.reply()["req"], 2)
        self.assertEqual(self.preview("b.txt", 3)["req"], 3)  # nothing late from request 1


if __name__ == "__main__":
    unittest.main()
