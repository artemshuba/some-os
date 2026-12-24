"""Check what the host sends to publish the site: the bytes of the format, and the paths of its files."""
import hashlib
from pathlib import Path
import runpy
import unittest

form = runpy.run_path("Tools/site-format.py")
site = runpy.run_path("Tools/site-content.py")

# The same bytes `PublicationParserTests` reads.
FIXTURE = Path("Tests/LibraryTests/SiteFormat/Fixtures/publication.txt")

FILES = [
    ("/index.html", "text/html", b"<p>one</p>"),
    (form["versioned"]("/a.css", b"p{}"), "text/css", b"p{}"),
    ("/empty", "text/plain", b""),
]


class SiteFormatTests(unittest.TestCase):
    def test_the_writer_makes_the_bytes_the_reader_is_tested_with(self):
        pinned = {}
        for line in FIXTURE.read_text().splitlines():
            if line and not line.startswith("#"):
                name, data = line.split()
                pinned[name] = bytes.fromhex(data)
        self.assertEqual(pinned, {
            "publication": form["publication"](FILES, expected=7),
            "rollback": form["rollback"](target=3, expected=9),
            "previous": form["rollback"](),
            "state": form["state"](),
        })

    def test_the_number_that_stands_for_none_is_no_revision(self):
        for number in (-1, form["NO_REVISION"], form["NO_REVISION"] + 1):
            with self.subTest(number=number), self.assertRaises(ValueError):
                form["rollback"](target=number)

    def test_a_published_page_refers_to_the_versions_it_is_published_with(self):
        files = {path: (kind, data) for path, kind, data in site["published"]()}
        page = files["/index.html"][1].decode()
        versions = [path for path in files if path != "/index.html"]
        self.assertEqual(len(versions), 2)
        for path in versions:
            _, version, digest, _ = path.split("/")
            self.assertEqual((version, digest), ("v", hashlib.sha256(files[path][1]).hexdigest()[:16]))
            self.assertIn(f'"{path}"', page)
        self.assertNotIn("{{", page)

    def test_the_built_in_site_keeps_its_plain_paths(self):
        files = {path: data for path, _, data in site["resources"]()}
        self.assertEqual(set(files), {"/index.html", "/site.css", "/bird.png"})
        page = files["/index.html"].decode()
        self.assertIn('href="/site.css"', page)
        self.assertIn('src="/bird.png"', page)
        self.assertNotIn("{{", page)

    def test_a_page_that_refers_to_a_missing_file_is_refused(self):
        page = [("/index.html", "text/html", b'<img src="{{/none.png}}">')]
        with self.assertRaisesRegex(ValueError, "/none.png"):
            site["linked"](page, form["versioned"])


if __name__ == "__main__":
    unittest.main()
