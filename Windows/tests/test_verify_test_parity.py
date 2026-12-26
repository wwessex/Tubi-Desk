import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET


class TestVerifyTestParity(unittest.TestCase):
    suite = "Example.Tests"
    first_row = 'TheoryTests.HandlesValue(value: "first\u2028row")'
    second_row = 'TheoryTests.HandlesValue(value: "second row")'
    cases = {first_row: "passed", second_row: "skipped", "CoreTests.Check": "passed"}

    def setUp(self):
        temporary = TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        source = Path(__file__).resolve().parents[1] / "scripts" / "verify-test-parity.py"
        self.verifier = self.root / "scripts" / source.name
        self.verifier.parent.mkdir()
        shutil.copyfile(source, self.verifier)
        baseline = self.root / "tests" / "test-parity-baseline.json"
        baseline.parent.mkdir()
        baseline.write_text(json.dumps({"suites": {self.suite: self.cases}}), encoding="utf-8")

    def reports(self, architecture, cases):
        folder = self.root / architecture
        folder.mkdir()
        discovery = []
        test_run = ET.Element("TestRun", xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010")
        results = ET.SubElement(test_run, "Results")
        for case, outcome in cases.items():
            name = f"{self.suite}.{case}"
            discovery.append(f"  {name}\n")
            ET.SubElement(results, "UnitTestResult", testName=name,
                          outcome={"passed": "Passed", "skipped": "NotExecuted"}[outcome])
        (folder / "discovery.txt").write_text("".join(discovery), encoding="utf-8-sig", newline="\r\n")
        ET.ElementTree(test_run).write(folder / "tests.trx", encoding="utf-8")
        return folder

    def verify(self, x64, arm64=None):
        command = [sys.executable, str(self.verifier), self.suite,
                   str(x64 / "discovery.txt"), str(x64 / "tests.trx")]
        if arm64 is not None:
            command.extend(("--compare-with", str(arm64)))
        return subprocess.run(command, capture_output=True, text=True)

    def test_matches_reordered_reports_with_unicode_theory_arguments(self):
        x64 = self.reports("x64", self.cases)
        arm64 = self.reports("arm64", dict(reversed(self.cases.items())))
        result = self.verify(x64, arm64)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("3 case identities and outcomes match", result.stdout)

    def test_rejects_replaced_row_even_when_both_architectures_agree(self):
        changed = dict(self.cases)
        changed[self.second_row.replace("second", "replacement")] = changed.pop(self.second_row)
        x64 = self.reports("x64", changed)
        arm64 = self.reports("arm64", changed)
        result = self.verify(x64, arm64)
        self.assertEqual(result.returncode, 1)
        self.assertIn("Mismatch between Example.Tests TRX and full case baseline", result.stderr)

    def test_rejects_different_theory_rows_between_architectures(self):
        changed = dict(self.cases)
        changed[self.second_row.replace("second", "replacement")] = changed.pop(self.second_row)
        result = self.verify(self.reports("x64", self.cases), self.reports("arm64", changed))
        self.assertEqual(result.returncode, 1)
        self.assertIn("Mismatch between Example.Tests x64 and ARM64 reports", result.stderr)

    def test_rejects_swapped_outcomes_with_unchanged_totals(self):
        changed = dict(self.cases)
        changed[self.first_row], changed[self.second_row] = changed[self.second_row], changed[self.first_row]
        result = self.verify(self.reports("x64", changed))
        self.assertEqual(result.returncode, 1)
        self.assertIn("Mismatch between Example.Tests TRX and full case baseline", result.stderr)
