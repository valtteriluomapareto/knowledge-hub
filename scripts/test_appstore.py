"""Synthetic Store input sets. No real screens or simulator required."""
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import zlib

import appstore
from screenshots import STORE


def synthetic_screen(index, width=1320):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    # Red top, blue bottom. Distinct green channel per fixture catches ordering mistakes.
    red = bytes([0]) + bytes([255, index, 0]) * width
    blue = bytes([0]) + bytes([0, index, 255]) * width
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, 2868, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(red * 1434 + blue * 1434)) + chunk(b"IEND", b""))


class GraphicsTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.raw = self.root / "raw"
        self.raw.mkdir()
        self.images = {}
        for index, name in enumerate(STORE):
            self.write(name, synthetic_screen(index * 40))
        self.manifest = self.root / "manifest.json"
        self.record()

    def write(self, name, data):
        (self.raw / (name + ".png")).write_bytes(data)
        self.images[name] = hashlib.sha256(data).hexdigest()

    def record(self, **overrides):
        manifest = dict(profile="store", images=self.images, locale="en-US")
        self.manifest.write_text(json.dumps({**manifest, **overrides}))

    def test_invalid_sets_never_reach_renderer(self):
        with patch.object(appstore, "render") as render:
            for override in (dict(profile="design"), dict(locale="fi"),
                             dict(images=dict(reversed(list(self.images.items())))),
                             dict(images={}), dict(images=dict.fromkeys(STORE, "duplicate"))):
                self.record(**override)
                with self.assertRaises(SystemExit):
                    appstore.compose(self.root)
            self.record()
            first = self.raw / "new-capture.png"
            first.write_bytes((self.raw / "saved.png").read_bytes())
            with self.assertRaises(SystemExit):
                appstore.compose(self.root)
            first.unlink()
            with self.assertRaises(SystemExit):
                appstore.compose(self.root)
            render.assert_not_called()

    def test_preview_reuses_batch_without_altering_other_outputs(self):
        earlier = self.root / "graphics-previous" / "en-US"
        earlier.mkdir(parents=True)
        existing = earlier / "01-new-capture.png"
        existing.write_bytes(b"previous")
        # Preview checks the entire manifest but only renders the first image.
        self.write("saved", synthetic_screen(120, width=660))
        self.record()
        with patch.object(appstore.screenshots, "main") as capture:
            preview = appstore.main(["--preview", str(self.root)])
            capture.assert_not_called()
        self.assertTrue(preview.parent.name.startswith("preview-"))
        self.assertEqual([p.name for p in preview.iterdir()], ["01-new-capture.png"])
        self.assertEqual(existing.read_bytes(), b"previous")
        for name, digest in self.images.items():
            self.assertEqual(hashlib.sha256((self.raw / (name + ".png")).read_bytes()).hexdigest(),
                             digest)

    def test_order_orientation_and_incomplete_inputs(self):
        output = appstore.compose(self.root)
        self.assertEqual(sorted(p.name for p in output.iterdir()),
                         [f"{i:02}-{name}.png" for i, name in enumerate(STORE, 1)])
        subprocess.run(["xcrun", "swift", "scripts/TestArtwork.swift", *sorted(output.iterdir())],
                       check=True, timeout=120)
        self.write("history-mixed", synthetic_screen(80, width=660))
        self.record()
        with self.assertRaises(subprocess.CalledProcessError):
            appstore.compose(self.root)
        self.assertEqual(list(self.root.glob("graphics-*")), [output.parent])
