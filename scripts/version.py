"""Read the project marketing version, deliberately bump it, or check a Release app."""
import argparse
from pathlib import Path
import plistlib
import re
import tempfile

PROJECT = Path(__file__).resolve().parents[1] / "App/KnowledgeHub.xcodeproj/project.pbxproj"
NUMBER = r"(?:0|[1-9][0-9]*)"
VERSION = rf"{NUMBER}\.{NUMBER}\.{NUMBER}"
SETTING = re.compile(rf"(?m)^([ \t]*MARKETING_VERSION = )({VERSION});$")


def read_version(text):
    # Only accept this project's two shared Xcode configurations. Refuse target
    # or conditional overrides instead of guessing which value Xcode will use.
    group = re.search(r'/\* Build configuration list for PBXProject "KnowledgeHub" \*/ = \{\s+'
                      r'isa = XCConfigurationList;\s+buildConfigurations = \(([^)]*)\);', text)
    ids = re.findall(r'([A-F0-9]{24}) /\* (Debug|Release) \*/', group[1]) if group else []
    values = []
    for identifier, name in ids:
        block = re.search(rf'(?m)^\t\t{identifier} /\* {name} \*/ = \{{\n([\s\S]*?)^\t\t\}};', text)
        settings = SETTING.findall(block[1]) if block and f"name = {name};" in block[1] else []
        if len(settings) != 1:
            raise ValueError(f"Expected one project MARKETING_VERSION in {name}")
        values.append(settings[0][1])
    if (sorted(name for _, name in ids) != ["Debug", "Release"]
            or text.count("MARKETING_VERSION") != 2 or len(values) != 2 or values[0] != values[1]):
        raise ValueError("Expected matching X.Y.Z MARKETING_VERSION in project Debug and Release only")
    return values[0]


def bump(project, request):
    text = project.read_bytes().decode()
    current = read_version(text)
    parts = tuple(map(int, current.split(".")))
    levels = ("major", "minor", "patch")
    if request in levels:
        index = levels.index(request)
        new = parts[:index] + (parts[index] + 1,) + (0,) * (2 - index)
    elif re.fullmatch(VERSION, request):
        new = tuple(map(int, request.split(".")))
    else:
        raise ValueError("Use major, minor, patch or an explicit X.Y.Z")
    if new <= parts:
        raise ValueError("Choose a version higher than " + current)
    target = ".".join(map(str, new))
    updated = SETTING.sub(lambda match: match[1] + target + ";", text)
    if read_version(updated) != target:
        raise ValueError("Could not update both configurations")
    with tempfile.TemporaryDirectory(dir=project.parent) as temp:
        output = Path(temp) / project.name
        output.write_bytes(updated.encode())
        output.chmod(project.stat().st_mode)
        output.replace(project)
    return target


def check_bundle(app, expected):
    builds = []
    for bundle in (app, app / "PlugIns/KnowledgeHubShare.appex"):
        info = plistlib.loads((bundle / "Info.plist").read_bytes())
        if info.get("CFBundleShortVersionString") != expected:
            raise ValueError(f"{bundle.name} does not match project version {expected}")
        builds.append(info.get("CFBundleVersion"))
    if not builds[0] or builds[0] != builds[1]:
        raise ValueError("App and share extension must have the same build number")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--bump", metavar="major|minor|patch|X.Y.Z")
    mode.add_argument("--check-app", type=Path)
    args = parser.parse_args()
    try:
        version = bump(PROJECT, args.bump) if args.bump is not None else read_version(PROJECT.read_text())
        if args.check_app:
            check_bundle(args.check_app, version)
        print(version)
    except (ValueError, OSError, plistlib.InvalidFileException) as error:
        parser.error(str(error))
