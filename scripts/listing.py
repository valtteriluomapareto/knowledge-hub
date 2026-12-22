"""Validate the first en-US listing locally. Never contact App Store Connect."""
import hashlib
from pathlib import Path
import struct

from screenshots import SIZES, STORE

ROOT = Path(__file__).resolve().parents[1]
METADATA = ROOT / "fastlane/metadata/en-US"
IMAGES = ROOT / "screenshots/appstore/framed/en-US"
SITE = "https://valtteriluomapareto.github.io/uplink/"


def require_set(folder, expected):
    files = sorted(folder.iterdir())
    if (folder.is_symlink() or [file.name for file in files] != sorted(expected)
            or any(file.is_symlink() or not file.is_file() for file in files)):
        raise ValueError(f"Expected exactly the reviewed files in {folder.name}")
    return files


def check_metadata(folder):
    urls = {"support_url.txt": SITE + "support/", "marketing_url.txt": SITE}
    for file in require_set(folder, ["description.txt", "keywords.txt", *urls]):
        text = file.read_text(encoding="utf-8").rstrip("\n")
        if not text.strip() or len(text) > 4000:
            raise ValueError(f"Check length of {file.name}")
        if file.name == "keywords.txt":
            if (len(text.encode("utf-8")) > 100 or "\n" in text
                    or any(len(word.strip()) < 3 for word in text.split(","))):
                raise ValueError("Check keyword lengths and separators")
        if file.name in urls and text != urls[file.name]:
            raise ValueError(f"Check destination in {file.name}")


def check_images(folder):
    names = [f"{i:02}-{name}.png" for i, name in enumerate(STORE, 1)]
    # The macOS compositor decodes the final PNGs and checks opacity. Pin those
    # inspected bytes to their positions so swaps or damage also fail on Linux.
    header = b"\x89PNG\r\n\x1a\n" + struct.pack(">I4sIIBB", 13, b"IHDR", *SIZES["store"], 8, 2)
    checksums = []
    for file in require_set(folder, names):
        data = file.read_bytes()
        if not data.startswith(header):
            raise ValueError("Expected 1320 × 2868 RGB PNGs")
        checksums.append(hashlib.sha256(data).hexdigest())
    reviewed = (IMAGES.parents[1] / "en-US.sha256").read_text().splitlines()
    if (len(set(checksums)) != len(names)
            or reviewed != [f"{digest}  {name}" for digest, name in zip(checksums, names)]):
        raise ValueError("Screenshot set differs from the reviewed sequence")


if __name__ == "__main__":
    try:
        check_metadata(METADATA)
        check_images(IMAGES)
    except (ValueError, OSError) as error:
        raise SystemExit(f"Listing validation failed: {error}") from None
    print("Validated the en-US listing and four reviewed iPhone screenshots.")
