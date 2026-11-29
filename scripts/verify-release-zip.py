#!/usr/bin/env python3
"""Verify a Tubi Desk release ZIP against the release checkout."""

import argparse
import hashlib
import plistlib
import shutil
import stat
import subprocess
import sys
import tempfile
import unicodedata
import zlib
from pathlib import Path
from xml.parsers.expat import ExpatError
from zipfile import BadZipFile, ZipFile


PROJECT = Path(__file__).resolve().parents[1]


def extract_archive(path, destination):
    seen = set()
    with ZipFile(path) as archive:
        for member in archive.infolist():
            name = member.filename
            relative = name[:-1] if name.endswith("/") else name
            parts = relative.split("/")
            kind = stat.S_IFMT(member.external_attr >> 16)
            expected_kind = stat.S_IFDIR if member.is_dir() else stat.S_IFREG
            if ("\x00" in member.orig_filename or "\\" in name or any(part in ("", ".", "..") for part in parts)
                    or kind not in (0, expected_kind)):
                raise ValueError(f"Unsafe ZIP entry {name!r}.")
            # The destination may be a case-insensitive macOS volume.
            key = unicodedata.normalize("NFD", relative).casefold()
            if key in seen:
                raise ValueError(f"Duplicate ZIP path {name!r}.")
            seen.add(key)

        damaged = archive.testzip()
        if damaged is not None:
            raise ValueError(f"ZIP integrity check failed for {damaged!r}.")

        archive.extractall(destination)
        for member in archive.infolist():
            permissions = (member.external_attr >> 16) & 0o777
            if not member.is_dir() and permissions:
                (destination / member.filename).chmod(permissions)


def verify_release(archive_path):
    if not archive_path.is_file():
        raise ValueError(f"Release ZIP does not exist at {archive_path}.")

    with tempfile.TemporaryDirectory(prefix="tubi-desk-verify-") as directory:
        scratch = Path(directory)
        # Verify and hash the same snapshot even if the original ZIP is replaced.
        snapshot = scratch / "release.zip"
        shutil.copyfile(archive_path, snapshot)
        extracted = scratch / "extracted"
        extract_archive(snapshot, extracted)

        app = extracted / "Tubi Desk.app"
        if not app.is_dir():
            raise ValueError("Missing Tubi Desk.app at the top level of the ZIP.")
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", app], check=True)

        actual = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        expected = plistlib.loads((PROJECT / "Config/Info.plist").read_bytes())
        if not isinstance(actual, dict):
            raise ValueError("The app’s Info.plist must contain a dictionary.")
        for field in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
            if actual.get(field) != expected[field]:
                raise ValueError(f"Expected {field} {expected[field]!r}, found {actual.get(field)!r}.")

        expected_notices = subprocess.check_output([
            "/usr/bin/awk", "-f", PROJECT / "scripts/release-notices.awk", PROJECT / "README.md"
        ])
        for name, reference in (("LICENSE", (PROJECT / "LICENSE").read_bytes()),
                                ("THIRD-PARTY-NOTICES.md", expected_notices)):
            document = extracted / name
            if not document.is_file():
                raise ValueError(f"Missing {name} at the top level of the ZIP.")
            if document.read_bytes() != reference:
                raise ValueError(f"{name} differs from the release checkout.")

        digest = hashlib.sha256()
        with snapshot.open("rb") as contents:
            for chunk in iter(lambda: contents.read(1024 * 1024), b""):
                digest.update(chunk)
        print(f"Verified Tubi Desk {actual['CFBundleShortVersionString']} (build {actual['CFBundleVersion']}).")
        print(f"SHA-256 {digest.hexdigest()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Tubi Desk release ZIP")
    args = parser.parse_args()
    try:
        verify_release(args.archive.expanduser().resolve())
    except (OSError, ValueError, RuntimeError, BadZipFile, ExpatError, zlib.error, subprocess.CalledProcessError) as error:
        print(f"Release ZIP verification failed. {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
