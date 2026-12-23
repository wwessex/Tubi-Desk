#!/usr/bin/env python3
"""Run the real updater smoke test with Safari’s releases list selected."""

import argparse
from dataclasses import dataclass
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

from smoke_guest import AX_ACTION_FAILED, BUNDLE, GuestSmokeTest, SmokeFailure, require


RELEASES = "https://github.com/wwessex/Tubi-Desk/releases"
CLI = Path(__file__).resolve().with_name("post-release-smoke.py")
TIMEOUT = 25


@dataclass
class CaseEvidence:
    directory: Path
    report_path: Path
    report: dict
    events: list
    exit_status: int
    before: str
    after: str

    def summary(self):
        smoke_restoration = self.report["checks"]["Guest library restoration"]
        restored = smoke_restoration == "PASS" and self.report["restore_error"] is None and self.before == self.after
        return {
            "result": "FAIL",
            "evidenceDirectory": str(self.directory),
            "smokeReport": str(self.report_path),
            "smokeExitStatus": self.exit_status,
            "viewOnGitHubPresses": count_presses(self.events),
            "viewOnGitHubGuestClicks": sum(event["event"] == "viewOnGitHubGuestClick" for event in self.events),
            "libraryRestoration": {
                "result": "PASS" if restored else "FAIL",
                "smokeCheck": smoke_restoration,
                "error": self.report["restore_error"],
                "fingerprintBefore": self.before,
                "fingerprintAfter": self.after,
            },
        }


def count_presses(events):
    return sum(event["event"] == "viewOnGitHubPress" for event in events)


def verify_smoke_result(report, exit_status, tag, preflight, before, after):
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


def verify_blocked(case, tag, preflight):
    verify_smoke_result(case.report, case.exit_status, tag, preflight, case.before, case.after)
    message = "The smoke test did not record a pre-existing release tab blocking the click."
    require([event["event"] for event in case.events] == ["viewOnGitHubBlocked"], message)
    before_click = case.events[0]["before"]
    require(before_click.get("selectedURL") == RELEASES
            and before_click.get("expectedReleaseInAnotherTab") is True
            and "browser" not in case.report
            and already_open_message(case.report["expectedURL"]) in (case.report.get("error") or ""),
            message)


def verify_timeout(report, events, exit_status, tag, preflight, before, after):
    verify_smoke_result(report, exit_status, tag, preflight, before, after)
    require("browser" in report, report.get("error") or "The smoke test stopped before checking Safari.")
    diagnostics = report.get("safariDiagnostics", {})
    require(report["browser"] == "Safari" and report["observedURL"] == RELEASES
            and diagnostics.get("selectedURL") == RELEASES
            and diagnostics.get("expectedReleaseInAnotherTab") is True
            and diagnostics.get("matchSource") in ("tabTitle", "tabURL"),
            "The timeout report did not identify both the releases list and the background release tab.")

    require(report.get("viewOnGitHubMethod") == "guest click",
            "The controlled timeout did not exercise the guest click fallback.")
    order = [event["event"] for event in events if event["event"] != "reselectedReleasesList"]
    require(order == ["viewOnGitHubPress", "accessibilityPressRejected", "viewOnGitHubGuestClick",
                      "controlReady", "timeoutDiagnostic"],
            "The controlled timeout did not record one rejected press, one guest click and the Safari diagnostics.")
    elapsed = report.get("browserWaitSeconds")
    require(isinstance(elapsed, (int, float)) and elapsed >= TIMEOUT,
            "Safari diagnostics were not collected after the real 25-second deadline.")
    return elapsed


def already_open_message(target):
    return f"Close the already-open Safari tab for {target} and rerun the QA check."


def controlled_transport(config_path, args):
    config = json.loads(config_path.read_text(encoding="utf-8"))
    guest, helper, target = (config[key] for key in ("guest", "helper", "expectedURL"))
    trace = config_path.with_name("safari-control.jsonl")
    press = [helper, "press", BUNDLE, "AXButton", "View on GitHub"]
    click = [str(Path(helper).with_name("guest-input")), "click"]
    page = [helper, "browser-page"]
    diagnostic = [helper, "safari-diagnostics", target]

    def record(event, **fields):
        with trace.open("a", encoding="utf-8") as output:
            output.write(json.dumps(dict(event=event, **fields)) + "\n")

    def native(*arguments, check=True):
        result = subprocess.run([guest, *arguments], capture_output=True, text=True, timeout=3)
        if check:
            require(result.returncode == 0, result.stderr.strip() or "Guest Safari control failed.")
        return result

    if args == press:
        before = json.loads(native(*diagnostic).stdout)
        require(before.get("selectedURL") == RELEASES, "Safari’s releases list must be selected before the app click.")
        if before.get("expectedReleaseInAnotherTab") is True:
            record("viewOnGitHubBlocked", before=before)
            raise SmokeFailure(already_open_message(target))
        record("viewOnGitHubPress", before=before)
        record("accessibilityPressRejected")
        print("Accessibility action failed.", file=sys.stderr)
        return AX_ACTION_FAILED  # Exercise the fallback with one real activation.
    elif len(args) == 4 and args[:2] == click:
        events = [json.loads(line) for line in trace.read_text(encoding="utf-8").splitlines()]
        require([event["event"] for event in events] == ["viewOnGitHubPress", "accessibilityPressRejected"],
                "Expected one rejected accessibility press before the guest click.")
        before = events[0]["before"]
        result = native(*args)
        record("viewOnGitHubGuestClick")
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


def run_case(args, command, archive_args):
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
    return CaseEvidence(folder, report_path, report, events, smoke.returncode, before, after)


def check_timeout(case, tag, preflight):
    elapsed = verify_timeout(case.report, case.events, case.exit_status, tag, preflight, case.before, case.after)
    print(f"PASS Safari background-tab timeout after {elapsed:.2f}s with matching original library fingerprint.")
    print(f"Verified smoke report {case.report_path}")
    return elapsed


def wait_for_safari(guest, helper, url):
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if guest.guest(helper, "browser-page", check=False, timeout=3).splitlines() == ["Safari", url]:
            return
        time.sleep(0.25)
    raise SmokeFailure(f"Safari did not select {url} in the guest.")


def safari_state(guest, helper, target):
    return json.loads(guest.guest(helper, "safari-diagnostics", target))


def close_test_tab(guest, helper, target):
    guest.guest("/usr/bin/open", RELEASES)
    wait_for_safari(guest, helper, RELEASES)
    guest.guest(helper, "safari-select-release-tab", target)
    wait_for_safari(guest, helper, target)
    guest.guest(helper, "safari-close-release-tab", target)
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        snapshot = safari_state(guest, helper, target)
        selected = snapshot.get("selectedURL")
        if selected and selected != target and snapshot.get("expectedReleaseInAnotherTab") is not True:
            break
        time.sleep(0.25)
    else:
        raise SmokeFailure("Safari still reports a matching release tab after closing the test tab.")
    if selected != RELEASES:
        guest.guest("/usr/bin/open", RELEASES)
    wait_for_safari(guest, helper, RELEASES)


def run_guard_check(args, command, archive_args, preflight):
    folder = Path(tempfile.mkdtemp(prefix="safari-guard-", dir=args.share))
    summary_path = folder / "report.json"
    print(f"Safari guard check report {summary_path}", flush=True)
    guest = GuestSmokeTest(args, folder)
    helper = guest.share / "guest-ax-autoplay"
    target = f"{RELEASES}/tag/{args.expected_tag}"
    cases = {}
    summary = {**preflight, "expectedURL": target, "cases": cases, "result": "FAIL", "error": None}
    try:
        guest.guest(helper, "check")
        guest.guest(guest.share / "guest-input", "check")
        guest.guest("/usr/bin/open", RELEASES)
        wait_for_safari(guest, helper, RELEASES)
        require(safari_state(guest, helper, target).get("expectedReleaseInAnotherTab") is not True,
                already_open_message(target))
        guest.guest("/usr/bin/open", target)
        wait_for_safari(guest, helper, target)
        guest.guest(helper, "safari-select-releases-tab")
        wait_for_safari(guest, helper, RELEASES)
        require(safari_state(guest, helper, target).get("expectedReleaseInAnotherTab") is True,
                "Could not stage the expected release in a Safari background tab.")

        blocked = run_case(args, command, archive_args)
        cases["preExistingTab"] = blocked.summary()
        verify_blocked(blocked, args.expected_tag, preflight)
        cases["preExistingTab"]["result"] = "PASS"
        print("PASS Pre-existing Safari release tab blocked the click and the original library was restored.", flush=True)
        close_test_tab(guest, helper, target)

        clean = run_case(args, command, archive_args)
        cases["controlledTimeout"] = clean.summary()
        require(blocked.after == clean.before, "The original guest library fingerprint changed between cases.")
        elapsed = check_timeout(clean, args.expected_tag, preflight)
        cases["controlledTimeout"].update(result="PASS", timeoutSeconds=elapsed)
        close_test_tab(guest, helper, target)
        summary["result"] = "PASS"
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError, KeyboardInterrupt) as error:
        summary["error"] = str(error) or "Interrupted"
        raise
    finally:
        summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")


def run_qa(args):
    args.guest = args.guest.resolve(strict=True)
    args.share = args.share.resolve(strict=True)
    archive_args = ["--sha256-file", str(args.sha256_file), str(args.older_zip), args.expected_tag]
    command = [sys.executable, "-B", str(CLI)]
    result = subprocess.run([*command, "--preflight-only", "--json", *archive_args], capture_output=True, text=True)
    require(result.returncode == 0, result.stderr.strip() or "The archive preflight failed.")
    preflight = json.loads(result.stdout)
    command.append("--require-active-tab")
    if args.check_guard:
        run_guard_check(args, command, archive_args, preflight)
    else:
        check_timeout(run_case(args, command, archive_args), args.expected_tag, preflight)


def main():
    try:
        if len(sys.argv) > 2 and sys.argv[1] == "--transport":
            return controlled_transport(Path(sys.argv[2]), sys.argv[3:])
        parser = argparse.ArgumentParser(description=__doc__)
        parser.add_argument("--guest", type=Path, required=True, help="Isolated guest transport executable")
        parser.add_argument("--share", type=Path, required=True, help="Host directory mounted read-only in the guest")
        parser.add_argument("--guest-share", default="/Volumes/My Shared Files/QA", help="Mount path in the guest")
        parser.add_argument("--sha256-file", type=Path, required=True, help="Published ZIP checksum")
        parser.add_argument("--check-guard", action="store_true", help="Stage a release tab and verify both Safari cases")
        parser.add_argument("older_zip", type=Path, help="Published ZIP with the manual updater")
        parser.add_argument("expected_tag", help="Expected stable GitHub release tag")
        run_qa(parser.parse_args())
    except (RuntimeError, OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        print(f"Safari timeout QA failed. {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
