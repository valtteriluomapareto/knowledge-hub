"""Run without a simulator. No screenshots or fixture data enter the test report."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import uuid

import hub


class CommandTests(unittest.TestCase):
    def setUp(self):
        environment = patch.dict(hub.os.environ, HUB_BUNDLE_ID=hub.BUNDLE)
        environment.start()
        self.addCleanup(environment.stop)
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.run = str(uuid.uuid4()).upper()
        self.fixture = "history-mixed"
        self.ticket = self.root / "sim.run"
        self.ticket.write_text(f"{self.fixture} {self.run} 42")
        self.path = self.root / (self.run + ".json")
        self.state = dict(run=self.run, fixture=self.fixture, schema=1, ready=True,
                          **hub.FIXTURES[self.fixture])

    def test_strict_snapshot(self):
        self.path.write_text(json.dumps(self.state))
        self.assertEqual(hub.read_snapshot(self.path, self.fixture, self.run), self.state)
        for override in (dict(run="old"), dict(ready=1), dict(extra="private"),
                         dict(screen="inactive"), dict(screen="error"), dict(counts={})):
            self.path.write_text(json.dumps({**self.state, **override}))
            with self.assertRaises(SystemExit) as failure:
                hub.read_snapshot(self.path, self.fixture, self.run)
            self.assertNotIn("private", str(failure.exception))

    def test_unavailable_runs_never_publish_an_image(self):
        for reason in ("timeout", "inactive", "process ended", "invalid image"):
            with self.subTest(reason=reason):
                state = self.state.copy()
                if reason == "timeout":
                    state = dict(schema=1, run=self.run, fixture=self.fixture, ready=False, screen="loading")
                if reason == "inactive":
                    state.update(screen="inactive", ready=False)
                self.path.write_text(json.dumps(state))
                (self.root / (self.run + ".png")).write_bytes(b"not an image")
                pid = "43" if reason == "process ended" else "42"
                with patch.object(hub, "OUTPUT", self.root / "out"), \
                        patch.object(hub, "target", return_value=("sim", self.root)), \
                        patch.object(hub, "launch", return_value=(self.fixture, self.run, "42")), \
                        patch.object(hub, "sim", return_value=f"{pid} 0 UIKitApplication:{hub.BUNDLE}[id]"), \
                        patch.object(hub.time, "monotonic", side_effect=[0, 20] if reason == "timeout" else None, return_value=0):
                    hub.OUTPUT.mkdir(exist_ok=True)
                    (hub.OUTPUT / "sim.run").write_text(self.ticket.read_text())
                    with self.assertRaises(SystemExit) as failure:
                        hub.main(["shot", "--fixture", self.fixture])
                    expected = {"timeout": "timed out", "inactive": "not active"}.get(reason, reason)
                    self.assertIn(expected, str(failure.exception))
                    self.assertFalse(list(hub.OUTPUT.glob("*.png")))

    def test_launch_replaced_during_process_lookup(self):
        def changed(*args, **kwargs):
            self.ticket.write_text("replacement")
            return f"42 0 UIKitApplication:{hub.BUNDLE}[id]"

        self.path.write_text(json.dumps(self.state))
        with patch.object(hub, "sim", side_effect=changed):
            with self.assertRaisesRegex(SystemExit, "superseded"):
                hub.ready("sim", self.root, self.ticket, (self.fixture, self.run, "42"), hub.time.monotonic() + 1)

    def test_discovery_uses_wait_budget(self):
        with patch.dict(hub.os.environ, HUB_SIMULATOR_UDID=self.run), \
                patch.object(hub.time, "monotonic", side_effect=[10, 10.25, 11.1]), \
                patch.object(hub, "sim", return_value=json.dumps({"devices": {
                    "os": [dict(udid=self.run, state="Booted")]}})) as sim:
            with self.assertRaisesRegex(SystemExit, "timed out"):
                hub.main(["wait", "ready", "--timeout", "1"])
            self.assertEqual(sim.call_count, 1)
            self.assertEqual(sim.call_args.kwargs["timeout"], 0.75)

    def test_bundle_and_build_identity(self):
        installed = self.root / "installed"
        built = self.root / "built"
        for app in (installed, built):
            app.mkdir()
            (app / "KnowledgeHub").write_bytes(b"launcher")
            (app / "KnowledgeHub.debug.dylib").write_bytes(b"ControlLaunch")
        for bundle in (hub.BUNDLE, "test.uplink-local"):
            calls = []
            def simulator(*args, **kwargs):
                calls.append(args)
                if args[0] == "list":
                    return json.dumps({"devices": {"os": [dict(udid=self.run, state="Booted")]}})
                if args[0] == "get_app_container":
                    return str(installed if args[-1] == "app" else self.root)
                if args[0] == "launch":
                    return bundle + ": 42"
                return f"42 0 UIKitApplication:{bundle}[id]"

            with patch.dict(hub.os.environ, HUB_SIMULATOR_UDID=self.run, HUB_BUNDLE_ID=bundle), \
                    patch.object(hub, "sim", side_effect=simulator), \
                    patch.object(hub, "OUTPUT", self.root):
                hub.main(["launch", "--fixture", self.fixture])
                self.assertEqual([call[2] for call in calls if call[0] == "get_app_container"],
                                 [bundle, bundle])
                self.assertEqual(calls[-1][3], bundle)
                self.ticket.write_text(f"{self.fixture} {self.run} 42")
                self.path.write_text(json.dumps(self.state))
                hub.ready(self.run, self.root, self.ticket, (self.fixture, self.run, "42"),
                          hub.time.monotonic() + 5, bundle=bundle)
                pinned = hub.build_identity(built)
                # A concurrent rebuild can replace both the product and installed copy.
                for path in (installed, built):
                    (path / "KnowledgeHub.debug.dylib").write_bytes(b"ControlLaunch-stale")
                with self.assertRaisesRegex(SystemExit, "stale"):
                    hub.target(hub.time.monotonic() + 5, bundle, pinned)
                for path in (installed, built):
                    (path / "KnowledgeHub.debug.dylib").write_bytes(b"ControlLaunch")
        with self.assertRaises(SystemExit):
            hub.bundle_id("invalid/bundle")

    def test_ambiguous_simulator(self):
        device = dict(udid=self.run, state="Booted")
        with patch.dict(hub.os.environ, HUB_SIMULATOR_UDID=self.run), \
                patch.object(hub, "sim", return_value=json.dumps({"devices": {"os": [device, device]}})):
            with self.assertRaisesRegex(SystemExit, "exactly one"):
                hub.target(hub.time.monotonic() + 5)


if __name__ == "__main__":
    unittest.main()
