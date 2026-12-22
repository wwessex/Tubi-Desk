#!/usr/bin/env python3
"""Check the packaged Watchlist filters and pinned views in an isolated macOS guest."""

import argparse
import gzip
import hashlib
import json
import platform
import re
import shlex
import shutil
import subprocess
import tempfile
from pathlib import Path

from smoke_guest import GuestSmokeTest, film_row_titles, package_version, require


SCRIPTS = Path(__file__).resolve().parent
HELPERS = SCRIPTS / "upgrade-smoke-helpers"
VIEW_NAME = "QA 1990s at 7 or Higher"
UNAVAILABLE = "Titles with unavailable IMDb scores are hidden."
CHECKS = (
    "Verified candidate ZIP",
    "Synthetic Watchlist fixture",
    "1990s with no score minimum",
    "1990s at 7/10 including the exact threshold",
    "1990s at 8/10 with no matches",
    "2020s at 7/10 without an unavailable-score warning",
    "Unavailable score restored after clearing the minimum",
    "Saved and pinned both filters",
    "Pinned view reapplies both settings",
    "Pinned view, settings and results after app restart",
    "Unchanged film records",
    "Guest library restoration",
)


def write_fixture(report_dir):
    fixture = HELPERS / "watchlist-fixture.json"
    shutil.copyfile(fixture, report_dir / fixture.name)
    films = json.loads(fixture.read_text(encoding="utf-8"))
    rows = ["tconst\taverageRating\tnumVotes"]
    rows.extend(f"{film['imdbID']}\t{film['score']}\t100" for film in films if film["score"] is not None)
    data = ("\n".join(rows) + "\n").encode("utf-8")
    (report_dir / "IMDb-title-ratings.dataset").write_bytes(gzip.compress(data, mtime=0))

    sources = SCRIPTS.parent / "Sources" / "TubiDesk"
    # LibraryStore opens the full SwiftData schema even when the fixture only saves films.
    swift_sources = sorted((sources / "Library").glob("*.swift"))
    swift_sources.extend(sources / path for path in (
        "Site/TubiSite.swift", "Site/TubiTitleDetails.swift", "Site/TubiSeriesCatalogue.swift",
        "Ratings/FilmRatings.swift", "Ratings/IMDbRatings.swift", "Ratings/TMDBRatings.swift",
    ))
    subprocess.run(
        ["xcrun", "swiftc", "-target", f"{platform.machine()}-apple-macosx15.0", "-O",
         str(HELPERS / "WatchlistFixture.swift"), *map(str, swift_sources),
         "-o", str(report_dir / "seed-watchlist")],
        check=True, timeout=120,
    )
    return films


def sha256(archive):
    digest = hashlib.sha256()
    with archive.open("rb") as data:
        for block in iter(lambda: data.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


class WatchlistSmokeTest(GuestSmokeTest):
    def __init__(self, args, report_dir):
        super().__init__(args, report_dir)
        self.checks = dict.fromkeys(CHECKS, "NOT RUN")
        self.report = {"checks": self.checks}
        self.checkpoint = CHECKS[0]
        self.restore_needed = False
        self.menu_open = False

    def passed(self):
        self.checks[self.checkpoint] = "PASS"
        print(f"PASS    {self.checkpoint}", flush=True)

    def open_control(self, label):
        control = re.compile(rf"^\s*(AXMenuButton|AXPopUpButton|AXButton) \| {re.escape(label)}(?: \| .*)?$", re.M)
        tree = self.wait(control.search, f"{label} control")
        self.menu_open = True
        self.click(control.search(tree)[1], label)

    def select(self, label, item):
        self.open_control(label)
        self.has(f"AXMenuItem | {item}")
        self.press("AXMenuItem", item)
        self.wait(lambda tree: f"AXMenuItem | {item}" not in tree, f"{label} menu to close")
        self.menu_open = False

    def expect_rows(self, evidence, titles, decade, minimum, *, warning=False):
        def matches(tree):
            rows = film_row_titles(tree)
            return (
                sorted(rows) == sorted(titles)
                and f"AXPopUpButton | Release Decade | {decade}" in tree
                and f"AXPopUpButton | Minimum IMDb Score | {minimum}" in tree
                and "Checking IMDb scores…" not in tree
                and (UNAVAILABLE in tree) == warning
                and ("No Matching Titles" in tree) == (not titles)
            )
        tree = self.wait(matches, f"{decade}, {minimum}: {', '.join(sorted(titles)) or 'no matches'}")
        (self.report_dir / f"{evidence}.txt").write_text(tree + "\n", encoding="utf-8")
        self.passed()

    def film_records(self):
        return self.query("""
            SELECT ZID AS id, ZNAME AS name, ZRELEASEYEAR AS year, ZIMDBID AS imdbID,
                   ZDATEADDED AS added, ZURL AS url, ZKINDVALUE AS kind,
                   ZISFAVOURITE AS favourite, ZWATCHED AS watched
            FROM ZSAVEDTITLE ORDER BY ZNAME
        """)

    def saved_view(self):
        records = self.query("""
            SELECT hex(ZID) AS id, ZNAME AS name, ZPINNED AS pinned,
                   ZRELEASEDECADE AS decade, ZMINIMUMIMDBSCORE AS score
            FROM ZSAVEDWATCHLISTVIEW
        """)
        require(len(records) == 1, "Expected exactly one saved Watchlist view.")
        return records[0]

    def save_and_pin(self):
        self.select("Saved Views", "Save Current View…")
        self.has("AXTextField | View Name")
        self.ax("set", "AXTextField", "View Name", VIEW_NAME)
        self.press("AXButton", "Save")
        self.wait(lambda tree: "AXTextField | View Name" not in tree, "save sheet dismissal")

        self.open_control("Saved Views")
        self.has("AXMenuItem | Pin to Sidebar")
        self.ax("press-submenu-item", "Pin to Sidebar", VIEW_NAME)
        self.has(f"AXButton | {VIEW_NAME}")
        self.menu_open = False

        view = self.saved_view()
        require(view["id"] and view == dict(id=view["id"], name=VIEW_NAME, pinned=1, decade=1990, score=7),
                "The saved view did not store its pin, decade and score.")
        self.report["savedView"] = view
        self.passed()
        return view

    def run(self, archive, expected_sha):
        staged = self.report_dir / "baseline.zip"
        shutil.copyfile(archive, staged)
        version, build = package_version(staged)
        actual_sha = sha256(staged)
        self.report["candidate"] = {"version": version, "build": build, "sha256": actual_sha}
        require(actual_sha == expected_sha, "The ZIP SHA-256 does not match the verified candidate.")
        remote = self.share / self.report_dir.name / staged.name
        require(self.guest("/usr/bin/shasum", "-a", "256", remote).split()[:1] == [actual_sha],
                "The guest ZIP SHA-256 does not match the staged candidate.")
        for helper in ("guest-ax-autoplay", "guest-input"):
            host_sha = sha256(self.report_dir.parent / helper)
            guest_sha = self.guest("/usr/bin/shasum", "-a", "256", self.share / helper).split()[:1]
            require(guest_sha == [host_sha], f"The guest sees an older {helper}. Remount the updated QA share.")
        self.report["guestOS"] = self.guest("/usr/bin/sw_vers")
        shutil.copyfile(SCRIPTS / self.remote_script.name, self.report_dir / self.remote_script.name)
        self.report["libraryBefore"] = self.guest(*self.stage_command("fingerprint-library"))
        self.restore_needed = True
        self.stage("prepare-update")
        self.passed()

        self.checkpoint = CHECKS[1]
        films = write_fixture(self.report_dir)
        self.report["fixture"] = films
        self.stage("seed-watchlist")
        running = self.stage("launch")
        require(f"Tubi Desk {version} (build {build})" in running, "The guest did not open the expected build.")
        first_pid = re.search(r"^App process (\d+)$", running, re.M)
        require(first_pid, "The installed app process could not be identified.")
        self.report["firstPID"] = int(first_pid[1])
        self.menu("Watchlist")
        self.sidebar()
        records = self.film_records()
        expected_films = sorted(films, key=lambda film: film["name"])
        require(
            [{key: row[key] for key in ("name", "year", "imdbID")} for row in records]
            == [{key: film[key] for key in ("name", "year", "imdbID")} for film in expected_films],
            "The app did not load the five fixture titles with their original metadata.",
        )
        all_titles = {film["name"] for film in films}
        nineties = all_titles - {"QA Other Decade"}
        matching = {"QA Above Threshold", "QA Exact Threshold"}
        self.expect_rows("unfiltered", all_titles, "All Decades", "No Minimum")

        self.checkpoint = CHECKS[2]
        self.select("Release Decade", "1990s")
        self.expect_rows("decade-only", nineties, "1990s", "No Minimum")

        self.checkpoint = CHECKS[3]
        self.select("Minimum IMDb Score", "7/10")
        self.expect_rows("combined", matching, "1990s", "7/10", warning=True)

        self.checkpoint = CHECKS[4]
        self.select("Minimum IMDb Score", "8/10")
        self.expect_rows("no-matches", set(), "1990s", "8/10", warning=True)

        self.checkpoint = CHECKS[5]
        self.select("Minimum IMDb Score", "7/10")
        self.select("Release Decade", "2020s")
        self.expect_rows("other-decade", {"QA Other Decade"}, "2020s", "7/10")

        self.checkpoint = CHECKS[6]
        self.select("Release Decade", "1990s")
        self.select("Minimum IMDb Score", "No Minimum")
        self.expect_rows("cleared-score", nineties, "1990s", "No Minimum")

        self.checkpoint = CHECKS[7]
        self.select("Minimum IMDb Score", "7/10")
        saved = self.save_and_pin()

        self.checkpoint = CHECKS[8]
        self.select("Release Decade", "2020s")
        self.select("Minimum IMDb Score", "No Minimum")
        self.click("AXButton", VIEW_NAME)
        self.expect_rows("pinned-view", matching, "1990s", "7/10", warning=True)

        self.checkpoint = CHECKS[9]
        self.select("Release Decade", "2020s")
        restarted = self.stage("relaunch")
        new_pid = re.search(r"^App process (\d+)$", restarted, re.M)
        require(new_pid and new_pid[1] != first_pid[1], "Tubi Desk did not start a fresh app process.")
        self.report["restartPID"] = int(new_pid[1])
        self.menu("Watchlist")
        self.sidebar()
        self.has(f"AXButton | {VIEW_NAME}")
        require(self.saved_view() == saved, "The saved view identity, filters or pin changed after restart.")
        self.click("AXButton", VIEW_NAME)
        self.expect_rows("pinned-view-relaunch", matching, "1990s", "7/10", warning=True)

        self.checkpoint = CHECKS[10]
        require(self.film_records() == records, "Filtering or pinning changed the Watchlist film records.")
        self.passed()

    def restore(self):
        self.checkpoint = CHECKS[-1]
        if self.menu_open:
            # A tracking menu can defer the normal quit request after a failed UI step.
            self.guest(self.share / "guest-input", "escape", check=False)
            self.guest(self.share / "guest-input", "escape", check=False)
        if self.stage("restore"):
            self.report["libraryAfter"] = self.guest(*self.stage_command("fingerprint-library"))
            require(self.report["libraryAfter"] == self.report["libraryBefore"], "The guest’s original library fingerprint changed.")
            self.passed()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--guest", required=True, type=Path, help="Executable transport into the signed-in guest")
    parser.add_argument("--share", required=True, type=Path, help="Host directory mounted read-only in the guest")
    parser.add_argument("--guest-share", default="/Volumes/My Shared Files/QA", help="Mount path inside the guest")
    parser.add_argument("--sha256", required=True, help="SHA-256 from verification of the candidate ZIP")
    parser.add_argument("candidate_zip", type=Path)
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-fA-F]{64}", args.sha256):
        parser.error("--sha256 must be a 64-digit hexadecimal checksum.")

    args.guest = args.guest.resolve(strict=True)
    report_dir = Path(tempfile.mkdtemp(prefix="upgrade-smoke-", dir=args.share))
    test = WatchlistSmokeTest(args, report_dir)
    error = restore_error = None
    print(f"Report directory {report_dir}", flush=True)
    try:
        test.run(args.candidate_zip, args.sha256.lower())
    except (RuntimeError, OSError, subprocess.SubprocessError, ValueError, KeyboardInterrupt) as failure:
        error = str(failure) or "Interrupted"
        test.checks[test.checkpoint] = "FAIL"
        print(f"FAIL    {test.checkpoint}: {error}", flush=True)
    finally:
        if test.restore_needed:
            try:
                test.restore()
            except (RuntimeError, OSError, subprocess.SubprocessError, KeyboardInterrupt) as failure:
                restore_error = str(failure) or "Interrupted"
                test.checks[CHECKS[-1]] = "FAIL"
                print(f"FAIL    {CHECKS[-1]}: {restore_error}", flush=True)
                print(f"Retry restoration with {shlex.join(map(str, (test.transport, *test.stage_command('restore'))))}")

    test.report.update(error=error, restore_error=restore_error)
    (report_dir / "report.json").write_text(json.dumps(test.report, indent=2) + "\n", encoding="utf-8")
    return 0 if all(result == "PASS" for result in test.checks.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
