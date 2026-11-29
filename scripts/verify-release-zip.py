#!/usr/bin/env python3
"""Verify a Tubi Desk release ZIP against the release checkout."""

import argparse
import hashlib
import os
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


SPARKLE_FRAMEWORK = Path("Tubi Desk.app/Contents/Frameworks/Sparkle.framework")


def zip_path_key(path):
    # The destination may be a case-insensitive macOS volume.
    return unicodedata.normalize("NFD", path).casefold()


def check_sparkle_links(framework, links):
    resolved = {}
    resolving = set()

    def resolve_link(link):
        key = zip_path_key(link.relative_to(framework).as_posix())
        if key in resolved:
            return resolved[key]
        if key in resolving:
            raise ValueError(f"Cyclic ZIP symlink {key!r}.")

        resolving.add(key)
        current = link.parent
        # Walk each component so that neither a link chain nor a parent step
        # can leave the framework while resolving a target.
        for part in os.readlink(link).split("/"):
            if not current.is_dir():
                raise ValueError(f"Unresolved ZIP symlink {key!r}.")
            if part in ("", "."):
                continue
            if part == "..":
                if current == framework:
                    raise ValueError(f"ZIP symlink {key!r} escapes Sparkle.framework.")
                current = current.parent
                continue
            child = current / part
            if child.is_symlink():
                current = resolve_link(child)
            elif child.exists():
                current = child
            else:
                raise ValueError(f"Unresolved ZIP symlink {key!r}.")

        if current in link.parents:
            raise ValueError(f"Cyclic ZIP symlink {key!r}.")
        resolving.remove(key)
        resolved[key] = current
        return current

    for link in links:
        resolve_link(link)


def extract_archive(path, destination):
    entries = {}
    regular = []
    links = {}
    with ZipFile(path) as archive:
        max_link_size = os.pathconf(destination.parent, "PC_PATH_MAX")
        for member in archive.infolist():
            name = member.filename
            relative = name[:-1] if name.endswith("/") else name
            parts = relative.split("/")
            kind = stat.S_IFMT(member.external_attr >> 16)
            expected_kind = stat.S_IFDIR if member.is_dir() else stat.S_IFREG
            sparkle_link = (
                kind == stat.S_IFLNK and not member.is_dir()
                and len(parts) > len(SPARKLE_FRAMEWORK.parts)
                and tuple(parts[:len(SPARKLE_FRAMEWORK.parts)]) == SPARKLE_FRAMEWORK.parts
            )
            if ("\x00" in member.orig_filename or "\\" in name or any(part in ("", ".", "..") for part in parts)
                    or (kind not in (0, expected_kind) and not sparkle_link)):
                raise ValueError(f"Unsafe ZIP entry {name!r}.")

            key = zip_path_key(relative)
            if key in entries:
                raise ValueError(f"Duplicate ZIP path {name!r}.")
            entries[key] = member

            if sparkle_link:
                if member.file_size > max_link_size:
                    raise ValueError(f"Unsafe ZIP symlink target for {name!r}.")
                try:
                    target = archive.read(member).decode("utf-8")
                except UnicodeDecodeError as error:
                    raise ValueError(f"Invalid ZIP symlink target for {name!r}.") from error
                if not target or target.startswith("/") or "\x00" in target or "\\" in target:
                    raise ValueError(f"Unsafe ZIP symlink target for {name!r}.")
                links[destination / relative] = target
            else:
                regular.append(member)

        for key, member in entries.items():
            for parent in Path(key).parents:
                ancestor = entries.get(parent.as_posix())
                if ancestor is not None and not ancestor.is_dir():
                    raise ValueError(f"ZIP entry {member.filename!r} has a non-directory parent.")

        damaged = archive.testzip()
        if damaged is not None:
            raise ValueError(f"ZIP integrity check failed for {damaged!r}.")

        # Finish writing files and directories before creating any symlinks.
        archive.extractall(destination, members=regular)
        for member in regular:
            permissions = (member.external_attr >> 16) & 0o777
            if not member.is_dir() and permissions:
                (destination / member.filename).chmod(permissions)
        for link in links:
            link.parent.mkdir(parents=True, exist_ok=True)
        for link, target in links.items():
            link.symlink_to(target)
        check_sparkle_links(destination / SPARKLE_FRAMEWORK, links)


def check_packaged_resources(app, info):
    # Older releases handle unfamiliar arguments by launching the app normally.
    if info.get("TubiDeskSupportsResourceCheck") is not True:
        raise ValueError("This app does not support the headless packaged resource check.")

    executable = app / "Contents/MacOS/TubiDesk"
    try:
        result = subprocess.run(
            [executable, "--check-packaged-resources"], cwd=app.parent,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True, timeout=10,
        )
    except subprocess.TimeoutExpired as error:
        raise ValueError("Packaged resource check timed out.") from error

    if result.returncode or "Verified packaged Tubi Desk images." not in result.stdout.splitlines():
        raise ValueError(f"Packaged resource check failed (exit status {result.returncode}).\n{result.stdout.strip()}")
    print(result.stdout.strip())


def verify_release(archive_path, check_resources=False):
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

        if check_resources:
            check_packaged_resources(app, actual)

        digest = hashlib.sha256()
        with snapshot.open("rb") as contents:
            for chunk in iter(lambda: contents.read(1024 * 1024), b""):
                digest.update(chunk)
        print(f"Verified Tubi Desk {actual['CFBundleShortVersionString']} (build {actual['CFBundleVersion']}).")
        print(f"SHA-256 {digest.hexdigest()}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check-resources", action="store_true",
                        help="Run the headless resource check in a trusted app from this ZIP.")
    parser.add_argument("archive", type=Path, help="Tubi Desk release ZIP")
    args = parser.parse_args()
    try:
        verify_release(args.archive.expanduser().resolve(), check_resources=args.check_resources)
    except (OSError, ValueError, RuntimeError, BadZipFile, ExpatError, zlib.error, subprocess.CalledProcessError) as error:
        print(f"Release ZIP verification failed. {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
