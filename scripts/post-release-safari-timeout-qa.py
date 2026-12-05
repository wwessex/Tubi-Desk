#!/usr/bin/env python3
"""Run the real updater smoke test with Safari’s releases list selected."""

import argparse
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

from smoke_guest import BUNDLE, GuestSmokeTest, SmokeFailure, require


RELEASES = "https://github.com/wwessex/Tubi-Desk-macOS/releases"
CLI = Path(__file__).resolve().with_name("post-release-smoke.py")
TIMEOUT = 25


def verify_timeout(report, events, exit_status, tag, preflight, before, after):
    expected_url = f"{RELEASES}/tag/{tag}"
    require(exit_status == 1 and report["checks"] == {
        "Test build": "PASS", "Update Available": "PASS", "View on GitHub": "FAIL",
        "Guest library restoration": "PASS",
    }, "The smoke test did not fail specifically at View on GitHub.")
    require(report["expectedTag"] == tag and report["expectedURL"] == expected_url
            and report["testBuild"] == preflight["testBuild"]
            and report["expectedSHA256"] == preflight["expectedSHA256"],
            "The guest run did not use the preflighted archive and expected release.")
    require(report["restore_error"] is None and before == after,
            "The original guest library fingerprint changed.")
    require("browser" in report, report.get("error") or "The smoke test stopped before checking Safari.")
    diagnostics = report.get("safariDiagnostics", {})
    require(report["browser"] == "Safari" and report["observedURL"] == RELEASES
            and diagnostics.get("selectedURL") == RELEASES
            and diagnostics.get("expectedReleaseInAnotherTab") is True
            and diagnostics.get("matchSource") in ("tabTitle", "tabURL"),
            "The timeout report did not identify both the releases list and the background release tab.")

    ready = [event["clock"] for event in events if event["event"] == "controlReady"]
    diagnostic = [event["clock"] for event in events if event["event"] == "timeoutDiagnostic"]
    require(len(ready) == len(diagnostic) == 1 and diagnostic[0] - ready[0] >= TIMEOUT,
            "Safari diagnostics were not collected after the real 25-second deadline.")
    return diagnostic[0] - ready[0]


def controlled_transport(config_path, args):
    config = json.loads(config_path.read_text(encoding="utf-8"))
    guest, helper, target = (config[key] for key in ("guest", "helper", "expectedURL"))
    trace = config_path.with_name("safari-control.jsonl")
    press = [helper, "press", BUNDLE, "AXButton", "View on GitHub"]
    page = [helper, "browser-page"]
    diagnostic = [helper, "safari-diagnostics", target]

    def record(event, **fields):
        with trace.open("a", encoding="utf-8") as output:
            output.write(json.dumps(dict(event=event, clock=time.monotonic(), **fields)) + "\n")

    def native(*arguments, check=True):
        result = subprocess.run([guest, *arguments], capture_output=True, text=True, timeout=3)
        if check:
            require(result.returncode == 0, result.stderr.strip() or "Guest Safari control failed.")
        return result

    if args == press:
        before = json.loads(native(*diagnostic).stdout)
        require(before.get("selectedURL") == RELEASES, "Safari’s releases list must be selected before the app click.")
        require(before.get("expectedReleaseInAnotherTab") is not True,
                f"Close the already-open Safari tab for {target} and rerun the QA check.")
        result = native(*press)
        time.sleep(3.5)  # Allow the external Safari activation to settle before selecting a tab.
        snapshot = json.loads(native(*diagnostic).stdout)
        if snapshot.get("selectedURL") == target:
            native(helper, "safari-select-releases-tab")
            snapshot = json.loads(native(*diagnostic).stdout)
        require(snapshot.get("selectedURL") == RELEASES and snapshot.get("expectedReleaseInAnotherTab") is True,
                f"Could not establish the Safari background-tab control. Observed {snapshot}.")
        record("controlReady", before=before, safari=snapshot)
    elif args == page and trace.exists():
        result = native(*page, check=False)
        if result.stdout.splitlines() == ["Safari", target]:
            # Safari may finish switching tabs during a poll. Reassert the test condition and read again.
            native(helper, "safari-select-releases-tab")
            record("reselectedReleasesList")
            result = native(*page, check=False)
    elif args == diagnostic:
        record("timeoutDiagnostic")
        result = native(*diagnostic)
    else:
        os.execv(guest, [guest, *args])

    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    return result.returncode


def run_qa(args):
    args.guest = args.guest.resolve(strict=True)
    args.share = args.share.resolve(strict=True)
    archive_args = ["--sha256-file", str(args.sha256_file), str(args.older_zip), args.expected_tag]
    command = [sys.executable, "-B", str(CLI)]
    preflight = subprocess.run([*command, "--preflight-only", "--json", *archive_args],
                               capture_output=True, text=True)
    require(preflight.returncode == 0, preflight.stderr.strip() or "The archive preflight failed.")

    folder = Path(tempfile.mkdtemp(prefix="upgrade-smoke-", dir=args.share))
    print(f"Safari timeout QA evidence {folder}", flush=True)
    guest = GuestSmokeTest(args, folder)
    shutil.copyfile(CLI.with_name("upgrade-smoke-guest.sh"), folder / guest.remote_script.name)
    config = folder / "control.json"
    config.write_text(json.dumps({
        "guest": str(args.guest), "helper": str(guest.share / "guest-ax-autoplay"),
        "expectedURL": f"{RELEASES}/tag/{args.expected_tag}",
    }), encoding="utf-8")
    proxy = folder / "guest-control"
    proxy_command = shlex.join([sys.executable, "-B", str(Path(__file__).resolve()), "--transport", str(config)])
    proxy.write_text(f'#!/bin/sh\nexec {proxy_command} "$@"\n', encoding="utf-8")
    proxy.chmod(0o700)

    fingerprint_command = guest.stage_command("fingerprint-library")
    before = guest.guest(*fingerprint_command, timeout=75)
    (folder / "library-before.txt").write_text(before + "\n", encoding="utf-8")
    log_path = folder / "smoke.log"
    try:
        with log_path.open("w", encoding="utf-8") as log:
            smoke = subprocess.run([*command, "--guest", str(proxy), "--share", str(args.share),
                                    "--guest-share", args.guest_share, *archive_args],
                                   stdout=log, stderr=subprocess.STDOUT)
    finally:
        after = guest.guest(*fingerprint_command, timeout=75)
        (folder / "library-after.txt").write_text(after + "\n", encoding="utf-8")

    log = log_path.read_text(encoding="utf-8")
    print(log, end="")
    match = re.search(r"^Report directory (.+)$", log, re.MULTILINE)
    require(match is not None, "The smoke test did not identify its report directory.")
    report_path = Path(match[1]) / "report.json"
    require(report_path.parent.parent == args.share, "Unexpected smoke-test report location.")
    report = json.loads(report_path.read_text(encoding="utf-8"))
    trace = folder / "safari-control.jsonl"
    events = [json.loads(line) for line in trace.read_text(encoding="utf-8").splitlines()] if trace.exists() else []
    elapsed = verify_timeout(report, events, smoke.returncode, args.expected_tag, json.loads(preflight.stdout), before, after)
    print(f"PASS Safari background-tab timeout after {elapsed:.2f}s with matching original library fingerprint.")
    print(f"Verified smoke report {report_path}")


def main():
    try:
        if len(sys.argv) > 2 and sys.argv[1] == "--transport":
            return controlled_transport(Path(sys.argv[2]), sys.argv[3:])
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("--guest", type=Path, required=True, help="Isolated guest transport executable")
        parser.add_argument("--share", type=Path, required=True, help="Host directory mounted read-only in the guest")
        parser.add_argument("--guest-share", default="/Volumes/My Shared Files/QA", help="Mount path in the guest")
        parser.add_argument("--sha256-file", type=Path, required=True, help="Published ZIP checksum")
        parser.add_argument("older_zip", type=Path, help="Published ZIP with the manual updater")
        parser.add_argument("expected_tag", help="Expected stable GitHub release tag")
        run_qa(parser.parse_args())
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"Safari timeout QA failed. {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
