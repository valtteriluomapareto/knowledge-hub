"""Build once, then capture each isolated fixture through the hub controller."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time

import hub

OUTPUT = Path("build/screenshots")
STORE = ("new-capture", "attachment-large", "history-mixed", "saved")
SIZES = {"design": (1206, 2622), "store": (1320, 2868)}


def prepare():
    udid, runtime = hub.device(time.monotonic() + 15)
    derived = Path("build/screenshots-dd") / udid
    subprocess.run(["xcodebuild", "-quiet", "-project", "App/KnowledgeHub.xcodeproj",
                    "-scheme", "KnowledgeHub", "-configuration", "Debug",
                    "-destination", "platform=iOS Simulator,id=" + udid,
                    "-derivedDataPath", str(derived), "build"], check=True, timeout=600,
                   stdout=sys.stderr)
    app = derived / "Build/Products/Debug-iphonesimulator/KnowledgeHub.app"
    bundle = hub.bundle_id(plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"])
    if hub.bundle_id(os.environ.get("HUB_BUNDLE_ID", bundle)) != bundle:
        hub.stop("HUB_BUNDLE_ID does not match the built app")
    identity = hub.build_identity(app)
    hub.sim("install", udid, str(app), timeout=60)
    return runtime, identity, bundle


def capture(name, identity, bundle):
    return hub.main(["shot", "--fixture", name], expected_build=identity, bundle=bundle)


def export(folder, profile, names):
    width, height = SIZES[profile]
    subprocess.run(["xcrun", "swift", "scripts/ExportScreens.swift", str(folder),
                    str(width), str(height), profile, *names], check=True, timeout=120)


def main(args):
    if args == ["--list"]:
        print(*hub.FIXTURES, sep="\n")
        return
    profile = "store" if args == ["--store"] else "design"
    names = STORE if profile == "store" else (args or list(hub.FIXTURES))
    if len(set(names)) != len(names) or any(name not in hub.FIXTURES for name in names):
        hub.stop("use --list, --store or unique fixture names")
    runtime, identity, bundle = prepare()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUTPUT, prefix=".pending-") as work:
        folder = Path(work)
        raw = folder / "raw"
        raw.mkdir()
        images = {}
        for name in names:
            print("Capturing", name, file=sys.stderr, flush=True)
            source = capture(name, identity, bundle)
            image = raw / (name + ".png")
            shutil.copyfile(source, image)
            images[name] = hashlib.sha256(image.read_bytes()).hexdigest()
        export(folder, profile, names)
        manifest = dict(profile=profile, runtime=runtime, locale="en-US", images=images)
        (folder / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        result = OUTPUT / folder.name.replace(".pending-", profile + "-")
        folder.rename(result)
    return result


if __name__ == "__main__":
    try:
        result = main(sys.argv[1:])
        if result is not None:
            print(result)
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError,
            plistlib.InvalidFileException):
        hub.stop("batch failed; check the build, simulator and expected screenshot dimensions")
