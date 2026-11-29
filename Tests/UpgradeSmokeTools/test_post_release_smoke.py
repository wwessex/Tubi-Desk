from pathlib import Path
import plistlib
import runpy
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile


CLI = Path(__file__).resolve().parents[2] / "scripts" / "post-release-smoke.py"
RELEASES = "https://github.com/wwessex/Tubi-Desk-macOS/releases"
EXPECTED_URL = RELEASES + "/tag/v1.5.0"


class PostReleaseSmokeTests(unittest.TestCase):
    def setUp(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))
        self.failure = script["SmokeFailure"]
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.directory = Path(workspace.name)
        self.test = script["PostReleaseSmokeTest"](
            SimpleNamespace(guest="unused", guest_share="/QA", expected_tag="v1.5.0"), self.directory
        )
        self.test.guest = Mock(return_value="abc  baseline.zip")
        self.test.stage = Mock()
        self.test.menu = Mock()
        self.test.press = Mock()
        self.test.wait = Mock(return_value="Update Available\nTubi Desk 1.5.0 is available on GitHub.")

    def test_rejects_same_version_and_sparkle_builds_before_guest_calls(self):
        path = self.directory / "baseline.zip"
        for version, extra_fields, message in (
            ("1.5.0", {}, "must be older"),
            ("1.4.0", {"SUPublicEDKey": "test", "SUFeedURL": "https://example.test/feed"}, "manual GitHub updates"),
        ):
            with self.subTest(version=version):
                info = {
                    "CFBundleIdentifier": "com.williamwessex.tubidesk",
                    "CFBundleShortVersionString": version,
                    "CFBundleVersion": "19",
                    **extra_fields,
                }
                with ZipFile(path, "w") as archive:
                    archive.writestr("Tubi Desk.app/Contents/Info.plist", plistlib.dumps(info))
                with self.assertRaisesRegex(self.failure, message):
                    self.test.preflight(path)
        self.test.guest.assert_not_called()

    def test_wrong_version_alert_does_not_press_view_on_github(self):
        self.test.wait.return_value = "Update Available\nTubi Desk 1.6.0 is available on GitHub."
        self.test.wait_for_browser = Mock(return_value=("Safari", RELEASES))
        with self.assertRaisesRegex(self.failure, "did not offer 1.5.0"):
            self.test.run(Path("baseline.zip"), "abc")
        self.assertEqual(self.test.checkpoint, "Update Available")
        self.test.press.assert_not_called()
        self.assertEqual(self.test.report["checks"]["View on GitHub"], "NOT RUN")

    def test_wrong_browser_url_fails_after_matching_alert(self):
        self.test.wait_for_browser = Mock(side_effect=[("Safari", RELEASES), ("Safari", RELEASES + "/tag/v1.6.0")])
        with self.assertRaisesRegex(self.failure, "Observed .*v1.6.0"):
            self.test.run(Path("baseline.zip"), "abc")
        self.test.press.assert_called_once_with("AXButton", "View on GitHub")
        self.assertEqual(self.test.checkpoint, "View on GitHub")
        self.assertEqual(self.test.report["checks"]["Update Available"], "PASS")
        self.assertEqual(self.test.report["observedURL"], RELEASES + "/tag/v1.6.0")

    def test_browser_wait_requires_exact_url(self):
        self.test.guest.side_effect = [
            f"Safari\n{EXPECTED_URL}-preview",
            f"Safari\n{EXPECTED_URL}",
        ]
        with patch("time.sleep"):
            self.assertEqual(self.test.wait_for_browser(EXPECTED_URL), ("Safari", EXPECTED_URL))
        self.assertEqual(self.test.guest.call_count, 2)


if __name__ == "__main__":
    unittest.main()
