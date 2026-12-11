import json
from pathlib import Path, PurePosixPath
import runpy
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, call, patch


CLI = Path(__file__).resolve().parents[2] / "scripts" / "post-release-safari-timeout-qa.py"
RELEASES = "https://github.com/wwessex/Tubi-Desk/releases"
TAG = "v1.12.1"


class SafariTimeoutQATests(unittest.TestCase):
    def setUp(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))
        self.verify = script["verify_timeout"]
        self.verify_blocked = script["verify_blocked"]
        self.transport = script["controlled_transport"]
        self.guard_check = script["run_guard_check"]
        self.close_tab = script["close_test_tab"]
        self.evidence = script["CaseEvidence"]
        self.bundle = script["BUNDLE"]
        self.failure = script["SmokeFailure"]
        self.preflight = {
            "testBuild": {"version": "1.12.0", "build": "30", "sha256": "fixture"},
            "expectedSHA256": "fixture",
        }
        self.report = {
            **self.preflight,
            "expectedTag": TAG,
            "expectedURL": f"{RELEASES}/tag/{TAG}",
            "observedURL": RELEASES,
            "browser": "Safari",
            "viewOnGitHubMethod": "guest click",
            "browserWaitSeconds": 25.5,
            "checks": {
                "Test build": "PASS", "Update Available": "PASS", "View on GitHub": "FAIL",
                "Guest library restoration": "PASS",
            },
            "safariDiagnostics": {
                "selectedURL": RELEASES, "expectedReleaseInAnotherTab": True, "matchSource": "tabTitle",
            },
            "restore_error": None,
        }
        self.events = [
            {"event": "viewOnGitHubPress"},
            {"event": "accessibilityPressRejected"},
            {"event": "viewOnGitHubGuestClick"},
            {"event": "controlReady"},
            {"event": "timeoutDiagnostic"},
        ]

    def check_result(self, exit_status=1, after="original"):
        return self.verify(self.report, self.events, exit_status, TAG, self.preflight, "original", after)

    def test_accepts_the_controlled_failure_and_restored_library(self):
        self.assertEqual(self.check_result(), 25.5)

    def test_rejects_a_successful_smoke_exit(self):
        with self.assertRaisesRegex(self.failure, "did not fail specifically at View on GitHub"):
            self.check_result(exit_status=0)

    def test_rejects_missing_background_tab_evidence(self):
        self.report["safariDiagnostics"]["expectedReleaseInAnotherTab"] = False
        with self.assertRaisesRegex(self.failure, "did not identify both"):
            self.check_result()

    def test_rejects_diagnostics_before_the_deadline(self):
        self.report["browserWaitSeconds"] = 24
        with self.assertRaisesRegex(self.failure, "real 25-second deadline"):
            self.check_result()

    def test_rejects_timeout_without_a_guest_click(self):
        self.events.remove({"event": "viewOnGitHubGuestClick"})
        with self.assertRaisesRegex(self.failure, "one guest click"):
            self.check_result()

    def test_rejects_a_changed_original_library(self):
        with self.assertRaisesRegex(self.failure, "library fingerprint changed"):
            self.check_result(after="different")

    def blocked_case(self):
        report = {key: value for key, value in self.report.items()
                  if key not in {"browser", "observedURL", "safariDiagnostics", "browserWaitSeconds"}}
        report["error"] = f"Close the already-open Safari tab for {report['expectedURL']} and rerun the QA check."
        events = [{"event": "viewOnGitHubBlocked", "before": self.report["safariDiagnostics"]}]
        return self.evidence(Path("blocked"), Path("blocked/report.json"), report, events, 1, "original", "original")

    def test_blocked_case_rejects_forwarding_the_click(self):
        case = self.blocked_case()
        case.events.append({"event": "viewOnGitHubPress"})
        with self.assertRaisesRegex(self.failure, "blocking the click"):
            self.verify_blocked(case, TAG, self.preflight)

    def test_close_test_tab_reselects_releases_after_safari_selects_another_tab(self):
        guest = Mock()
        helper = PurePosixPath("/guest/share/guest-ax-autoplay")
        target = self.report["expectedURL"]
        states = Mock(side_effect=[{"selectedURL": target}, {"selectedURL": "https://example.com"}])
        with patch.dict(self.close_tab.__globals__, {"wait_for_safari": Mock(), "safari_state": states}), patch("time.sleep"):
            self.close_tab(guest, helper, target)
        self.assertEqual(states.call_count, 2)
        self.assertEqual(guest.guest.call_args_list, [
            call("/usr/bin/open", RELEASES), call(helper, "safari-select-release-tab", target),
            call(helper, "safari-close-release-tab", target), call("/usr/bin/open", RELEASES),
        ])

    def test_guard_check_records_each_case_and_stops_if_first_restore_fails(self):
        helper = PurePosixPath("/guest/share/guest-ax-autoplay")
        guest = Mock(share=helper.parent)
        command, archives = ["smoke"], ["archive"]
        target = self.report["expectedURL"]
        for restored in (True, False):
            with self.subTest(restored=restored), tempfile.TemporaryDirectory() as directory:
                args = SimpleNamespace(share=Path(directory), expected_tag=TAG)
                blocked = self.blocked_case()
                if not restored:
                    blocked.after = "changed"
                clean = self.evidence(Path("clean"), Path("clean/report.json"), self.report,
                                      self.events, 1, "original", "original")
                actions = Mock()
                actions.run_case.side_effect = [blocked, clean]
                states = Mock(side_effect=[{}, self.report["safariDiagnostics"]])
                with patch.dict(self.guard_check.__globals__, {
                    "GuestSmokeTest": Mock(return_value=guest), "wait_for_safari": Mock(),
                    "safari_state": states, "run_case": actions.run_case, "close_test_tab": actions.close,
                }), patch("builtins.print"):
                    if restored:
                        self.guard_check(args, command, archives, self.preflight)
                    else:
                        with self.assertRaisesRegex(self.failure, "library fingerprint changed"):
                            self.guard_check(args, command, archives, self.preflight)
                summary_path, = args.share.glob("safari-guard-*/report.json")
                summary = json.loads(summary_path.read_text(encoding="utf-8"))
                self.assertEqual(summary["cases"]["preExistingTab"]["viewOnGitHubPresses"], 0)
                self.assertEqual(summary["cases"]["preExistingTab"]["viewOnGitHubGuestClicks"], 0)
                if restored:
                    self.assertEqual(actions.mock_calls, [
                        call.run_case(args, command, archives), call.close(guest, helper, target),
                        call.run_case(args, command, archives), call.close(guest, helper, target),
                    ])
                    self.assertEqual(summary["result"], "PASS")
                    self.assertEqual(summary["cases"]["controlledTimeout"]["viewOnGitHubPresses"], 1)
                    self.assertEqual(summary["cases"]["controlledTimeout"]["viewOnGitHubGuestClicks"], 1)
                    self.assertEqual(summary["cases"]["controlledTimeout"]["timeoutSeconds"], 25.5)
                    for case in summary["cases"].values():
                        self.assertEqual(case["libraryRestoration"], {
                            "result": "PASS", "smokeCheck": "PASS", "error": None, "fingerprintBefore": "original",
                            "fingerprintAfter": "original",
                        })
                else:
                    self.assertEqual(actions.mock_calls, [call.run_case(args, command, archives)])
                    self.assertEqual(summary["result"], "FAIL")
                    self.assertEqual(set(summary["cases"]), {"preExistingTab"})
                    self.assertEqual(summary["cases"]["preExistingTab"]["libraryRestoration"]["result"], "FAIL")

    def test_reports_the_cause_when_the_click_is_blocked(self):
        for field in ("browser", "observedURL", "safariDiagnostics"):
            del self.report[field]
        self.report["error"] = "Close the already-open Safari tab and rerun the QA check."
        self.events = []
        with self.assertRaisesRegex(self.failure, "Close the already-open Safari tab"):
            self.check_result()

    def test_rejects_a_pre_existing_release_tab_before_clicking(self):
        target = self.report["expectedURL"]
        guest = "/stub/guest"
        helper = "/guest/share/guest-ax-autoplay"
        press = [helper, "press", self.bundle, "AXButton", "View on GitHub"]
        diagnostic = [guest, helper, "safari-diagnostics", target]

        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "control.json"
            config.write_text(json.dumps({"guest": guest, "helper": helper, "expectedURL": target}), encoding="utf-8")
            for match_source in ("tabTitle", "tabURL"):
                with self.subTest(match_source=match_source):
                    before = {"selectedURL": RELEASES, "expectedReleaseInAnotherTab": True, "matchSource": match_source}
                    result = subprocess.CompletedProcess(diagnostic, 0, json.dumps(before), "")
                    with patch("subprocess.run", return_value=result) as native, patch("time.sleep"):
                        with self.assertRaisesRegex(self.failure, "Close the already-open Safari tab"):
                            self.transport(config, press)
                    native.assert_called_once_with(diagnostic, capture_output=True, text=True, timeout=3)
                    events = config.with_name("safari-control.jsonl")
                    event, = events.read_text(encoding="utf-8").splitlines()
                    self.assertEqual(json.loads(event)["event"], "viewOnGitHubBlocked")
                    events.unlink()

    def test_rejects_the_press_and_forwards_one_guest_click_before_selecting_releases(self):
        target = self.report["expectedURL"]
        guest = "/stub/guest"
        helper = "/guest/share/guest-ax-autoplay"
        press = [helper, "press", self.bundle, "AXButton", "View on GitHub"]
        click = ["/guest/share/guest-input", "click", "512", "393"]
        diagnostic = [guest, helper, "safari-diagnostics", target]
        select = [guest, helper, "safari-select-releases-tab"]
        before = {"selectedURL": RELEASES, "expectedReleaseInAnotherTab": False}
        opened = {"selectedURL": target, "expectedReleaseInAnotherTab": False}
        background = self.report["safariDiagnostics"]
        responses = [
            subprocess.CompletedProcess(diagnostic, 0, json.dumps(before), ""),
            subprocess.CompletedProcess([guest, *click], 0, "", ""),
            subprocess.CompletedProcess(diagnostic, 0, json.dumps(opened), ""),
            subprocess.CompletedProcess(select, 0, "", ""),
            subprocess.CompletedProcess(diagnostic, 0, json.dumps(background), ""),
        ]
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "control.json"
            config.write_text(json.dumps({"guest": guest, "helper": helper, "expectedURL": target}), encoding="utf-8")
            with patch("subprocess.run", side_effect=responses) as native, patch("time.sleep"), patch("sys.stderr"):
                self.assertEqual(self.transport(config, press), 7)
                self.assertEqual(self.transport(config, click), 0)
            self.assertEqual([item.args[0] for item in native.call_args_list],
                             [diagnostic, [guest, *click], diagnostic, select, diagnostic])
            events = config.with_name("safari-control.jsonl").read_text(encoding="utf-8").splitlines()
            self.assertEqual([json.loads(event)["event"] for event in events],
                             ["viewOnGitHubPress", "accessibilityPressRejected", "viewOnGitHubGuestClick", "controlReady"])
