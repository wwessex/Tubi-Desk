"""Shared archive checks and transport for isolated macOS smoke tests."""

import json
import plistlib
import re
import shlex
import subprocess
import time
import zlib
from pathlib import PurePosixPath
from xml.parsers.expat import ExpatError
from zipfile import BadZipFile, ZipFile


BUNDLE = "com.williamwessex.tubidesk"
AX_ACTION_FAILED = 7  # Exit status from guest-ax-autoplay for a rejected accessibility action.


class SmokeFailure(RuntimeError):
    pass


class GuestCommandFailure(SmokeFailure):
    def __init__(self, returncode, details):
        self.returncode = returncode
        super().__init__(f"Guest command failed ({returncode}). {details}")


def require(condition, message):
    if not condition:
        raise SmokeFailure(message)


def package_version(archive, manual_update=False):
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
    if manual_update:
        require(not all(isinstance(plist.get(key), str) for key in ("SUPublicEDKey", "SUFeedURL")),
                "Use a build configured for manual GitHub updates.")
    versions = []
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        value = plist.get(key)
        require(isinstance(value, str) and re.fullmatch(r"[0-9]+(?:\.[0-9]+)*", value),
                f"Invalid {key} in {archive}. Expected dot-separated numbers.")
        versions.append(value)
    return tuple(versions)


def numeric_version(version):
    return tuple(tuple(map(int, component.split("."))) for component in version)


def film_row_titles(tree):
    return re.findall(r"^[ \t]*AXButton \| (.+), Film(?:, \d{4})?(?:, \d[^\r\n]*)?$", tree, re.M)


class GuestSmokeTest:
    def __init__(self, args, report_dir):
        self.transport = str(args.guest)
        self.share = PurePosixPath(args.guest_share)
        self.remote_script = self.share / report_dir.name / "upgrade-smoke-guest.sh"
        self.report_dir = report_dir

    def guest(self, *args, check=True, timeout=12):
        process = subprocess.run(
            [self.transport, *map(str, args)], capture_output=True, text=True, timeout=timeout
        )
        if check and process.returncode:
            details = (process.stderr or process.stdout).strip()
            raise GuestCommandFailure(process.returncode, details)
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

    def sidebar(self):
        tree = self.ax("dump")
        if "AXOutline | Sidebar" not in tree:
            label = "Show Sidebar" if "AXButton | Show Sidebar" in tree else "Hide Sidebar"
            self.press("AXButton", label)
            self.has("AXOutline | Sidebar")

    def query(self, sql):
        path = f'Library/Containers/{BUNDLE}/Data/Library/Application Support/TubiDesk/Library.store'
        command = f'/usr/bin/sqlite3 -readonly -json "$HOME"/{shlex.quote(path)} {shlex.quote(sql)}'
        output = self.guest("/bin/zsh", "-c", command)
        return json.loads(output) if output else []

    def menu(self, label):
        result = self.ax("menu", label)
        require("Menu item enabled 1" in result and "Menu press 0" in result,
                f"Could not select {label} from the guest app menu.")
