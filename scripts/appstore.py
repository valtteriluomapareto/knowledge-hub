"""Frame one verified, ordered en-US Store batch on the Mac. Never uploads."""
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

import hub
import screenshots


def render(directory, names):
    subprocess.run(["xcrun", "swift", "scripts/StoreGraphics.swift", directory, *names],
                   check=True, timeout=120)


def compose(batch, preview=False):
    manifest = json.loads((batch / "manifest.json").read_text(), object_pairs_hook=hub.unique)
    images = manifest.get("images") if isinstance(manifest, dict) else None
    if (not isinstance(images, dict) or tuple(images) != screenshots.STORE
            or manifest.get("profile") != "store" or manifest.get("locale") != "en-US"):
        hub.stop("expected an ordered, complete en-US Store batch")
    if not all(isinstance(value, str) for value in images.values()) or len(set(images.values())) != len(images):
        hub.stop("expected distinct captures for every screen")
    if set((batch / "raw").glob("*.png")) != {batch / "raw" / (name + ".png") for name in images}:
        hub.stop("unexpected or missing Store input")
    with tempfile.TemporaryDirectory(dir=batch, prefix=".drawing-") as work:
        staging = Path(work)
        # Render the bytes we checked, even if a source changes during composition.
        for name, digest in images.items():
            data = (batch / "raw" / (name + ".png")).read_bytes()
            if hashlib.sha256(data).hexdigest() != digest:
                hub.stop("image differs from the original capture batch")
            (staging / (name + ".png")).write_bytes(data)
        names = screenshots.STORE[:1] if preview else screenshots.STORE
        (staging / "en-US").mkdir()
        render(staging, names)
        expected = {f"{i:02}-{name}.png" for i, name in enumerate(names, 1)}
        if {path.name for path in (staging / "en-US").iterdir()} != expected:
            hub.stop("incomplete graphics set")
        output = batch / staging.name.replace(".drawing-", "preview-" if preview else "graphics-")
        output.mkdir()
        (staging / "en-US").rename(output / "en-US")
    return output / "en-US"


def main(args):
    preview = args[:1] == ["--preview"]
    if preview:
        args = args[1:]
    if len(args) > 1 or (args and args[0].startswith("-")):
        hub.stop("use scripts/appstore.sh [--preview] [store-batch-directory]")
    batch = Path(args[0]) if args else screenshots.main(["--store"])
    return compose(batch, preview)


if __name__ == "__main__":
    try:
        print(main(sys.argv[1:]))
    except (OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError):
        hub.stop("graphics failed; check the complete Store batch and the Xcode toolchain")
