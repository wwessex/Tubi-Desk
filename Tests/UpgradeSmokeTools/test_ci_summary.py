import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


RUNNER = Path(__file__).resolve().parents[2] / "scripts" / "run-tests-with-summary.sh"


class CISummaryTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix="tubi ci summary ")
        self.addCleanup(workspace.cleanup)
        self.summary = Path(workspace.name) / "summary.md"

    def run_summary(self, heading, *, stdout="", stderr="", exit_code=0):
        fixture = """
import sys
sys.stdout.write(sys.argv[1])
sys.stderr.write(sys.argv[2])
sys.exit(int(sys.argv[3]))
"""
        return subprocess.run(
            ["bash", str(RUNNER), heading, sys.executable, "-c", fixture,
             stdout, stderr, str(exit_code)],
            env={**os.environ, "GITHUB_STEP_SUMMARY": str(self.summary)},
            capture_output=True, encoding="utf-8", timeout=10,
        )

    def test_reports_python_unittest_count_and_runtime(self):
        output = (
            "test_archive ... ok\n\n"
            "----------------------------------------------------------------------\n"
            "Ran 13 tests in 5.150s\n\nOK\n"
        )
        result = self.run_summary("Release ZIP verification", stderr=output)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, output)
        self.assertEqual(
            self.summary.read_text(encoding="utf-8"),
            "### Release ZIP verification\n\nRan 13 tests in 5.150s\n\n",
        )

    def test_appends_swift_test_count_and_runtime_after_build(self):
        previous_summary = "### Offline smoke tests\n\nRan 49 tests in 5.332s\n\n"
        self.summary.write_text(previous_summary, encoding="utf-8")
        build_output = "Build complete! (48.60s)\n"
        test_output = (
            "✔ Test fullScreenIconLeavesHoverToTheLabelledButton() passed after 1.572 seconds.\n"
            "✔ Test run with 9 tests in 1 suite passed after 3.544 seconds.\n"
        )
        result = self.run_summary("Player presentation tests", stdout=build_output + test_output)

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, build_output + test_output)
        self.assertEqual(
            self.summary.read_text(encoding="utf-8"),
            previous_summary + "### Player presentation tests\n\n"
            "Test run with 9 tests in 1 suite passed after 3.544 seconds.\n\n",
        )

    def test_preserves_failed_test_exit_codes_and_summary_lines(self):
        swift_summary = "Test run with 9 tests in 1 suite failed after 1.234 seconds with 1 issue."
        cases = (
            ("Offline smoke tests", "Ran 1 test in 0.010s\n\nFAILED (failures=1)\n",
             "Ran 1 test in 0.010s", 1),
            ("Player presentation tests", f"✘ {swift_summary}\n", swift_summary, 23),
        )
        for heading, output, summary_line, exit_code in cases:
            with self.subTest(heading=heading):
                self.summary.write_text("", encoding="utf-8")
                result = self.run_summary(heading, stderr=output, exit_code=exit_code)

                self.assertEqual(result.returncode, exit_code, result.stderr)
                self.assertEqual(result.stdout, output)
                self.assertEqual(
                    self.summary.read_text(encoding="utf-8"),
                    f"### {heading}\n\n{summary_line}\n\n",
                )

    def test_reports_unavailable_count_and_runtime_when_compilation_fails(self):
        error = "error: could not compile the test module\n"
        result = self.run_summary("Player presentation tests", stderr=error, exit_code=65)

        self.assertEqual(result.returncode, 65, result.stderr)
        self.assertEqual(result.stdout, error)
        self.assertEqual(
            self.summary.read_text(encoding="utf-8"),
            "### Player presentation tests\n\n"
            "Test count and runtime unavailable. See the test step log.\n\n",
        )
