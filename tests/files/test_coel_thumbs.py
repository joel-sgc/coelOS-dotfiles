"""coel-files thumbnails (modules/files/coel_thumbs.py): the shared freedesktop cache, on throwaway files."""

import hashlib
import os
import shutil
import subprocess
import unittest
from urllib.parse import unquote, urlsplit

from test_coel_files import HelperCase
from test_coel_preview import pdf, png


class Thumbs(HelperCase):
    def ask(self, *names, **more):
        uris = [(self.dir / n).as_uri() for n in names]
        self.send({"op": "thumbs", "uris": uris, **more})
        got = {}
        for _ in uris:
            r = self.reply(timeout=30)
            self.assertEqual(r["event"], "thumb")
            got[unquote(r["uri"].rsplit("/", 1)[1])] = unquote(urlsplit(r["thumb"]).path)
        return got

    def size_of(self, path):
        with open(path, "rb") as f:
            head = f.read(24)
        return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")

    def test_where_every_app_looks_with_uri_and_time(self):
        (self.dir / "a pic.png").write_bytes(png(600, 300))
        made = self.ask("a pic.png")["a pic.png"]
        uri = (self.dir / "a pic.png").as_uri()
        self.assertEqual(made, str(self.dir / ".cache/thumbnails/large" / (hashlib.md5(uri.encode()).hexdigest() + ".png")))
        self.assertEqual(self.size_of(made), (256, 128))
        data = open(made, "rb").read()
        self.assertIn(b"Thumb::URI\0" + uri.encode(), data)
        self.assertIn(b"Thumb::MTime\0" + str(int(os.stat(self.dir / "a pic.png").st_mtime)).encode(), data)
        self.assertEqual(os.stat(made).st_mode & 0o777, 0o600)
        self.assertEqual(os.listdir(os.path.dirname(made)), [os.path.basename(made)])

    def test_made_once_until_the_file_changes(self):
        picture = self.dir / "a.png"
        picture.write_bytes(png(40, 40))
        os.utime(picture, (1000, 1000))
        made = self.ask("a.png")["a.png"]
        first = os.stat(made).st_ino
        self.assertEqual(os.stat(self.ask("a.png")["a.png"]).st_ino, first)
        picture.write_bytes(png(40, 20))
        os.utime(picture, (2000, 2000))
        self.assertEqual(self.size_of(self.ask("a.png")["a.png"])[1] * 2, self.size_of(made)[0])
        self.assertNotEqual(os.stat(made).st_ino, first)

    @unittest.skipUnless(shutil.which("magick"), "needs ImageMagick")
    def test_webp_and_heic_by_imagemagick(self):
        for name in ("a.webp", "b.heic", "c.avif"):
            if subprocess.run(["magick", "-size", "600x300", "xc:gray", str(self.dir / name)]).returncode:
                continue   # this ImageMagick lacks that codec
            self.assertEqual(self.size_of(self.ask(name)[name]), (256, 128), name)

    def test_a_pdf_and_a_video(self):
        (self.dir / "doc.pdf").write_bytes(pdf(b"x"))
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=5", "-t", "1",
                        "-c:v", "mpeg4", str(self.dir / "clip.mp4")], check=True)
        for path in self.ask("doc.pdf", "clip.mp4").values():
            self.assertEqual(max(self.size_of(path)), 256)

    def test_what_cannot_have_one_says_so(self):
        (self.dir / "broken.png").write_bytes(b"not a picture")
        (self.dir / "notes.txt").write_text("x")
        os.mkfifo(self.dir / "pipe.png")
        got = self.ask("broken.png", "notes.txt", "pipe.png", "gone.png")
        self.assertEqual(set(got.values()), {""})
        self.assertEqual(self.ask("broken.png"), {"broken.png": ""})
        self.assertEqual(os.listdir(self.dir / ".cache/thumbnails/large"), [])

    def test_a_whole_folder_of_them(self):
        names = [f"{i}.png" for i in range(40)]
        for n in names:
            (self.dir / n).write_bytes(png(30, 30))
        self.assertTrue(all(self.ask(*names).values()))
        self.assertTrue(all(self.ask(*names).values()))  # all cached: no recursion trouble


if __name__ == "__main__":
    unittest.main()
