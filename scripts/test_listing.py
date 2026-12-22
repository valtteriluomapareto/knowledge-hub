"""Portable checks for the reviewed Uplink listing, without network access."""
from pathlib import Path
import shutil
import tempfile
import unittest

import listing


class ListingTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_keywords_use_utf8_bytes(self):
        folder = self.root / "en-US"
        shutil.copytree(listing.METADATA, folder)
        keywords = folder / "keywords.txt"
        keywords.write_text("é" * 50, encoding="utf-8")
        listing.check_metadata(folder)
        keywords.write_text("é" * 51, encoding="utf-8")
        with self.assertRaises(ValueError):
            listing.check_metadata(folder)

    def test_unmanaged_fields_bad_text_and_wrong_urls(self):
        folder = self.root / "en-US"
        for field, value in [("description", None), ("description", "   "),
                             ("description", "x" * 4001), ("keywords", "notes,,files"),
                             ("support_url", "https://valtteriluomapareto.github.io/support/"),
                             ("marketing_url", "https://example.org/uplink/"),
                             ("release_notes", "Not for version one"),
                             ("review_notes", "fixture")]:
            with self.subTest(field=field, value_length=len(value or "")):
                shutil.copytree(listing.METADATA, folder, dirs_exist_ok=True)
                file = folder / (field + ".txt")
                if value is None:
                    file.unlink()
                else:
                    file.write_text(value)
                with self.assertRaises(ValueError):
                    listing.check_metadata(folder)
                shutil.rmtree(folder)

    def test_complete_ordered_set(self):
        folder = self.root / "en-US"
        shutil.copytree(listing.IMAGES, folder)
        listing.check_images(folder)
        first, second, *_ = sorted(folder.iterdir())
        data = first.read_bytes()
        first.write_bytes(second.read_bytes())
        with self.assertRaises(ValueError):
            listing.check_images(folder)
        first.write_bytes(data[:-16])
        with self.assertRaises(ValueError):
            listing.check_images(folder)
        first.unlink()
        with self.assertRaises(ValueError):
            listing.check_images(folder)
        first.symlink_to(listing.IMAGES / first.name)
        with self.assertRaises(ValueError):
            listing.check_images(folder)
        first.unlink()
        first.write_bytes(data)
        (folder / "extra.png").write_bytes(data)
        with self.assertRaises(ValueError):
            listing.check_images(folder)
