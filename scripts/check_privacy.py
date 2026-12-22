"""Inspect a built Uplink app, including the embedded share extension."""
import argparse
from pathlib import Path
import plistlib
import subprocess


def check(app):
    info = plistlib.loads((app / "PrivacyInfo.xcprivacy").read_bytes())
    if not any(item.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryFileTimestamp"
               and isinstance(item.get("NSPrivacyAccessedAPITypeReasons"), list)
               and "C617.1" in item["NSPrivacyAccessedAPITypeReasons"]
               for item in info.get("NSPrivacyAccessedAPITypes", [])):
        raise ValueError("Missing FileTimestamp reason C617.1 in the main app")

    # Narrow regression check for the two imports used by abandoned-file cleanup.
    for bundle, expected in [(app, True), (app / "PlugIns/KnowledgeHubShare.appex", False)]:
        executable = bundle / plistlib.loads((bundle / "Info.plist").read_bytes())["CFBundleExecutable"]
        imports = subprocess.check_output(["xcrun", "nm", "-u", str(executable)], text=True)
        if not imports.strip():
            raise ValueError(f"No import information for {bundle.name}")
        uses_dates = "NSURLContentModificationDateKey" in imports or "contentModificationDate" in imports
        if uses_dates != expected:
            raise ValueError(f"Unexpected file modification date imports in {bundle.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    try:
        check(parser.parse_args().app)
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    print("Verified the app timestamp declaration and cleanup imports.")
