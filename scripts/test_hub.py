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
                        patch.object(hub.time, "monotonic", side_effect=[0, 20]):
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
                hub.ready("sim", self.root, self.ticket, (self.fixture, self.run, "42"), 1)

    def test_ambiguous_simulator(self):
        device = dict(udid=self.run, state="Booted")
        with patch.dict(hub.os.environ, HUB_SIMULATOR_UDID=self.run), \
                patch.object(hub, "sim", return_value=json.dumps({"devices": {"os": [device, device]}})):
            with self.assertRaisesRegex(SystemExit, "exactly one"):
                hub.target()


if __name__ == "__main__":
    unittest.main()
