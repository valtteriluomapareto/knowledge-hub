"""Batch tests use synthetic files and no simulator."""
import json
import plistlib
import subprocess
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import hub
import screenshots as shots


class BatchTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for name, value in (("OUTPUT", self.root), ("prepare", None), ("capture", None),
                            ("export", None)):
            mock = patch.object(shots, name, value) if value else patch.object(shots, name)
            setattr(self, name, mock.start())
            self.addCleanup(mock.stop)
        self.prepare.return_value = ("runtime", Path("test.app"), hub.BUNDLE)
        self.capture.side_effect = lambda name, *args: self.fake_png(name)

    def fake_png(self, name):
        path = self.root / (name + ".png")
        path.write_bytes(name.encode())
        return path

    def test_validate_before_build(self):
        shots.main(["--list"])
        for args in (["bad"], ["saved", "saved"], ["--store", "saved"]):
            with self.assertRaises(SystemExit):
                shots.main(args)
        self.prepare.assert_not_called()

    def test_subset_and_back_to_back(self):
        first = shots.main(["saved", "new-capture"])
        self.prepare.assert_called_once()
        self.assertEqual([call.args[0] for call in self.capture.call_args_list],
                         ["saved", "new-capture"])
        self.assertEqual(sorted(p.stem for p in (first/"raw").glob("*.png")),
                         ["new-capture", "saved"])
        second = shots.main([])
        self.assertNotEqual(first, second)
        self.assertEqual(len(list((second/"raw").glob("*.png"))), len(hub.FIXTURES))
        self.assertEqual(self.prepare.call_count, 2)

    def test_failed_middle_or_export_does_not_publish(self):
        self.capture.side_effect = [self.fake_png("first"), SystemExit("timeout")]
        with self.assertRaises(SystemExit):
            shots.main([])
        self.assertEqual(self.capture.call_count, 2)
        self.capture.side_effect = lambda name, *args: self.fake_png(name)
        self.export.side_effect = SystemExit("invalid image")
        with self.assertRaises(SystemExit):
            shots.main(["--store"])
        self.assertFalse(list(self.root.rglob("manifest.json")))

    def test_store_selection(self):
        output = shots.main(["--store"])
        manifest = json.loads((output/"manifest.json").read_text())
        self.assertEqual(manifest["profile"], "store")
        self.assertEqual(list(manifest["images"]),
                         ["new-capture", "attachment-large", "history-mixed", "saved"])
        self.assertFalse((output/"web").exists())


class BuildTests(unittest.TestCase):
    def test_build_and_install_use_the_same_device_and_bundle(self):
        with patch.object(hub, "device", return_value=("UDID", "runtime")), \
                patch.object(shots.subprocess, "run") as build, \
                patch.object(hub, "sim") as sim, \
                patch.object(Path, "read_bytes", return_value=plistlib.dumps(
                    {"CFBundleIdentifier": "dev.uplink"})), \
                patch.object(hub, "build_identity", return_value="identity"), \
                patch.dict(shots.os.environ, HUB_BUNDLE_ID="dev.uplink"):
            self.assertEqual(shots.prepare(), ("runtime", "identity", "dev.uplink"))
            build.assert_called_once()
            self.assertIn("platform=iOS Simulator,id=UDID", build.call_args.args[0])
            sim.assert_called_once()
            self.assertEqual(sim.call_args.args[:2], ("install", "UDID"))
            with patch.dict(shots.os.environ, HUB_BUNDLE_ID="other.app"):
                with self.assertRaisesRegex(SystemExit, "does not match"):
                    shots.prepare()
            sim.assert_called_once()


class ImageTests(unittest.TestCase):
    def test_native_dimensions_and_invalid_pixels(self):
        import struct
        import zlib

        def chunk(name, data):
            return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder/"raw").mkdir()
            source = folder/"raw/test.png"
            header = b"\x89PNG\r\n\x1a\n" + chunk(
                b"IHDR", struct.pack(">IIBBBBB", 1206, 2622, 8, 2, 0, 0, 0))
            trailer = chunk(b"IEND", b"")
            valid = zlib.compress(bytes((1 + 3 * 1206) * 2622))
            source.write_bytes(header + chunk(b"IDAT", valid) + trailer)
            shots.export(folder, "design", ["test"])
            for name, dimensions in (("test.png", (402, 874)), ("test@2x.png", (804, 1748))):
                data = (folder/"web"/name).read_bytes()
                self.assertEqual(struct.unpack(">II", data[16:24]), dimensions)
            with self.assertRaises(subprocess.CalledProcessError):
                shots.export(folder, "store", ["test"])
            source.write_bytes(header + chunk(b"IDAT", b"bad pixels") + trailer)
            with tempfile.TemporaryDirectory() as other:
                (Path(other)/"raw").symlink_to(folder/"raw")
                with self.assertRaises(subprocess.CalledProcessError):
                    shots.export(Path(other), "design", ["test"])
