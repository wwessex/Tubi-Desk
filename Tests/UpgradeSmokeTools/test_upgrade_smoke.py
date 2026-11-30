from contextlib import closing
import json
from pathlib import Path
import plistlib
import runpy
import sqlite3
import struct
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile


CLI = Path(__file__).resolve().parents[2] / "scripts" / "upgrade-smoke.py"
BUNDLE = "com.williamwessex.tubidesk"
INFO_PLIST = "Tubi Desk.app/Contents/Info.plist"
PAYLOAD = b"synthetic member for ZIP integrity checks"


class UpgradeSmokePreflightTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.workspace = Path(workspace.name)

    def archive(self, name, plist_data=None):
        path = self.workspace / name
        with ZipFile(path, "w", compression=ZIP_STORED) as contents:
            if plist_data is not None:
                contents.writestr(INFO_PLIST, plist_data)
            contents.writestr("Tubi Desk.app/Contents/Resources/fixture.txt", PAYLOAD)
        return path

    def package(self, name, version="1.1.0", build="16", identifier=BUNDLE):
        return self.archive(name, plistlib.dumps({
            "CFBundleIdentifier": identifier,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
        }))

    def run_cli(self, baseline, candidate):
        share = Path(tempfile.mkdtemp(dir=self.workspace))
        guest = share / "guest-stub"
        guest.write_text(
            "#!/bin/sh\n"
            "printf '%s\\n' \"$3\" >> \"$0.calls\"\n"
            "if [ \"$3\" = prepare ]; then\n"
            "    echo 'Offline guest stub reached' >&2\n"
            "    exit 42\n"
            "fi\n",
            encoding="utf-8",
        )
        guest.chmod(0o700)
        result = subprocess.run(
            [sys.executable, str(CLI), "--guest", str(guest), "--share", str(share),
             str(baseline), str(candidate)],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(result.stderr, "")
        reports = list(share.glob("upgrade-smoke-*/report.json"))
        self.assertEqual(len(reports), 1, result.stdout)
        report = json.loads(reports[0].read_text(encoding="utf-8"))
        trace = guest.with_suffix(".calls")
        calls = trace.read_text(encoding="utf-8").splitlines() if trace.exists() else []
        return report, calls

    def assert_rejected(self, baseline, candidate, message):
        report, calls = self.run_cli(baseline, candidate)
        self.assertEqual(calls, [])
        self.assertIn(message, report["error"])
        checks = report["checks"]
        self.assertEqual(checks.pop("Baseline fixture"), "FAIL")
        self.assertEqual(set(checks.values()), {"NOT RUN"})

    def test_newer_versions_and_builds_reach_guest_boundary(self):
        for before, after in [(("1.9.0", "99"), ("1.10.0", "1")),
                              (("1.1.0", "9"), ("1.1.0", "10"))]:
            with self.subTest(before=before, after=after):
                report, calls = self.run_cli(
                    self.package("baseline.zip", *before), self.package("candidate.zip", *after)
                )
                self.assertEqual(calls, ["prepare", "restore"])
                self.assertIn("Offline guest stub reached", report["error"])
                self.assertEqual(report["baseline"], {"version": before[0], "build": before[1]})
                self.assertEqual(report["candidate"], {"version": after[0], "build": after[1]})

    def test_equal_or_older_versions_are_rejected(self):
        baseline = self.package("baseline.zip", "1.1.0", "16")
        for version, build in [("1.1.0", "16"), ("1.1.0", "15"), ("1.0.9", "99")]:
            with self.subTest(version=version, build=build):
                self.assert_rejected(baseline, self.package("candidate.zip", version, build),
                                     "The candidate must be newer than the baseline.")

    def test_bad_zip_is_rejected_in_either_position(self):
        bad = self.workspace / "bad.zip"
        bad.write_bytes(b"ordinary bytes with no ZIP structure")
        valid = self.package("valid.zip")
        self.assert_rejected(bad, valid, "Invalid ZIP archive")
        self.assert_rejected(valid, bad, "Invalid ZIP archive")

    def test_bad_crc_is_reported(self):
        baseline = self.package("baseline.zip")
        candidate = self.package("candidate.zip", build="17")
        data = candidate.read_bytes()
        self.assertEqual(data.count(PAYLOAD), 1)
        candidate.write_bytes(data.replace(PAYLOAD, PAYLOAD[:-1] + b"!", 1))
        self.assert_rejected(baseline, candidate, "Archive integrity check failed")

    def test_invalid_deflate_stream_is_reported(self):
        baseline = self.package("baseline.zip")
        candidate = self.package("candidate.zip", build="17")
        with ZipFile(candidate, "a") as contents:
            contents.writestr("compressed.txt", PAYLOAD, compress_type=ZIP_DEFLATED)
            offset = contents.getinfo("compressed.txt").header_offset
        data = bytearray(candidate.read_bytes())
        name_length, extra_length = struct.unpack_from("<HH", data, offset + 26)
        compressed_start = offset + 30 + name_length + extra_length
        # DEFLATE block type 3 is reserved. Set its two bits in the first block header.
        data[compressed_start] |= 0b110
        candidate.write_bytes(data)
        self.assert_rejected(baseline, candidate, "Invalid ZIP archive")

    def test_missing_info_plist_is_rejected(self):
        self.assert_rejected(self.package("baseline.zip"), self.archive("candidate.zip"),
                             "Missing Tubi Desk Info.plist")

    def test_malformed_or_non_dictionary_info_plist_is_rejected(self):
        baseline = self.package("baseline.zip")
        for data in [b'<?xml version="1.0"?><plist><dict>', plistlib.dumps(["unexpected array"])]:
            with self.subTest(data=data):
                self.assert_rejected(baseline, self.archive("candidate.zip", data), "Invalid Info.plist")

    def test_wrong_bundle_identifier_is_rejected(self):
        candidate = self.package("candidate.zip", identifier="com.example.fixture")
        self.assert_rejected(self.package("baseline.zip"), candidate, "Unexpected bundle identifier")

    def test_invalid_or_missing_version_fields_are_rejected(self):
        baseline = self.package("baseline.zip")
        for candidate, field in [
            (self.package("bad-version.zip", version="1.2-beta"), "CFBundleShortVersionString"),
            (self.package("bad-build.zip", build=17), "CFBundleVersion"),
            (self.archive("missing-build.zip", plistlib.dumps({
                "CFBundleIdentifier": BUNDLE, "CFBundleShortVersionString": "1.2.0",
            })), "CFBundleVersion"),
        ]:
            with self.subTest(archive=candidate.name):
                self.assert_rejected(baseline, candidate, f"Invalid {field}")


class UpgradeSmokeLibraryTests(unittest.TestCase):
    def test_film_row_labels_accept_optional_year_and_runtime(self):
        script = CLI.with_name("smoke_guest.py")
        rows = runpy.run_path(str(script))["film_row_titles"]
        self.assertEqual(rows(
            " AXButton | Open on Tubi\n"
            " AXButton | Mama, Film, 2013, 1 hr, 40 min\n"
            " AXButton | Short Film, Film, 25 min\n"
            " AXButton | Unknown Year, Film\n"
            " AXButton | Long Way, Film, 1998\n"
            " AXButton | Example, Film, TV series\n"
        ), ["Mama", "Short Film", "Unknown Year", "Long Way"])

    def test_collection_memberships_use_the_store_entity_numbers(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            smoke_test = runpy.run_path(str(CLI))["SmokeTest"]
        for collection in (2, 3):
            with self.subTest(collection_entity=collection), closing(sqlite3.connect(":memory:")) as database:
                database.row_factory = sqlite3.Row
                database.executescript(f"""
                    CREATE TABLE Z_PRIMARYKEY (Z_ENT INTEGER, Z_NAME TEXT);
                    INSERT INTO Z_PRIMARYKEY VALUES (1, 'SavedTitle'), ({collection}, 'TitleCollection');
                    CREATE TABLE ZSAVEDTITLE (Z_PK INTEGER, ZID TEXT);
                    INSERT INTO ZSAVEDTITLE VALUES (1, 'movies/123');
                    CREATE TABLE ZTITLECOLLECTION (Z_PK INTEGER, ZID BLOB);
                    INSERT INTO ZTITLECOLLECTION VALUES (1, X'ABCD');
                    CREATE TABLE Z_1COLLECTIONS (Z_1TITLES INTEGER, Z_{collection}COLLECTIONS INTEGER);
                    INSERT INTO Z_1COLLECTIONS VALUES (1, 1);
                """)
                test = smoke_test.__new__(smoke_test)
                test.query = lambda sql: [dict(row) for row in database.execute(sql)]

                self.assertEqual(test.collection_memberships(), [{"title": "movies/123", "collection": "ABCD"}])


if __name__ == "__main__":
    unittest.main()
