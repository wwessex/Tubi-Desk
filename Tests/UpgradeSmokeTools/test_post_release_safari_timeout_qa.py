import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


CLI = Path(__file__).resolve().parents[2] / "scripts" / "post-release-safari-timeout-qa.py"
RELEASES = "https://github.com/wwessex/Tubi-Desk-macOS/releases"
TAG = "v1.12.1"


class SafariTimeoutQATests(unittest.TestCase):
    def setUp(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))
        self.verify = script["verify_timeout"]
        self.transport = script["controlled_transport"]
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
            "checks": {
                "Test build": "PASS", "Update Available": "PASS", "View on GitHub": "FAIL",
                "Guest library restoration": "PASS",
            },
            "safariDiagnostics": {
                "selectedURL": RELEASES, "expectedReleaseInAnotherTab": True, "matchSource": "tabTitle",
            },
            "restore_error": None,
        }
        self.events = [{"event": "controlReady", "clock": 17}, {"event": "timeoutDiagnostic", "clock": 42.5}]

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
        self.events[-1]["clock"] = 41
        with self.assertRaisesRegex(self.failure, "real 25-second deadline"):
            self.check_result()

    def test_rejects_a_changed_original_library(self):
        with self.assertRaisesRegex(self.failure, "library fingerprint changed"):
            self.check_result(after="different")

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
