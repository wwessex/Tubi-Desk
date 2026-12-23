#!/usr/bin/env python3
"""Validate a Tubi Desk ZIP and check its manual GitHub updater in an isolated macOS guest."""

import argparse
import hashlib
import json
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from smoke_guest import (
    AX_ACTION_FAILED, GuestCommandFailure, GuestSmokeTest, SmokeFailure, numeric_version, package_version, require,
)


RELEASES = "https://github.com/wwessex/Tubi-Desk/releases"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
NOTICES = ("Update Available", "Tubi Desk Is Up to Date", "Could Not Check for Updates")
CHECKS = ("Test build", "Update Available", "View on GitHub", "Guest library restoration")


def preflight(archive, expected_tag, sha256_file, report):
    version, build = package_version(archive, manual_update=True)
    expected_version = expected_tag[1:]
    require(re.fullmatch(VERSION, version) and numeric_version((version,)) < numeric_version((expected_version,)),
            f"The test build version {version} must be older than {expected_tag}.")

    digest = hashlib.sha256()
    with archive.open("rb") as contents:
        for block in iter(lambda: contents.read(1024 * 1024), b""):
            digest.update(block)
    sha256 = digest.hexdigest()
    report["testBuild"] = {"version": version, "build": build, "sha256": sha256}
    if sha256_file is not None:
        entry = re.fullmatch(
            r"([0-9a-fA-F]{64})(?:[ \t]+[^\r\n]+)?",
            sha256_file.read_text(encoding="utf-8").strip(),
        )
        require(entry is not None, "The SHA-256 file must contain exactly one SHA-256 checksum.")
        expected = entry[1].lower()
        report["expectedSHA256"] = expected
        require(sha256 == expected, f"Input ZIP SHA-256 mismatch. Expected {expected}, got {sha256}.")
    return sha256


class PostReleaseSmokeTest(GuestSmokeTest):
    def __init__(self, args, report_dir):
        super().__init__(args, report_dir)
        self.version = args.expected_tag[1:]
        self.require_active_tab = args.require_active_tab
        self.report = {
            "expectedTag": args.expected_tag,
            "expectedURL": f"{RELEASES}/tag/{args.expected_tag}",
            "checks": dict.fromkeys(CHECKS, "NOT RUN"),
        }
        self.checkpoint = CHECKS[0]

    def wait_for_browser(self, expected_url, timeout=25):
        started = time.monotonic()
        deadline = started + timeout
        browser = observed_url = None
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            try:
                page = self.guest(self.share / "guest-ax-autoplay", "browser-page",
                                  timeout=min(12, remaining)).splitlines()
            except GuestCommandFailure as error:
                # Safari may still be activating or have no accessible web area.
                if error.returncode not in (4, 6):
                    raise
                page = []
            except subprocess.TimeoutExpired:
                if time.monotonic() < deadline:
                    raise  # The transport timed out before the browser deadline.
                break

            # A poll started in time can still return too late. Only earlier
            # observations may establish the foreground or background result.
            received = time.monotonic()
            if received >= deadline:
                if len(page) == 2:
                    self.report.setdefault("lateBrowserPages", []).append({
                        "expectedURL": expected_url, "timeoutSeconds": timeout,
                        "elapsedSeconds": received - started, "browser": page[0], "url": page[1],
                    })
                break
            if len(page) == 2:
                browser, observed_url = page
                if observed_url == expected_url:
                    return browser, observed_url
            time.sleep(min(0.25, deadline - received))
        return browser, observed_url

    def safari_snapshot(self):
        diagnostics = {"selectedURL": None, "expectedReleaseInAnotherTab": None}
        try:
            payload = self.guest(
                self.share / "guest-ax-autoplay", "safari-diagnostics", self.report["expectedURL"], timeout=5
            )
            snapshot = json.loads(payload)
            if not isinstance(snapshot, dict):
                raise ValueError("The helper returned invalid Safari diagnostics.")
            selected_url = snapshot.get("selectedURL")
            other_tab = snapshot.get("expectedReleaseInAnotherTab")
            match_source = snapshot.get("matchSource")
            count = snapshot.get("tabCount")
            if ((count is not None and (type(count) is not int or count < 1))
                    or (selected_url is not None and not isinstance(selected_url, str))
                    or (other_tab is not None and not isinstance(other_tab, bool))
                    or match_source not in (None, "tabURL", "tabTitle")):
                raise ValueError("The helper returned invalid Safari diagnostics.")
        except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as error:
            diagnostics["error"] = str(error)
            print(f"Safari diagnostics unavailable. {error}", flush=True)
            return diagnostics

        if count is not None:
            diagnostics["tabCount"] = count
        diagnostics.update(selectedURL=selected_url, expectedReleaseInAnotherTab=other_tab)
        if match_source is not None:
            diagnostics["matchSource"] = match_source
        return diagnostics

    def verify_background_tab(self, before, after):
        # A title is only a way to locate a tab. Require a single new tab
        # and verify its actual frontmost web area after selecting it.
        if not (before.get("selectedURL") == after.get("selectedURL") == RELEASES
                and before.get("expectedReleaseInAnotherTab") is False
                and after.get("expectedReleaseInAnotherTab") is True
                and after.get("matchSource") in ("tabURL", "tabTitle")
                and "tabCount" in before and after.get("tabCount") == before["tabCount"] + 1):
            return False
        target = self.report["expectedURL"]
        self.guest(self.share / "guest-ax-autoplay", "safari-select-release-tab", target, timeout=5)
        browser, url = self.wait_for_browser(target, timeout=5)
        self.report["selectedTabURL"] = url
        require(browser == "Safari" and url == target,
                f"Safari tab did not open {target}. Observed {url or 'no accessible page'}.")
        self.report.update(destination="background", observedURL=url)
        print("Verified the exact release URL after selecting a new Safari background tab.")
        return True

    def run(self, archive, sha256):
        checks = self.report["checks"]
        guest_archive = self.share / self.report_dir.name / archive.name
        checksum = self.guest("/usr/bin/shasum", "-a", "256", guest_archive)
        require(checksum.split()[:1] == [sha256], "The guest ZIP does not match the staged test ZIP.")

        self.stage("prepare-update")
        self.report["guestOS"] = self.guest("/usr/bin/sw_vers", "-productVersion")
        self.guest("/usr/bin/open", RELEASES)
        initial_browser, initial_url = self.wait_for_browser(RELEASES)
        require(initial_url == RELEASES,
                "Could not verify the releases page in the guest’s default browser before testing. "
                f"Observed {initial_url or 'no accessible page'}.")
        self.stage("launch")
        checks[self.checkpoint] = "PASS"

        self.checkpoint = "Update Available"
        self.menu("Check for Updates…")
        alert = self.wait(lambda tree: any(notice in tree for notice in NOTICES), "the GitHub update alert", timeout=26)
        self.report["alert"] = next(notice for notice in NOTICES if notice in alert)
        require(self.report["alert"] == self.checkpoint,
                f"Expected Update Available. The app showed {self.report['alert']}.")
        expected_message = f"Tubi Desk {self.version} is available on GitHub."
        if expected_message not in alert:
            (self.report_dir / "last-window.txt").write_text(alert + "\n", encoding="utf-8")
            raise SmokeFailure(f"Update Available did not offer {self.version}. See last-window.txt.")
        checks[self.checkpoint] = "PASS"

        self.checkpoint = "View on GitHub"
        before = {}
        if initial_browser == "Safari" and not self.require_active_tab:
            before = self.safari_snapshot()
            self.report["safariBeforeClick"] = before
            require(before.get("expectedReleaseInAnotherTab") is not True
                    and before.get("selectedURL") != self.report["expectedURL"],
                    "Close the existing Safari release tab before testing View on GitHub.")
        self.report["viewOnGitHubMethod"] = "accessibility press"
        try:
            self.press("AXButton", "View on GitHub")
        except GuestCommandFailure as failure:
            if failure.returncode != AX_ACTION_FAILED:
                raise
            print(f"{failure} Trying a guest click for View on GitHub.", flush=True)
            try:
                self.click("AXButton", "View on GitHub")
            except SmokeFailure as click_failure:
                # AXPress can report an error after the app has already opened the browser.
                print(f"{click_failure} Checking the guest browser for the release.", flush=True)
            else:
                self.report["viewOnGitHubMethod"] = "guest click"
        wait_started = time.monotonic()
        browser, url = self.wait_for_browser(self.report["expectedURL"])
        self.report["browserWaitSeconds"] = time.monotonic() - wait_started
        self.report["browser"] = browser
        self.report["observedURL"] = url
        if url == self.report["expectedURL"]:
            self.report["destination"] = "foreground"
        else:
            after = self.safari_snapshot()
            self.report["safariDiagnostics"] = after
            if after.get("expectedReleaseInAnotherTab"):
                print("Safari reported a possible release tab. Its title alone cannot verify the destination.")
            require(browser == "Safari" and url == RELEASES and before
                    and self.verify_background_tab(before, after),
                    f"Expected {self.report['expectedURL']} in the guest browser. Observed {url or 'no accessible page'}.")
        checks[self.checkpoint] = "PASS"


def run_preflight_only(args):
    report = {"expectedTag": args.expected_tag}
    error = None
    try:
        preflight(args.older_zip, args.expected_tag, args.sha256_file, report)
    except (RuntimeError, OSError, ValueError, KeyboardInterrupt) as failure:
        error = str(failure) or "Interrupted"

    if args.json:
        report["checks"] = {"Test build": "PASS" if error is None else "FAIL"}
        report["error"] = error
        print(json.dumps(report, indent=2))
    if error is not None:
        print(f"Preflight failed. {error}", file=sys.stderr)
        return 1

    if not args.json:
        build = report["testBuild"]
        print(f"Preflight passed for Tubi Desk {build['version']} (build {build['build']}).")
        print(f"SHA-256 {build['sha256']}")
        if args.sha256_file is not None:
            print("SHA-256 matched the supplied checksum file.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preflight-only", action="store_true", help="Check the ZIP without using a guest")
    parser.add_argument("--json", action="store_true", help="Print a JSON report in --preflight-only mode")
    parser.add_argument("--require-active-tab", action="store_true",
                        help="Require the release to become active without selecting a background tab")
    parser.add_argument("--guest", type=Path, help="Executable transport required for the guest smoke test")
    parser.add_argument("--share", type=Path, help="Read-only guest mount source required for the guest smoke test")
    parser.add_argument("--guest-share", default="/Volumes/My Shared Files/QA", help="Mount path inside the guest")
    parser.add_argument("--sha256-file", type=Path, help="Verify the input ZIP against this SHA-256 file")
    parser.add_argument("older_zip", type=Path, help="Older test ZIP with manual Check for Updates enabled")
    parser.add_argument("expected_tag", help="Expected stable GitHub tag (for example, v1.5.0)")
    args = parser.parse_args()
    if not re.fullmatch("v" + VERSION, args.expected_tag):
        parser.error("Supply a stable GitHub tag in the form vX.Y.Z.")
    if args.preflight_only:
        return run_preflight_only(args)
    if args.json:
        parser.error("--json requires --preflight-only.")
    if args.guest is None or args.share is None:
        parser.error("--guest and --share are required for the guest smoke test.")

    args.guest = args.guest.resolve(strict=True)
    report_dir = Path(tempfile.mkdtemp(prefix="upgrade-smoke-", dir=args.share))
    test = PostReleaseSmokeTest(args, report_dir)
    checks = test.report["checks"]
    error = restore_error = None
    restore_needed = False
    print(f"Report directory {report_dir}", flush=True)
    try:
        archive = report_dir / "baseline.zip"
        shutil.copyfile(args.older_zip, archive)
        sha256 = preflight(archive, args.expected_tag, args.sha256_file, test.report)
        shutil.copyfile(Path(__file__).with_name("upgrade-smoke-guest.sh"), report_dir / test.remote_script.name)
        restore_needed = True
        test.run(archive, sha256)
    except (RuntimeError, OSError, subprocess.SubprocessError, ValueError, KeyboardInterrupt) as failure:
        error = str(failure) or "Interrupted"
        checks[test.checkpoint] = "FAIL"
        print(f"{test.checkpoint}: {error}", flush=True)
    finally:
        if restore_needed:
            try:
                if test.stage("restore"):
                    checks["Guest library restoration"] = "PASS"
            except (RuntimeError, OSError, subprocess.SubprocessError, KeyboardInterrupt) as failure:
                restore_error = str(failure) or "Interrupted"
                checks["Guest library restoration"] = "FAIL"
                print(f"Guest library restoration failed. {restore_error}", flush=True)
                print(f"Retry restoration with {shlex.join(map(str, (test.transport, *test.stage_command('restore'))))}")

    test.report.update(error=error, restore_error=restore_error)
    (report_dir / "report.json").write_text(json.dumps(test.report, indent=2) + "\n", encoding="utf-8")
    for check, result in checks.items():
        print(f"{result:7} {check}")
    if test.report.get("observedURL"):
        print(f"{test.report['browser']} opened {test.report['observedURL']}")
    return 0 if all(result == "PASS" for result in checks.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
