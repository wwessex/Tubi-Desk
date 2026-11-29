#!/usr/bin/env python3
"""Exercise an in-place upgrade between two packaged Tubi Desk builds in a macOS guest."""

import argparse
import json
import plistlib
import re
import shlex
import shutil
import subprocess
import tempfile
import time
import zlib
from pathlib import Path, PurePosixPath
from urllib.parse import urlsplit
from xml.parsers.expat import ExpatError
from zipfile import BadZipFile, ZipFile


BUNDLE = "com.williamwessex.tubidesk"
COLLECTION = "Upgrade Film Night"
FILMS = (
    ("Black Friday", "https://tubitv.com/en-gb/movies/100048003/black-friday"),
    ("Mama", "https://tubitv.com/movies/585218/mama"),
)
CHECKS = (
    "Baseline fixture", "Saved titles", "Favourites", "Collections",
    "Watched status on upgrade", "Watched status after relaunch", "Guest library restoration",
)


class SmokeFailure(RuntimeError):
    pass


def require(condition, message):
    if not condition:
        raise SmokeFailure(message)


def package_version(archive):
    try:
        with ZipFile(archive) as bundle:
            require(bundle.testzip() is None, f"Archive integrity check failed for {archive}.")
            plist_data = bundle.read("Tubi Desk.app/Contents/Info.plist")
    except (BadZipFile, zlib.error) as error:
        raise SmokeFailure(f"Invalid ZIP archive {archive}. {error}") from error
    except KeyError as error:
        raise SmokeFailure(f"Missing Tubi Desk Info.plist in {archive}.") from error

    try:
        plist = plistlib.loads(plist_data)
    except (ValueError, ExpatError) as error:
        raise SmokeFailure(f"Invalid Info.plist in {archive}.") from error

    require(isinstance(plist, dict), f"Invalid Info.plist in {archive}. Expected a dictionary.")
    require(plist.get("CFBundleIdentifier") == BUNDLE, f"Unexpected bundle identifier in {archive}.")
    versions = []
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        value = plist.get(key)
        require(isinstance(value, str) and re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", value),
                f"Invalid {key} in {archive}. Expected dot-separated numbers.")
        versions.append(value)
    return tuple(versions)


def numeric_version(version):
    return tuple(tuple(map(int, component.split("."))) for component in version)


class SmokeTest:
    def __init__(self, args, report_dir):
        self.transport = str(args.guest)
        self.share = PurePosixPath(args.guest_share)
        self.remote_script = self.share / report_dir.name / "upgrade-smoke-guest.sh"
        self.report_dir = report_dir
        self.films = args.film or FILMS
        self.titles = {title for title, _ in self.films}
        self.first, self.second = (title for title, _ in self.films)
        self.results = dict.fromkeys(CHECKS, "NOT RUN")
        self.checkpoint = CHECKS[0]
        self.favourites_label = None

    def guest(self, *args, check=True, timeout=12):
        process = subprocess.run(
            [self.transport, *map(str, args)], capture_output=True, text=True, timeout=timeout
        )
        if check and process.returncode:
            details = (process.stderr or process.stdout).strip()
            raise SmokeFailure(f"Guest command failed ({process.returncode}). {details}")
        return process.stdout.rstrip("\n")

    def stage_command(self, action):
        return ("/bin/bash", self.remote_script, action, self.share, self.report_dir.name)

    def stage(self, action):
        output = self.guest(*self.stage_command(action), timeout=75)
        if output:
            print(output, flush=True)
        return output

    def ax(self, action, *args, check=True):
        return self.guest(self.share / "guest-ax-autoplay", action, BUNDLE, *args, check=check)

    def wait(self, condition, description, timeout=18):
        until = time.monotonic() + timeout
        while time.monotonic() < until:
            tree = self.ax("dump")
            if condition(tree):
                return tree
            time.sleep(0.25)
        (self.report_dir / "last-window.txt").write_text(tree + "\n", encoding="utf-8")
        raise SmokeFailure(f"Timed out waiting for {description} in the guest.")

    def has(self, label):
        return self.wait(lambda tree: label in tree, label)

    def press(self, role, label):
        self.ax("press", role, label)

    def click(self, role, label):
        require(self.guest(self.share / "guest-ax-autoplay", "front") == "Tubi Desk",
                f"Tubi Desk lost focus in the guest before clicking {label}.")
        x, y = map(int, self.ax("point", role, label).split())
        require(x > 0 and y > 0, f"{label} is outside the guest display.")
        self.guest(self.share / "guest-input", "click", x, y)

    def menu(self, label):
        result = self.ax("menu", label)
        require("Menu item enabled 1" in result and "Menu press 0" in result,
                f"Could not select {label} from the guest app menu.")

    def sidebar(self):
        tree = self.ax("dump")
        if "AXOutline | Sidebar" not in tree:
            label = "Show Sidebar" if "AXButton | Show Sidebar" in tree else "Hide Sidebar"
            self.press("AXButton", label)
            self.has("AXOutline | Sidebar")

    def rows(self, titles):
        def match(tree):
            names = re.findall(r"^\s*AXButton \| (.+?), Film(?:, \d{4})?$", tree, re.M)
            return sorted(names) == sorted(titles)

        return self.wait(match, f"exactly these film rows: {', '.join(sorted(titles)) or 'none'}")

    @staticmethod
    def label(tree, role, pattern):
        labels = [line.strip().split(" | ", 1)[1] for line in tree.splitlines()
                  if line.strip().startswith(role + " | ")]
        matches = [label for label in labels if re.fullmatch(pattern, label)]
        require(len(matches) == 1, f"Expected one {role} matching {pattern}. Found {matches}.")
        return matches[0]

    def query(self, sql):
        path = f'Library/Containers/{BUNDLE}/Data/Library/Application Support/TubiDesk/Library.store'
        command = f'/usr/bin/sqlite3 -readonly -json "$HOME"/{shlex.quote(path)} {shlex.quote(sql)}'
        output = self.guest("/bin/zsh", "-c", command)
        return json.loads(output) if output else []

    def collection_memberships(self):
        # SwiftData can renumber entities when the schema gains a model.
        entities = {row["name"]: row["number"] for row in self.query("""
            SELECT Z_NAME AS name, Z_ENT AS number FROM Z_PRIMARYKEY
            WHERE Z_NAME IN ('SavedTitle', 'TitleCollection')
        """)}
        title = entities.get("SavedTitle")
        collection = entities.get("TitleCollection")
        require(all(type(number) is int and number > 0 for number in (title, collection)),
                "The library is missing the title or collection entity number.")
        return self.query(f"""
            SELECT t.ZID AS title, hex(c.ZID) AS collection
            FROM Z_{title}COLLECTIONS m
            JOIN ZSAVEDTITLE t ON t.Z_PK = m.Z_{title}TITLES
            JOIN ZTITLECOLLECTION c ON c.Z_PK = m.Z_{collection}COLLECTIONS
            ORDER BY t.ZID, c.ZID
        """)

    def records(self):
        return {
            "titles": self.query("""
                SELECT ZID AS id, ZNAME AS title, ZURL AS url, ZKINDVALUE AS kind,
                       ZDATEADDED AS added, ZRELEASEYEAR AS year, ZIMDBID AS imdb
                FROM ZSAVEDTITLE ORDER BY ZNAME
            """),
            "favourites": self.query("SELECT ZID AS id FROM ZSAVEDTITLE WHERE ZISFAVOURITE ORDER BY ZID"),
            "collections": self.query("SELECT hex(ZID) AS id, ZNAME AS name FROM ZTITLECOLLECTION ORDER BY ZNAME"),
            "memberships": self.collection_memberships(),
        }

    def status_snapshot(self):
        columns = self.query("PRAGMA table_info(ZSAVEDTITLE)")
        if "ZWATCHED" not in {column["name"] for column in columns}:
            return None
        return {row["title"]: row["watched"] for row in self.query(
            "SELECT ZNAME AS title, coalesce(ZWATCHED, 0) AS watched FROM ZSAVEDTITLE"
        )}

    def watched_label(self, tree, title):
        return self.label(tree, "AXCheckBox", rf"Watched status for {re.escape(title)}(?: \(\d{{4}}\))?")

    def add_to_collection(self, title):
        self.menu("Watchlist")
        tree = self.rows(self.titles)
        actions = self.label(tree, "AXMenuButton", rf"Actions for {re.escape(title)}(?: \(\d{{4}}\))?")
        item = f"AXMenuItem | {COLLECTION}"
        # SwiftUI's row menu can take a moment to accept another click after dismissal.
        for _ in range(3):
            self.click("AXMenuButton", actions)
            try:
                self.wait(lambda tree: item in tree, f"the collection menu for {title}", timeout=2)
                break
            except SmokeFailure:
                continue
        else:
            raise SmokeFailure(f"Could not open the collection menu for {title}.")
        self.press("AXMenuItem", COLLECTION)
        self.wait(lambda tree: item not in tree, f"the collection menu to close for {title}")

    def verify_watched(self, expected):
        self.menu("Watchlist")
        tree = self.rows(self.titles)
        for title, value in expected.items():
            actual = self.ax("value", "AXCheckBox", self.watched_label(tree, title))
            require(actual.strip() == str(value), f"{title} has watched value {actual}, expected {value}.")
        require(self.status_snapshot() == expected, "Stored watched status differs from the expected values.")

    def seed(self):
        initial = self.records()
        require(not any(initial.values()), "The baseline must open an empty, disposable library.")
        menu = self.ax("menu")
        self.favourites_label = self.label(menu, "AXMenuItem", r"Favo[u]?rites")
        saved = set()
        for title, url in self.films:
            self.menu("Discover")
            self.has("AXButton | Open Link")
            self.press("AXButton", "Open Link")
            self.has("AXTextField | Tubi URL")
            self.ax("set", "AXTextField", "Tubi URL", url)
            self.press("AXButton", "Open")
            title_id = re.search(r"/movies/(\d+)", urlsplit(url).path)[1]
            self.wait(lambda tree: f"AXHeading | {title}" in tree
                      and "AXButton | Add to Local Watchlist" in tree
                      and f"/movies/{title_id}/" in self.ax("web-url", check=False),
                      f"the catalogue fixture for {title}", timeout=25)
            self.press("AXButton", "Add to Local Watchlist")
            self.has("AXButton | Show Local Watchlist")
            self.press("AXButton", "Show Local Watchlist")
            saved.add(title)
            self.rows(saved)

        self.sidebar()
        self.press("AXButton", "New Collection")
        self.has("AXTextField | Collection name")
        self.ax("set", "AXTextField", "Collection name", COLLECTION)
        self.press("AXButton", "Create")
        self.has(f"AXHeading | {COLLECTION}")

        self.menu("Watchlist")
        tree = self.rows(self.titles)
        heart = self.label(tree, "AXButton", rf"Add {re.escape(self.second)}(?: \(\d{{4}}\))? to Favo[u]?rites")
        self.press("AXButton", heart)
        for title in sorted(self.titles):
            self.add_to_collection(title)

        before = self.records()
        ids = {row["title"]: row["id"] for row in before["titles"]}
        require(ids.keys() == self.titles, "The baseline did not save both test titles.")
        require(before["favourites"] == [{"id": ids[self.second]}], "The baseline did not save the favourite.")
        require(len(before["collections"]) == 1 and before["collections"][0]["name"] == COLLECTION,
                "The baseline did not save the test collection.")
        collection_id = before["collections"][0]["id"]
        require({(m["title"], m["collection"]) for m in before["memberships"]}
                == {(title_id, collection_id) for title_id in ids.values()},
                "The baseline did not save both collection memberships.")

        old_watched = self.status_snapshot()
        if old_watched is not None:
            self.click("AXCheckBox", self.watched_label(self.rows(self.titles), self.first))
            old_watched = {self.first: 1, self.second: 0}
            self.verify_watched(old_watched)
        return before, old_watched

    def check_library(self, before, pass_checks):
        self.checkpoint = "Saved titles"
        current = self.records()
        self.menu("Watchlist")
        self.rows(self.titles)
        require(current["titles"] == before["titles"], "Saved title records changed.")
        if pass_checks:
            self.results[self.checkpoint] = "PASS"

        self.checkpoint = "Favourites"
        self.menu(self.favourites_label)
        self.rows({self.second})
        require(current["favourites"] == before["favourites"], "Favourites changed.")
        if pass_checks:
            self.results[self.checkpoint] = "PASS"

        self.checkpoint = "Collections"
        self.sidebar()
        self.ax("select-row", COLLECTION)
        self.has(f"AXHeading | {COLLECTION}")
        self.rows(self.titles)
        for key in ("collections", "memberships"):
            require(current[key] == before[key], f"Stored {key} changed.")
        if pass_checks:
            self.results[self.checkpoint] = "PASS"

    def run(self):
        self.stage("prepare")
        before, before_watched = self.seed()
        (self.report_dir / "baseline-library.json").write_text(
            json.dumps({"records": before, "watched": before_watched}, indent=2) + "\n", encoding="utf-8"
        )
        self.results[self.checkpoint] = "PASS"

        self.checkpoint = "Saved titles"
        self.stage("upgrade")
        self.check_library(before, pass_checks=False)

        self.checkpoint = "Watched status on upgrade"
        self.verify_watched(before_watched or {self.first: 0, self.second: 0})
        self.results[self.checkpoint] = "PASS"
        self.checkpoint = "Watched status after relaunch"
        if before_watched:
            self.click("AXCheckBox", self.watched_label(self.rows(self.titles), self.first))
        self.click("AXCheckBox", self.watched_label(self.rows(self.titles), self.second))
        expected = {self.first: 0, self.second: 1}
        self.verify_watched(expected)
        self.stage("relaunch")
        self.check_library(before, pass_checks=True)
        self.checkpoint = "Watched status after relaunch"
        self.verify_watched(expected)
        self.click("AXCheckBox", "Unwatched Only")
        self.rows({self.first})
        self.results[self.checkpoint] = "PASS"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--guest", required=True, type=Path, help="Executable transport into the guest session")
    parser.add_argument("--share", required=True, type=Path, help="Host directory mounted read-only in the guest")
    parser.add_argument("--guest-share", default="/Volumes/My Shared Files/QA", help="Mount path inside the guest")
    parser.add_argument("--film", nargs=2, action="append", metavar=("TITLE", "TUBI_URL"),
                        help="Override a catalogue fixture. Supply this twice to replace both defaults.")
    parser.add_argument("baseline", type=Path, help="Previously published ZIP")
    parser.add_argument("candidate", type=Path, help="New ZIP to test")
    args = parser.parse_args()

    if args.film and (len(args.film) != 2 or len({title for title, _ in args.film}) != 2 or any(
        urlsplit(url).scheme != "https" or urlsplit(url).netloc != "tubitv.com"
        or not re.search(r"/movies/\d+/", urlsplit(url).path) for _, url in args.film
    )):
        parser.error("Supply two differently named films with HTTPS tubitv.com film URLs.")

    args.guest = args.guest.resolve(strict=True)
    report_dir = Path(tempfile.mkdtemp(prefix="upgrade-smoke-", dir=args.share))
    test = SmokeTest(args, report_dir)
    error = None
    restore_error = None
    versions = {}
    restore_needed = False
    print(f"Report directory {report_dir}", flush=True)
    try:
        for label in ("baseline", "candidate"):
            shutil.copyfile(getattr(args, label), report_dir / f"{label}.zip")
        before = package_version(report_dir / "baseline.zip")
        after = package_version(report_dir / "candidate.zip")
        versions = {"baseline": {"version": before[0], "build": before[1]},
                    "candidate": {"version": after[0], "build": after[1]}}
        require(numeric_version(before) < numeric_version(after), "The candidate must be newer than the baseline.")
        print(f"Upgrade smoke test from {before[0]} ({before[1]}) to {after[0]} ({after[1]})", flush=True)
        shutil.copyfile(Path(__file__).with_name("upgrade-smoke-guest.sh"), report_dir / test.remote_script.name)
        restore_needed = True
        test.run()
    except (RuntimeError, OSError, subprocess.SubprocessError, ValueError, KeyError, KeyboardInterrupt) as failure:
        error = str(failure) or "Interrupted"
        test.results[test.checkpoint] = "FAIL"
        print(f"{test.checkpoint}: {error}", flush=True)
    finally:
        if restore_needed:
            try:
                if test.stage("restore"):
                    test.results["Guest library restoration"] = "PASS"
            except (RuntimeError, OSError, subprocess.SubprocessError, KeyboardInterrupt) as failure:
                restore_error = str(failure) or "Interrupted"
                print(f"Guest library restoration failed. {restore_error}", flush=True)
                print(f"Retry restoration with {shlex.join(map(str, (test.transport, *test.stage_command('restore'))))}")
                test.results["Guest library restoration"] = "FAIL"

    report = {**versions, "checks": test.results, "error": error, "restore_error": restore_error}
    (report_dir / "report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for check, result in test.results.items():
        print(f"{result:7} {check}")
    return 0 if all(result == "PASS" for result in test.results.values()) else 1


if __name__ == "__main__":
    raise SystemExit(main())
