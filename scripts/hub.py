"""Local Debug simulator control. All messages and snapshots are allowlisted."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

BUNDLE = "dev.valtteriluoma.knowledgehub"
FIXTURES = {
    "history-mixed": dict(screen="history", counts=dict(queued=1, unconfirmed=1, saved=1)),
    "repository-picker": dict(screen="picker", pickerCount=2, hasSelection=False),
    "attachment-large": dict(screen="attachment", counts={}),
    "save-unconfirmed": dict(screen="recovery", counts=dict(unconfirmed=1), outcome="unconfirmed"),
}
OUTPUT = Path("build/hub")


def stop(message):
    raise SystemExit("hub: " + message)


def sim(*args, timeout=15):
    try:
        return subprocess.run(["xcrun", "simctl", *args], check=True, timeout=timeout,
                              capture_output=True, text=True).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        stop("simulator command failed; check the booted device and Debug installation")


def target():
    udid = os.environ.get("HUB_SIMULATOR_UDID", "").upper()
    if not re.fullmatch(r"[A-F0-9]{8}(?:-[A-F0-9]{4}){3}-[A-F0-9]{12}", udid):
        stop("set HUB_SIMULATOR_UDID to one explicit simulator UUID")
    devices = json.loads(sim("list", "devices", "booted", "--json"))["devices"]
    matches = [d for group in devices.values() for d in group if d["udid"] == udid
               and d["state"] == "Booted" and d.get("isAvailable", True)]
    if len(matches) != 1:
        stop("expected exactly one booted simulator")
    app = Path(sim("get_app_container", udid, BUNDLE, "app"))
    if not any(p.is_file() and b"ControlLaunch" in p.read_bytes()
               for p in (app / "KnowledgeHub.debug.dylib", app / "KnowledgeHub")):
        stop("install the Debug simulator build with controls first")
    return udid, Path(sim("get_app_container", udid, BUNDLE, "data")) / "tmp/HubControl"


def launch(udid, ticket, fixture, shot):
    run = str(uuid.uuid4()).upper()
    args = ["--hub-fixture", fixture, "--hub-run", run]
    if shot:
        args.append("--hub-shot")
    ticket.unlink(missing_ok=True)
    label = sim("launch", "--terminate-running-process", udid, BUNDLE, *args)
    match = re.fullmatch(re.escape(BUNDLE) + r": (\d+)", label)
    if not match:
        stop("launch failed")
    ticket.write_text(f"{fixture} {run} {match[1]}")
    return fixture, run, match[1]


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        stop("duplicate snapshot fields")
    return result


def read_snapshot(path, fixture, run):
    data = json.loads(path.read_text(), object_pairs_hook=unique)
    if not isinstance(data, dict) or data.get("run") != run or data.get("fixture") != fixture:
        stop("stale launch")
    if data.get("screen") == "error":
        stop("fixture preparation failed")
    if data.get("screen") == "inactive":
        stop("fixture is not active")
    expected = dict(schema=1, fixture=fixture, run=run, ready=True, **FIXTURES[fixture])
    if data.get("screen") == "loading":
        expected = dict(schema=1, fixture=fixture, run=run, ready=False, screen="loading")
    # Compare canonical encodings to reject extra fields and confusing 0/false or 1/true.
    if json.dumps(data, sort_keys=True) != json.dumps(expected, sort_keys=True):
        stop("invalid snapshot")
    return expected


def ready(udid, root, ticket, current, timeout, immediate=False):
    fixture, run, pid = current
    deadline = time.monotonic() + timeout
    while True:
        if ticket.read_text() != " ".join(current):
            stop("launch superseded")
        try:
            state = read_snapshot(root / (run + ".json"), fixture, run)
        except FileNotFoundError:
            state = None
        if state and state["ready"]:
            processes = sim("spawn", udid, "launchctl", "list", timeout=max(0.1, deadline-time.monotonic()))
            if not re.search(r"^" + pid + r"\s+\S+\s+UIKitApplication:" + re.escape(BUNDLE)
                             + r"\[", processes, re.MULTILINE):
                stop("fixture process ended")
            if read_snapshot(root / (run + ".json"), fixture, run) != state:
                stop("fixture changed")
            if ticket.read_text() != " ".join(current):
                stop("launch superseded")
            return state
        if immediate:
            stop("fixture is missing or not ready")
        if time.monotonic() >= deadline:
            stop("timed out waiting for fixture")
        time.sleep(0.1)


def main(args):
    timeout = 15
    if len(args) == 4 and args[:3] == ["wait", "ready", "--timeout"]:
        if not args[3].isdigit() or not 1 <= int(args[3]) <= 120:
            stop("timeout must be 1 to 120 seconds")
        timeout, args = int(args[3]), args[:2]
    start = (len(args) == 3 and args[0] in ("launch", "shot")
             and args[1] == "--fixture" and args[2] in FIXTURES)
    if not start and args not in (["wait", "ready"], ["state"]):
        stop("use launch|shot --fixture NAME, wait ready [--timeout SECONDS], or state")
    udid, root = target()
    OUTPUT.mkdir(parents=True, exist_ok=True)
    ticket = OUTPUT / (udid + ".run")
    if start:
        current = launch(udid, ticket, args[2], args[0] == "shot")
        if args[0] == "launch":
            print("launched", current[0])
            return
    else:
        if not ticket.is_file():
            stop("launch a fixture first")
        current = tuple(ticket.read_text().split())
        if (len(current) != 3 or current[0] not in FIXTURES or
                str(uuid.UUID(current[1])).upper() != current[1] or not current[2].isdigit()):
            stop("invalid launch record")
    state = ready(udid, root, ticket, current, timeout, immediate=args[0] == "state")
    if args[0] == "shot":
        fixture, run, _ = current
        data = (root / (run + ".png")).read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n") or not data.endswith(b"IEND\xaeB\x60\x82"):
            stop("invalid image")
        if read_snapshot(root / (run + ".json"), fixture, run) != state or ticket.read_text() != " ".join(current):
            stop("fixture changed")
        output = OUTPUT / (fixture + "-" + run + ".png")
        pending = output.with_suffix(".tmp")
        pending.write_bytes(data)
        pending.replace(output)
        print(output)
    elif args[0] == "state":
        print(json.dumps(state, sort_keys=True))
    else:
        print("ready")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, TypeError, KeyError, RecursionError):
        stop("invalid or unavailable simulator state")
