"""Use temporary copies. No test writes to the real Xcode project."""
from pathlib import Path
import plistlib
import tempfile
import unittest

import version


class VersionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.project = self.root / "project.pbxproj"
        self.original = version.PROJECT.read_text()
        self.current = version.read_version(self.original)

    def test_only_shared_versions_change(self):
        old = f"MARKETING_VERSION = {self.current};"
        text = self.original.replace(old, "MARKETING_VERSION = 1.8.9;")
        for request, expected in [("major", "2.0.0"), ("minor", "1.9.0"),
                                  ("patch", "1.8.10"), ("1.10.2", "1.10.2")]:
            with self.subTest(request=request):
                self.project.write_text(text)
                self.assertEqual(version.bump(self.project, request), expected)
                self.assertEqual(self.project.read_text(), self.original.replace(
                    old, f"MARKETING_VERSION = {expected};"))

    def test_rejects_bad_versions_and_overrides_before_writing(self):
        setting = f"MARKETING_VERSION = {self.current};"
        source = self.original
        doubled = source.replace(setting, "", 1).replace(setting, setting + "\n" + setting, 1)
        for bad in [doubled, source.replace(setting, "", 1),
                    source.replace(setting, "MARKETING_VERSION = 2.3;", 1),
                    source.replace(setting, "MARKETING_VERSION = 99.3.2;", 1),
                    source.replace(setting, setting + '\n"MARKETING_VERSION[sdk=iphoneos*]" = 1.1.1;', 1),
                    source.replace(setting, "", 1).replace("buildSettings = {", "buildSettings = {\n" + setting, 1)]:
            self.project.write_text(bad)
            with self.assertRaises(ValueError):
                version.bump(self.project, "major")
            self.assertEqual(self.project.read_text(), bad)
        self.project.write_text(source)
        for request in ["1", "1.2", "v2.0.0", "2.0.0-beta", "03.0.0", self.current, "0.0.0"]:
            with self.assertRaises(ValueError):
                version.bump(self.project, request)
            self.assertEqual(self.project.read_text(), source)

    def test_packaged_versions_are_checked_against_source(self):
        share = self.root / "PlugIns/KnowledgeHubShare.appex"
        share.mkdir(parents=True)
        for app_version, ext_version, build in [
                ("1.0.0", "1.0.0", "11"), ("1.0.0", "1.0.1", "11"),
                ("0.1.0", "0.1.0", "11"), ("1.0.0", "1.0.0", "12")]:
            for path, marketing, number in [(self.root, app_version, "11"), (share, ext_version, build)]:
                (path / "Info.plist").write_bytes(plistlib.dumps(
                    dict(CFBundleShortVersionString=marketing, CFBundleVersion=number)))
            if (app_version, ext_version, build) == ("1.0.0", "1.0.0", "11"):
                version.check_bundle(self.root, "1.0.0")
            else:
                with self.assertRaises(ValueError):
                    version.check_bundle(self.root, "1.0.0")
