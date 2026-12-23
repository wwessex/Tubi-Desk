import hashlib
import json
from pathlib import Path
import plistlib
import re
import runpy
import shlex
import subprocess
import sys
import tempfile
from textwrap import dedent
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
from zipfile import ZipFile


CLI = Path(__file__).resolve().parents[2] / "scripts" / "post-release-smoke.py"
RELEASES = "https://github.com/wwessex/Tubi-Desk/releases"
EXPECTED_URL = RELEASES + "/tag/v1.5.0"


class PostReleaseSmokeReadmeTests(unittest.TestCase):
    def setUp(self):
        self.readme = (CLI.parents[1] / "README.md").read_text(encoding="utf-8")

    def test_release_checklist_links_to_the_standard_check_and_safari_follow_up(self):
        section = re.search(r"^### Pre-release checklist\n(.*?)(?=^#{1,3} |\Z)", self.readme, re.M | re.S)
        self.assertIsNotNone(section, "README is missing its pre-release checklist")
        checklist = section[1]

        headings = re.findall(r"^#{1,6} +([^\n]+)$", self.readme, re.M)
        links = re.findall(r"\[([^\]\n]+)\]\(([^)\n]+)\)", checklist)
        for label, heading in (
            ("post-release smoke test", "Post-release smoke test"),
            ("two-case Safari guard check", "Controlled Safari background-tab check"),
        ):
            with self.subTest(link=label):
                # These headings use only ASCII letters, spaces and hyphens.
                fragment = "#" + heading.lower().replace(" ", "-")
                self.assertEqual([target for text, target in links if text == label], [fragment])
                matches = [title for title in headings if "#" + title.lower().replace(" ", "-") == fragment]
                self.assertEqual(matches, [heading], f"README must contain one target heading for {label}")

        standard = re.search(r"^After publishing,[^\n]*\[post-release smoke test\]", checklist, re.M)
        follow_up = re.search(
            r"^If Safari fails to select the expected release,[^\n]*\[two-case Safari guard check\][^\n]*`--check-guard`",
            checklist, re.M,
        )
        self.assertIsNotNone(standard, "Checklist must give the standard smoke test as the post-release step")
        self.assertIsNotNone(follow_up, "Checklist must reserve --check-guard for a Safari handoff failure")
        self.assertLess(standard.start(), follow_up.start(), "The Safari follow-up must come after the standard step")

    def test_examples_use_the_same_release_inputs(self):
        section = re.search(r"^### Post-release smoke test\n(.*?)(?=^#{1,3} |\Z)", self.readme, re.M | re.S)
        self.assertIsNotNone(section, "README is missing its post-release smoke test section")

        stable_tag = r"v[0-9]+\.[0-9]+\.[0-9]+"
        linked_tags = re.findall(rf"\]\({re.escape(RELEASES)}/tag/({stable_tag})\)", section[1])
        self.assertEqual(len(linked_tags), 1, "README must link to the tagged release for the older ZIP")
        linked_tag = linked_tags[0]
        linked_version = linked_tag.removeprefix("v")

        examples = {}
        for block in re.findall(r"^```sh\n(.*?)^```$", section[1], re.M | re.S):
            args = shlex.split(block.replace("\\\n", ""))
            script = "scripts/post-release-smoke.py"
            if script not in args:
                continue

            options = args[args.index(script) + 1:-2]
            mode = "preflight" if "--preflight-only" in options else "guest"
            with self.subTest(mode=mode):
                self.assertNotIn(mode, examples, f"README has more than one {mode} example")
                if mode == "guest":
                    self.assertIn("--guest", options)
                    self.assertIn("--share", options)
                self.assertIn("--sha256-file", options, f"README {mode} example must supply a checksum")
                checksum_index = options.index("--sha256-file") + 1
                self.assertLess(checksum_index, len(options), "--sha256-file needs a path")
                checksum = Path(options[checksum_index])
                archive, tag = args[-2:]
                archive_name = Path(archive).name
                self.assertRegex(
                    archive_name,
                    rf"^Tubi-Desk-{re.escape(linked_version)}-macOS-.+\.zip$",
                    f"Older ZIP in the {mode} example does not match the linked GitHub release {linked_tag}",
                )
                self.assertEqual(checksum.name, f"{archive_name}.sha256")
                self.assertRegex(tag, rf"^{stable_tag}$")
                examples[mode] = (archive, str(checksum), tag)

        self.assertEqual(examples.keys(), {"preflight", "guest"})
        self.assertEqual(examples["preflight"], examples["guest"], "README examples use different release inputs")
        _, _, expected_tag = examples["preflight"]
        numeric_version = runpy.run_path(str(CLI.with_name("smoke_guest.py")))["numeric_version"]
        self.assertGreater(
            numeric_version((expected_tag.removeprefix("v"),)),
            numeric_version((linked_version,)),
            f"Expected release tag {expected_tag} must be newer than the older ZIP’s version {linked_version}",
        )

    def test_release_checklist_names_all_workflow_summary_suites(self):
        root = CLI.parents[1]
        workflow_path = root / ".github/workflows/upgrade-smoke-tools.yml"
        workflow = workflow_path.read_text(encoding="utf-8")
        suites = re.findall(
            r'^[ \t]*(?:run:[ \t]+)?bash scripts/run-tests-with-summary\.sh "([^"\n]+)"',
            workflow,
            re.M,
        )
        self.assertEqual(len(set(suites)), 3, "The macOS workflow must report three distinct test suites")

        readme = (root / "README.md").read_text(encoding="utf-8")
        section = re.search(r"^### Pre-release checklist\n(.*?)(?=^#{1,3} |\Z)", readme, re.M | re.S)
        self.assertIsNotNone(section, "README is missing its pre-release checklist")

        items = re.split(r"^- \[[ xX]\] ", section[1], flags=re.M)[1:]
        workflow_link = f"/actions/workflows/{workflow_path.name})"
        ci_item = next((item for item in items if workflow_link in item), None)
        self.assertIsNotNone(ci_item, "The pre-release checklist must link to the macOS workflow")
        for suite in suites:
            with self.subTest(suite=suite):
                self.assertIn(suite, ci_item, f"The pre-release CI checklist item must name {suite}")


class PostReleaseSmokeTests(unittest.TestCase):
    def setUp(self):
        with patch.object(sys, "path", [str(CLI.parent), *sys.path]):
            script = runpy.run_path(str(CLI))
        self.failure = script["SmokeFailure"]
        self.command_failure = script["GuestCommandFailure"]
        self.preflight = script["preflight"]
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.directory = Path(workspace.name)
        self.test = script["PostReleaseSmokeTest"](
            SimpleNamespace(guest="unused", guest_share="/QA", expected_tag="v1.5.0", require_active_tab=False), self.directory
        )
        self.test.guest = Mock(return_value="abc  baseline.zip")
        self.test.stage = Mock()
        self.test.menu = Mock()
        self.test.press = Mock()
        self.test.wait = Mock(return_value="Update Available\nTubi Desk 1.5.0 is available on GitHub.")

    def test_preflight_rejects_same_version_and_sparkle_builds(self):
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
                    self.preflight(path, "v1.5.0", None, {})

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

    def safari_case(self, *, selected=EXPECTED_URL, before=None, after=None, observed=RELEASES):
        initial = dict(selectedURL=RELEASES, expectedReleaseInAnotherTab=False, tabCount=2)
        final = dict(selectedURL=RELEASES, expectedReleaseInAnotherTab=True, matchSource="tabTitle", tabCount=3)
        self.test.safari_snapshot = Mock(side_effect=[{**initial, **(before or {})}, {**final, **(after or {})}])
        self.test.wait_for_browser = Mock(side_effect=[
            ("Safari", RELEASES), ("Safari", observed), ("Safari", selected),
        ])
        self.test.run(Path("baseline.zip"), "abc")

    def test_new_background_tab_requires_exact_web_area_after_selection(self):
        self.safari_case()
        self.test.guest.assert_called_with(self.test.share / "guest-ax-autoplay",
                                           "safari-select-release-tab", EXPECTED_URL, timeout=5)
        self.assertEqual(self.test.report["destination"], "background")
        self.assertEqual(self.test.report["observedURL"], EXPECTED_URL)
        self.assertEqual(self.test.report["checks"]["View on GitHub"], "PASS")

    def test_wrong_selected_url_cannot_pass_even_with_tab_url_evidence(self):
        with self.assertRaisesRegex(self.failure, "Safari tab did not open"):
            self.safari_case(selected=EXPECTED_URL + "-preview", after={"matchSource": "tabURL"})
        self.assertEqual(self.test.report["selectedTabURL"], EXPECTED_URL + "-preview")
        self.assertNotEqual(self.test.report["checks"]["View on GitHub"], "PASS")

    def test_pre_existing_match_blocks_activation(self):
        with self.assertRaisesRegex(self.failure, "existing Safari"):
            self.safari_case(before={"expectedReleaseInAnotherTab": True})
        self.test.press.assert_not_called()

    def test_uncertain_or_wrong_destination_never_selects_a_tab(self):
        for changes in [
            {"before": {"expectedReleaseInAnotherTab": None}}, {"after": {"tabCount": 2}},
            {"after": {"tabCount": 4}}, {"after": {"selectedURL": EXPECTED_URL}},
            {"observed": RELEASES + "/tag/v1.6.0"}, {"after": {"matchSource": None}},
        ]:
            with self.subTest(changes=changes), self.assertRaisesRegex(self.failure, "Observed"):
                self.safari_case(**changes)
            self.assertEqual(self.test.wait_for_browser.call_count, 2)

    def test_strict_mode_rejects_background_tab(self):
        self.test.require_active_tab = True
        with self.assertRaisesRegex(self.failure, "Observed"):
            self.safari_case()
        self.assertEqual(self.test.wait_for_browser.call_count, 2)

    def test_invalid_tab_count_is_not_trusted(self):
        for count in (True, -1, "3", 1.5):
            self.test.guest.return_value = json.dumps({"tabCount": count})
            self.assertIn("error", self.test.safari_snapshot())

    def test_exact_url_must_arrive_before_each_deadline(self):
        for limit in (5, 25):
            for offset in (-0.001, 0, 0.001, 1):
                with self.subTest(limit=limit, offset=offset):
                    self.test.report.clear()
                    clock = SimpleNamespace(now=0.0)

                    def advance(seconds):
                        clock.now += seconds

                    def read(*args, timeout):
                        self.assertEqual(timeout, min(12, limit - clock.now))
                        if clock.now < limit - 1:
                            return f"Safari\n{RELEASES}"
                        advance(1 + offset)
                        return f"Safari\n{EXPECTED_URL}"

                    self.test.guest.side_effect = read
                    with patch("time.monotonic", lambda: clock.now), patch("time.sleep", advance):
                        result = self.test.wait_for_browser(EXPECTED_URL, timeout=limit)
                    if offset < 0:
                        self.assertEqual(result, ("Safari", EXPECTED_URL))
                        self.assertNotIn("lateBrowserPages", self.test.report)
                    else:
                        self.assertEqual(result, ("Safari", RELEASES))
                        late, = self.test.report["lateBrowserPages"]
                        self.assertEqual(late["url"], EXPECTED_URL)
                        self.assertEqual(late["timeoutSeconds"], limit)
                        self.assertAlmostEqual(late["elapsedSeconds"], limit + offset)

    def test_final_sleep_uses_only_remaining_budget(self):
        for limit in (5, 25):
            with self.subTest(limit=limit):
                self.test.guest.reset_mock()
                with patch("time.monotonic", side_effect=[0, 0, limit - 0.125, limit]), patch("time.sleep") as sleep:
                    self.assertEqual(self.test.wait_for_browser(EXPECTED_URL, limit), (None, None))
                sleep.assert_called_once_with(0.125)
                self.test.guest.assert_called_once()

    def test_expired_budget_does_not_issue_a_guest_request(self):
        with patch("time.monotonic", side_effect=[0, 5]):
            self.assertEqual(self.test.wait_for_browser(EXPECTED_URL, 5), (None, None))
        self.test.guest.assert_not_called()

    def test_final_request_timeout_preserves_last_timely_page(self):
        for limit in (5, 25):
            with self.subTest(limit=limit):
                self.test.guest.side_effect = [
                    f"Safari\n{RELEASES}", subprocess.TimeoutExpired("browser-page", 0.125),
                ]
                times = [0, 0, limit - 0.375, limit - 0.125, limit]
                with patch("time.monotonic", side_effect=times), patch("time.sleep"):
                    self.assertEqual(self.test.wait_for_browser(EXPECTED_URL, limit), ("Safari", RELEASES))
                self.assertEqual(self.test.guest.call_args.kwargs["timeout"], 0.125)

    def test_transport_timeout_before_deadline_propagates(self):
        self.test.guest.side_effect = subprocess.TimeoutExpired("browser-page", 12)
        with patch("time.monotonic", side_effect=[0, 0, 12]), self.assertRaises(subprocess.TimeoutExpired):
            self.test.wait_for_browser(EXPECTED_URL)
        self.assertEqual(self.test.guest.call_args.kwargs["timeout"], 12)

    def test_only_transient_browser_errors_are_retried(self):
        self.test.guest.side_effect = [
            self.command_failure(4, "not active"), self.command_failure(6, "page unavailable"),
            self.command_failure(1, "transport failed"),
        ]
        with patch("time.sleep"), self.assertRaisesRegex(self.failure, "transport failed"):
            self.test.wait_for_browser(EXPECTED_URL)
        self.assertEqual(self.test.guest.call_count, 3)

    def test_late_tab_read_cannot_verify_background_release(self):
        before = dict(selectedURL=RELEASES, expectedReleaseInAnotherTab=False, tabCount=2)
        after = dict(selectedURL=RELEASES, expectedReleaseInAnotherTab=True, matchSource="tabTitle", tabCount=3)
        self.test.guest.side_effect = ["", f"Safari\n{EXPECTED_URL}"]
        with patch("time.monotonic", side_effect=[0, 0, 6]), self.assertRaisesRegex(self.failure, "did not open"):
            self.test.verify_background_tab(before, after)
        self.assertNotIn("destination", self.test.report)
        self.assertEqual(self.test.report["lateBrowserPages"][0]["url"], EXPECTED_URL)

    def test_browser_wait_requires_exact_url(self):
        self.test.guest.side_effect = [
            f"Safari\n{EXPECTED_URL}-preview",
            f"Safari\n{EXPECTED_URL}",
        ]
        with patch("time.sleep"):
            self.assertEqual(self.test.wait_for_browser(EXPECTED_URL), ("Safari", EXPECTED_URL))
        self.assertEqual(self.test.guest.call_count, 2)


class PostReleaseSmokeCLITests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix="tubi updater ")
        self.addCleanup(workspace.cleanup)
        self.workspace = Path(workspace.name).resolve()
        self.guest = self.workspace / "guest-stub"
        self.library = self.guest.with_suffix(".library")
        self.archive = self.workspace / "older.zip"
        with ZipFile(self.archive, "w") as contents:
            contents.writestr("Tubi Desk.app/Contents/Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "com.williamwessex.tubidesk",
                "CFBundleShortVersionString": "1.4.0",
                "CFBundleVersion": "19",
            }))

        self.sha256 = hashlib.sha256(self.archive.read_bytes()).hexdigest()

    def run_cli(self, browser_url, *, advance_browser_clock=False, checksum_contents=None,
                safari_diagnostics=None, press_status=0, press_opens_release=False):
        workspace = self.workspace
        checksum_args = []
        if checksum_contents is not None:
            checksum_file = workspace / "older.zip.sha256"
            checksum_file.write_text(checksum_contents(self.sha256), encoding="utf-8")
            checksum_args = ["--sha256-file", str(checksum_file)]

        guest = self.guest
        diagnostics_response = (
            "printf '%s\\n' 'This helper has no Safari diagnostic command.' >&2; exit 2"
            if safari_diagnostics is None
            else f"printf '%s\\n' {shlex.quote(json.dumps(safari_diagnostics))}"
        )
        self.library.write_text("original library\n", encoding="utf-8")
        guest.write_text("#!/bin/sh\n" + dedent(f"""\
            set -eu
            touch "$0.called"
            case "${{1##*/}}" in
                shasum)
                    test -f "$4"
                    printf '%s  %s\\n' '{self.sha256}' "$4" ;;
                bash)
                    test -f "$2"
                    printf '%s\\n' "$3" >> "$0.calls"
                    case "$3" in
                        prepare-update)
                            mv "$0.library" "$0.backup"
                            printf '%s\\n' 'disposable library' > "$0.library" ;;
                        launch) test "$(cat "$0.library")" = 'disposable library' ;;
                        restore)
                            if [ -f "$0.fail-restore" ]; then
                                rm "$0.fail-restore"
                                printf '%s\\n' 'Stub could not restore the guest library.' >&2
                                exit 23
                            fi
                            mv "$0.backup" "$0.library"
                            printf '%s\\n' 'Guest library restored.' ;;
                        *) exit 2 ;;
                    esac ;;
                sw_vers) printf '%s\\n' '26.0' ;;
                open) test "$2" = '{RELEASES}' ;;
                guest-ax-autoplay)
                    case "$2" in
                        browser-page)
                            url='{RELEASES}'
                            if [ -f "$0.clicked" ]; then url='{browser_url}'; fi
                            if [ -f "$0.selected" ]; then url='{EXPECTED_URL}'; fi
                            printf 'Safari\\n%s\\n' "$url" ;;
                        safari-select-release-tab)
                            test "$3" = '{EXPECTED_URL}'
                            test -f "$0.clicked"
                            touch "$0.selected" ;;
                        safari-diagnostics)
                            if [ ! -f "$0.clicked" ]; then
                                echo '{{"selectedURL":"{RELEASES}","expectedReleaseInAnotherTab":false,"tabCount":2}}'
                                exit 0
                            fi
                            test "$3" = '{EXPECTED_URL}'
                            printf '%s\\n' 'safari-diagnostics' >> "$0.calls"
                            {diagnostics_response} ;;
                        menu)
                            test "$4" = 'Check for Updates…'
                            printf 'Menu item enabled 1\\nMenu press 0\\n' ;;
                        dump)
                            printf 'AXStaticText | Update Available\\n'
                            printf 'AXStaticText | Tubi Desk 1.5.0 is available on GitHub.\\n' ;;
                        press)
                            test "$4" = 'AXButton'
                            test "$5" = 'View on GitHub'
                            printf '%s\\n' "$5" >> "$0.calls"
                            if [ '{press_status}' -ne 0 ]; then
                                if [ '{int(press_opens_release)}' -eq 1 ]; then touch "$0.clicked"; fi
                                printf '%s\\n' 'Stub accessibility press failed.' >&2
                                exit '{press_status}'
                            fi
                            touch "$0.clicked" ;;
                        front)
                            if [ -f "$0.clicked" ]; then
                                printf '%s\\n' 'Safari'
                            else
                                printf '%s\\n' 'Tubi Desk'
                            fi ;;
                        point)
                            test "$4" = 'AXButton'
                            test "$5" = 'View on GitHub'
                            printf '%s\\n' '100 200' ;;
                        *) exit 2 ;;
                    esac ;;
                guest-input)
                    test "$2 $3 $4" = 'click 100 200'
                    printf '%s\\n' 'guest click' >> "$0.calls"
                    touch "$0.clicked" ;;
                *) exit 2 ;;
            esac
            """), encoding="utf-8")
        guest.chmod(0o700)

        entry_point = [str(CLI)]
        if advance_browser_clock:
            # Advance only the updater's browser clock in the child process.
            entry_point = ["-c", dedent("""\
                from pathlib import Path
                import runpy
                import sys
                from types import SimpleNamespace

                sys.argv = sys.argv[1:]
                sys.path.insert(0, str(Path(sys.argv[0]).parent))
                script = runpy.run_path(sys.argv[0])
                clock = SimpleNamespace(elapsed=0.0)

                def advance(seconds):
                    clock.elapsed += seconds

                main = script["main"]
                main.__globals__["time"] = SimpleNamespace(monotonic=lambda: clock.elapsed, sleep=advance)
                test_class = script["PostReleaseSmokeTest"]
                run_guest = test_class.guest

                def check_diagnostics_timing(self, *args, **kwargs):
                    if len(args) > 1 and args[1] == "safari-diagnostics" and "viewOnGitHubMethod" in self.report:
                        assert clock.elapsed == 25, f"Diagnostics ran at {clock.elapsed}s."
                    return run_guest(self, *args, **kwargs)

                test_class.guest = check_diagnostics_timing
                exit_status = main()
                assert clock.elapsed == 25, f"Expected the browser deadline to expire, elapsed {clock.elapsed}s."
                raise SystemExit(exit_status)
                """), str(CLI)]

        result = subprocess.run(
            [sys.executable, "-B", *entry_point, "--guest", str(guest), "--share", str(workspace),
             "--guest-share", str(workspace), *checksum_args, str(self.archive), "v1.5.0"],
            capture_output=True, text=True, timeout=45,
        )
        reports = list(workspace.glob("upgrade-smoke-*/report.json"))
        self.assertEqual(len(reports), 1, result.stdout + result.stderr)
        return result, reports[0]

    def run_preflight_only(self, *options, expected_tag="v1.5.0"):
        return subprocess.run(
            [sys.executable, "-B", str(CLI), "--preflight-only", *options, str(self.archive), expected_tag],
            cwd=self.workspace, capture_output=True, text=True, timeout=10,
        )

    def test_preflight_only_reports_build_and_digest_without_guest_options(self):
        result = self.run_preflight_only()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Preflight passed for Tubi Desk 1.4.0 (build 19).", result.stdout)
        self.assertIn(f"SHA-256 {self.sha256}", result.stdout)
        self.assertEqual(result.stderr, "")
        self.assertEqual(list(self.workspace.iterdir()), [self.archive])

    def test_preflight_only_matches_checksum_without_resolving_guest_paths(self):
        checksum_file = self.workspace / "older.zip.sha256"
        checksum_file.write_text(f"{self.sha256}  {self.archive.name}\n", encoding="utf-8")
        result = self.run_preflight_only(
            "--sha256-file", str(checksum_file), "--guest", str(self.guest),
            "--share", str(self.workspace / "unmounted"),
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("SHA-256 matched the supplied checksum file.", result.stdout)

    def test_preflight_only_reports_checksum_mismatch_as_failure(self):
        checksum_file = self.workspace / "older.zip.sha256"
        wrong_sha256 = "0" * 64
        checksum_file.write_text(wrong_sha256 + "\n", encoding="utf-8")
        result = self.run_preflight_only("--sha256-file", str(checksum_file))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn(f"Input ZIP SHA-256 mismatch. Expected {wrong_sha256}, got {self.sha256}.", result.stderr)

    def test_preflight_only_rejects_a_build_with_the_expected_version(self):
        result = self.run_preflight_only(expected_tag="v1.4.0")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn("The test build version 1.4.0 must be older than v1.4.0.", result.stderr)

    def test_preflight_only_json_reports_success_with_and_without_expected_checksum(self):
        checksum_file = self.workspace / "older.zip.sha256"
        checksum_file.write_text(f"{self.sha256}  {self.archive.name}\n", encoding="utf-8")
        for options, checksum_fields in (
            ([], {}),
            (["--sha256-file", str(checksum_file)], {"expectedSHA256": self.sha256}),
        ):
            with self.subTest(options=options):
                result = self.run_preflight_only("--json", *options)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(result.stderr, "")
                self.assertEqual(json.loads(result.stdout), {
                    "expectedTag": "v1.5.0",
                    "testBuild": {"version": "1.4.0", "build": "19", "sha256": self.sha256},
                    **checksum_fields,
                    "checks": {"Test build": "PASS"},
                    "error": None,
                })

    def test_preflight_only_json_reports_checksum_mismatch_with_zip_metadata(self):
        checksum_file = self.workspace / "older.zip.sha256"
        expected = "0" * 64
        checksum_file.write_text(expected + "\n", encoding="utf-8")
        result = self.run_preflight_only("--json", "--sha256-file", str(checksum_file))
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        error = f"Input ZIP SHA-256 mismatch. Expected {expected}, got {self.sha256}."
        self.assertEqual(result.stderr, f"Preflight failed. {error}\n")
        self.assertEqual(json.loads(result.stdout), {
            "expectedTag": "v1.5.0",
            "testBuild": {"version": "1.4.0", "build": "19", "sha256": self.sha256},
            "expectedSHA256": expected,
            "checks": {"Test build": "FAIL"},
            "error": error,
        })

    def test_preflight_only_json_reports_invalid_zip_without_zip_metadata(self):
        self.archive.write_bytes(b"Not a ZIP")
        result = self.run_preflight_only("--json")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual(report["expectedTag"], "v1.5.0")
        self.assertEqual(report["checks"], {"Test build": "FAIL"})
        self.assertIn("Invalid ZIP archive", report["error"])
        self.assertNotIn("testBuild", report)

    def test_json_requires_preflight_only(self):
        result = subprocess.run(
            [sys.executable, "-B", str(CLI), "--json", str(self.archive), "v1.5.0"],
            cwd=self.workspace, capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("--json requires --preflight-only.", result.stderr)

    def test_guest_run_requires_guest_and_share(self):
        result = subprocess.run(
            [sys.executable, "-B", str(CLI), str(self.archive), "v1.5.0"],
            cwd=self.workspace, capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("--guest and --share are required for the guest smoke test.", result.stderr)

    def test_success_reports_exact_release_url_and_restores_library(self):
        result, report_path = self.run_cli(EXPECTED_URL)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["expectedURL"], EXPECTED_URL)
        self.assertEqual(report["observedURL"], EXPECTED_URL)
        self.assertEqual(report["viewOnGitHubMethod"], "accessibility press")
        self.assertNotIn("safariDiagnostics", report)
        self.assertEqual(report["destination"], "foreground")
        self.assertEqual(report["checks"], {
            "Test build": "PASS",
            "Update Available": "PASS",
            "View on GitHub": "PASS",
            "Guest library restoration": "PASS",
        })
        self.assertIsNone(report["error"])
        self.assertIsNone(report["restore_error"])
        self.assertEqual(
            self.guest.with_suffix(".calls").read_text(encoding="utf-8").splitlines(),
            ["prepare-update", "launch", "View on GitHub", "restore"],
        )
        self.assertEqual(self.library.read_text(encoding="utf-8"), "original library\n")
        self.assertFalse(self.guest.with_suffix(".backup").exists())

    def test_rejected_accessibility_press_clicks_the_button_and_verifies_the_release(self):
        result, report_path = self.run_cli(EXPECTED_URL, press_status=7)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["viewOnGitHubMethod"], "guest click")
        self.assertEqual(report["observedURL"], EXPECTED_URL)
        self.assertEqual(report["checks"]["View on GitHub"], "PASS")
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertEqual(
            self.guest.with_suffix(".calls").read_text(encoding="utf-8").splitlines(),
            ["prepare-update", "launch", "View on GitHub", "guest click", "restore"],
        )

    def test_accessibility_error_after_navigation_verifies_the_release_without_a_second_click(self):
        result, report_path = self.run_cli(EXPECTED_URL, press_status=7, press_opens_release=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["viewOnGitHubMethod"], "accessibility press")
        self.assertEqual(report["observedURL"], EXPECTED_URL)
        self.assertEqual(report["checks"]["View on GitHub"], "PASS")
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertEqual(
            self.guest.with_suffix(".calls").read_text(encoding="utf-8").splitlines(),
            ["prepare-update", "launch", "View on GitHub", "restore"],
        )

    def test_unavailable_accessibility_control_fails_without_clicking(self):
        result, report_path = self.run_cli(EXPECTED_URL, press_status=6)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["error"], "Guest command failed (6). Stub accessibility press failed.")
        self.assertEqual(report["checks"]["View on GitHub"], "FAIL")
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertEqual(
            self.guest.with_suffix(".calls").read_text(encoding="utf-8").splitlines(),
            ["prepare-update", "launch", "View on GitHub", "restore"],
        )

    def test_matching_checksum_allows_guest_checks(self):
        result, report_path = self.run_cli(
            EXPECTED_URL, checksum_contents=lambda digest: f"{digest.upper()}  published release.zip\n"
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["expectedSHA256"], report["testBuild"]["sha256"])
        self.assertEqual(report["observedURL"], EXPECTED_URL)
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertTrue(self.guest.with_suffix(".called").exists())

    def test_mismatched_checksum_stops_before_guest_access(self):
        expected = "0" * 64
        result, report_path = self.run_cli(
            EXPECTED_URL, checksum_contents=lambda _: expected + "\n"
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("Input ZIP SHA-256 mismatch", result.stdout)

        report = json.loads(report_path.read_text(encoding="utf-8"))
        actual = report["testBuild"]["sha256"]
        self.assertEqual(report["expectedSHA256"], expected)
        self.assertEqual(report["error"], f"Input ZIP SHA-256 mismatch. Expected {expected}, got {actual}.")
        self.assertEqual(report["checks"], {
            "Test build": "FAIL",
            "Update Available": "NOT RUN",
            "View on GitHub": "NOT RUN",
            "Guest library restoration": "NOT RUN",
        })
        self.assertFalse(self.guest.with_suffix(".called").exists())
        self.assertEqual(self.library.read_text(encoding="utf-8"), "original library\n")
        self.assertFalse(self.guest.with_suffix(".backup").exists())

    def test_multiple_checksums_stop_before_guest_access(self):
        result, report_path = self.run_cli(
            EXPECTED_URL, checksum_contents=lambda digest: f"{digest}  older.zip\n{digest}  other.zip\n"
        )
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)

        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["error"], "The SHA-256 file must contain exactly one SHA-256 checksum.")
        self.assertFalse(self.guest.with_suffix(".called").exists())

    def test_wrong_release_url_reports_failure_and_restores_library(self):
        wrong_url = RELEASES + "/tag/v1.6.0"
        diagnostics = {"selectedURL": wrong_url, "expectedReleaseInAnotherTab": False}
        result, report_path = self.run_cli(wrong_url, advance_browser_clock=True, safari_diagnostics=diagnostics)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertEqual(result.stderr, "")
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["expectedTag"], "v1.5.0")
        self.assertEqual(report["expectedURL"], EXPECTED_URL)
        self.assertEqual(report["observedURL"], wrong_url)
        self.assertEqual(report["browserWaitSeconds"], 25)
        self.assertEqual(report["browser"], "Safari")
        self.assertEqual(report["safariDiagnostics"], diagnostics)
        self.assertEqual(report["checks"], {
            "Test build": "PASS",
            "Update Available": "PASS",
            "View on GitHub": "FAIL",
            "Guest library restoration": "PASS",
        })
        self.assertEqual(report["error"], f"Expected {EXPECTED_URL} in the guest browser. Observed {wrong_url}.")
        self.assertIsNone(report["restore_error"])
        self.assertEqual(
            self.guest.with_suffix(".calls").read_text(encoding="utf-8").splitlines(),
            ["prepare-update", "launch", "View on GitHub", "safari-diagnostics", "restore"],
        )
        self.assertEqual(self.library.read_text(encoding="utf-8"), "original library\n")
        self.assertFalse(self.guest.with_suffix(".backup").exists())

    def test_background_tab_verified_in_cli_and_library_restored(self):
        diagnostics = dict(selectedURL=RELEASES, expectedReleaseInAnotherTab=True,
                           matchSource="tabTitle", tabCount=3)
        result, path = self.run_cli(RELEASES, advance_browser_clock=True, safari_diagnostics=diagnostics)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        report = json.loads(path.read_text())
        self.assertEqual(report["destination"], "background")
        self.assertEqual(report["safariDiagnostics"]["selectedURL"], RELEASES)
        self.assertEqual(report["selectedTabURL"], EXPECTED_URL)
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertEqual(self.library.read_text(), "original library\n")

    def test_background_tab_without_count_cannot_pass(self):
        diagnostics = {
            "selectedURL": RELEASES,
            "expectedReleaseInAnotherTab": True,
            "matchSource": "tabTitle",
        }
        result, report_path = self.run_cli(RELEASES, advance_browser_clock=True, safari_diagnostics=diagnostics)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("Safari reported a possible release tab.", result.stdout)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["safariDiagnostics"], diagnostics)
        self.assertEqual(report["observedURL"], RELEASES)
        self.assertEqual(report["checks"]["View on GitHub"], "FAIL")
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")

    def test_release_selected_after_timeout_does_not_change_the_result(self):
        diagnostics = {"selectedURL": EXPECTED_URL, "expectedReleaseInAnotherTab": False}
        result, report_path = self.run_cli(RELEASES, advance_browser_clock=True, safari_diagnostics=diagnostics)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["observedURL"], RELEASES)
        self.assertEqual(report["safariDiagnostics"], diagnostics)
        self.assertEqual(report["checks"]["View on GitHub"], "FAIL")

    def test_unavailable_safari_diagnostics_preserve_the_original_error_and_restoration(self):
        result, report_path = self.run_cli(RELEASES, advance_browser_clock=True)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("Safari diagnostics unavailable.", result.stdout)
        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertEqual(report["error"], f"Expected {EXPECTED_URL} in the guest browser. Observed {RELEASES}.")
        self.assertEqual(report["safariDiagnostics"], {
            "selectedURL": None,
            "expectedReleaseInAnotherTab": None,
            "error": "Guest command failed (2). This helper has no Safari diagnostic command.",
        })
        self.assertEqual(report["checks"]["Guest library restoration"], "PASS")
        self.assertEqual(self.library.read_text(encoding="utf-8"), "original library\n")

    def test_failed_library_restoration_reports_error_and_recovery_command(self):
        self.guest.with_suffix(".fail-restore").touch()
        result, report_path = self.run_cli(EXPECTED_URL)
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)

        report = json.loads(report_path.read_text(encoding="utf-8"))
        self.assertIsNone(report["error"])
        self.assertEqual(report["observedURL"], EXPECTED_URL)
        self.assertEqual(report["restore_error"], "Guest command failed (23). Stub could not restore the guest library.")
        self.assertEqual(report["checks"], {
            "Test build": "PASS",
            "Update Available": "PASS",
            "View on GitHub": "PASS",
            "Guest library restoration": "FAIL",
        })

        prefix = "Retry restoration with "
        recovery_lines = [line[len(prefix):] for line in result.stdout.splitlines() if line.startswith(prefix)]
        self.assertEqual(len(recovery_lines), 1, result.stdout)
        recovery_command = shlex.split(recovery_lines[0])
        self.assertEqual(recovery_command, [
            str(self.guest), "/bin/bash", str(report_path.with_name("upgrade-smoke-guest.sh")),
            "restore", str(self.workspace), report_path.parent.name,
        ])

        backup = self.guest.with_suffix(".backup")
        self.assertEqual(self.library.read_text(encoding="utf-8"), "disposable library\n")
        self.assertEqual(backup.read_text(encoding="utf-8"), "original library\n")
        retry = subprocess.run(recovery_command, capture_output=True, text=True, timeout=10)
        self.assertEqual(retry.returncode, 0, retry.stdout + retry.stderr)
        self.assertEqual(self.library.read_text(encoding="utf-8"), "original library\n")
        self.assertFalse(backup.exists())


if __name__ == "__main__":
    unittest.main()
