import gzip
import hashlib
import json
from pathlib import Path
import plistlib
import runpy
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile


CLI = Path(__file__).resolve().parents[2] / "scripts" / "watchlist-smoke.py"


class WatchlistSmokeTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.share = Path(workspace.name)
        self.zip = self.share / "candidate.zip"
        with ZipFile(self.zip, "w") as archive:
            archive.writestr("Tubi Desk.app/Contents/Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "com.williamwessex.tubidesk",
                "CFBundleShortVersionString": "1.6.0", "CFBundleVersion": "22",
            }))
        self.digest = hashlib.sha256(self.zip.read_bytes()).hexdigest()
        self.guest = self.share / "guest"
        self.guest.write_text(
            '#!/bin/sh\nprintf "%s %s\\n" "$1" "$3" >> "$0.calls"\n'
            'if [ "$1" = /usr/bin/shasum ]; then printf "%064d\\n" 0; fi\n',
            encoding="utf-8",
        )
        self.guest.chmod(0o700)

    def run_cli(self, digest):
        result = subprocess.run(
            [sys.executable, "-B", str(CLI), "--guest", str(self.guest),
             "--share", str(self.share), "--sha256", digest, str(self.zip)],
            capture_output=True, text=True, timeout=10,
        )
        reports = list(self.share.glob("upgrade-smoke-*/report.json"))
        report = json.loads(reports[0].read_text(encoding="utf-8")) if reports else None
        trace = self.guest.with_suffix(".calls")
        return result, report, trace.read_text(encoding="utf-8").splitlines() if trace.exists() else []

    def test_malformed_sha_is_rejected_before_preflight(self):
        result, report, calls = self.run_cli("invalid")
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIsNone(report)
        self.assertEqual(calls, [])

    def test_wrong_host_sha_does_not_contact_guest(self):
        result, report, calls = self.run_cli("0" * 64)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("does not match the verified candidate", report["error"])
        self.assertEqual(report["candidate"], {"version": "1.6.0", "build": "22", "sha256": self.digest})
        self.assertEqual(calls, [])

    def test_wrong_guest_sha_does_not_prepare_or_modify_the_guest_library(self):
        result, report, calls = self.run_cli(self.digest)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("does not match the staged candidate", report["error"])
        self.assertEqual(len(calls), 1)
        self.assertTrue(calls[0].startswith("/usr/bin/shasum "))
        self.assertEqual(report["checks"]["Guest library restoration"], "NOT RUN")

    def test_stale_guest_helper_does_not_prepare_or_modify_the_guest_library(self):
        (self.share / "guest-ax-autoplay").write_bytes(b"current host helper")
        self.guest.write_text(
            '#!/bin/sh\nprintf "%s %s\\n" "$1" "$4" >> "$0.calls"\n'
            f'case "$4" in */baseline.zip) echo "{self.digest}" ;; *) printf "%064d\\n" 0 ;; esac\n',
            encoding="utf-8",
        )
        result, report, calls = self.run_cli(self.digest)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("older guest-ax-autoplay", report["error"])
        self.assertEqual(len(calls), 2)
        self.assertTrue(all(call.startswith("/usr/bin/shasum ") for call in calls))
        self.assertEqual(report["checks"]["Guest library restoration"], "NOT RUN")

    @unittest.skipUnless(sys.platform == "darwin", "The Watchlist fixture uses SwiftData on macOS.")
    def test_fixture_helper_compiles_with_the_library_schema(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))

        script["write_fixture"](self.share)

        self.assertTrue((self.share / "seed-watchlist").is_file())

    def test_fixture_includes_the_boundary_and_omits_the_unavailable_score(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))
        with patch("subprocess.run") as compile_fixture:
            films = script["write_fixture"](self.share)
        compile_fixture.assert_called_once()
        dataset = gzip.decompress((self.share / "IMDb-title-ratings.dataset").read_bytes()).decode("utf-8")
        rows = {}
        for line in dataset.splitlines()[1:]:
            imdb_id, score, _ = line.split("\t")
            rows[imdb_id] = float(score)
        self.assertEqual(rows, {film["imdbID"]: film["score"] for film in films if film["score"] is not None})
        self.assertEqual(sorted(rows.values()), [6.9, 7.0, 7.8, 9.1])
        self.assertEqual(sum(film["score"] is None for film in films), 1)
