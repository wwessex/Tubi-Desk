import hashlib
import plistlib
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile, ZipInfo


PROJECT = Path(__file__).resolve().parents[2]
DOCUMENTS = ("LICENSE", "THIRD-PARTY-NOTICES.md")
RESOURCE = Path("Tubi Desk.app/Contents/Resources/fixture.txt")
SPARKLE = Path("Tubi Desk.app/Contents/Frameworks/Sparkle.framework")


def zip_symlink(path, target):
    entry = ZipInfo(path.as_posix())
    entry.create_system = 3
    entry.external_attr = (stat.S_IFLNK | 0o777) << 16
    return entry, target


class VerifyReleaseZipTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workspace = tempfile.TemporaryDirectory(prefix="tubi-zip-tests-")
        cls.addClassCleanup(workspace.cleanup)
        cls.workspace = Path(workspace.name)
        cls.executable = cls.workspace / "TubiDesk"
        cls.info = plistlib.loads((PROJECT / "Config/Info.plist").read_bytes())
        cls.notices = subprocess.check_output([
            "/usr/bin/awk", "-f", PROJECT / "scripts/release-notices.awk", PROJECT / "README.md",
        ])
        subprocess.run(
            ["/usr/bin/xcrun", "--sdk", "macosx", "clang", "-x", "c", "-", "-o", cls.executable],
            input=r"""
                #include <libgen.h>
                #include <limits.h>
                #include <stdio.h>
                #include <string.h>

                int main(int argc, char **argv) {
                    if (argc != 2 || strcmp(argv[1], "--check-packaged-resources") != 0) return 2;
                    char path[PATH_MAX];
                    int length = snprintf(path, sizeof(path), "%s/../Resources/fixture.txt", dirname(argv[0]));
                    if (length < 0 || (size_t)length >= sizeof(path)) return 2;
                    FILE *resource = fopen(path, "r");
                    if (resource == NULL) {
                        fputs("Fixture resource is missing.\n", stderr);
                        return 1;
                    }
                    fclose(resource);
                    puts("Verified packaged Tubi Desk images.");
                    return 0;
                }
            """, text=True, check=True, timeout=30,
        )

    def add_sparkle_framework(self, package):
        framework = package / SPARKLE
        version = framework / "Versions/B"
        resources = version / "Resources"
        (resources / "Nested").mkdir(parents=True)
        shutil.copy2(self.executable, version / "Sparkle")
        (resources / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "org.sparkle-project.Sparkle",
            "CFBundleExecutable": "Sparkle",
            "CFBundlePackageType": "FMWK",
            "CFBundleVersion": "2.10.1",
        }))
        (resources / "fixture.txt").write_text("Framework resource.\n", encoding="utf-8")
        (resources / "Nested/FixtureAlias").symlink_to("../fixture.txt")
        (framework / "Versions/Current").symlink_to("B")
        (framework / "Sparkle").symlink_to("Versions/Current/Sparkle")
        (framework / "Resources").symlink_to("Versions/Current/Resources")
        subprocess.run(
            ["/usr/bin/codesign", "--force", "--sign", "-", framework], check=True, timeout=30,
        )

    def package(self, *, include_resource=True, include_sparkle=False, **metadata):
        folder = Path(tempfile.mkdtemp(dir=self.workspace))
        package = folder / "release"
        app = package / "Tubi Desk.app"
        executable = app / "Contents/MacOS/TubiDesk"
        executable.parent.mkdir(parents=True)
        shutil.copy2(self.executable, executable)
        (app / "Contents/Info.plist").write_bytes(plistlib.dumps({**self.info, **metadata}))

        if include_resource:
            resource = package / RESOURCE
            resource.parent.mkdir()
            resource.write_text("This resource is covered by the app signature.\n", encoding="utf-8")
        if include_sparkle:
            self.add_sparkle_framework(package)

        shutil.copyfile(PROJECT / "LICENSE", package / "LICENSE")
        (package / "THIRD-PARTY-NOTICES.md").write_bytes(self.notices)

        signed = subprocess.run(
            ["/usr/bin/codesign", "--force", "--sign", "-", "--options", "runtime",
             "--entitlements", PROJECT / "Config/TubiDesk.entitlements", app],
            capture_output=True, text=True, timeout=30,
        )
        self.assertEqual(signed.returncode, 0, signed.stdout + signed.stderr)
        return package

    def verify(self, package, *, check_resources=False, extra_entries=()):
        archive = package.parent / "Tubi Desk fixture.zip"
        subprocess.run(
            ["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", package, archive],
            check=True, timeout=15,
        )
        if extra_entries:
            with ZipFile(archive, "a") as zip_file:
                for entry, content in extra_entries:
                    zip_file.writestr(entry, content)
        command = ["make", "verify-release-zip", f"ZIP={archive}"]
        if check_resources:
            command.append("CHECK_RESOURCES=1")
        result = subprocess.run(command, cwd=PROJECT, capture_output=True, text=True, timeout=15)
        return archive, result

    def assert_rejected(self, package, message, *, check_resources=False, extra_entries=()):
        _, result = self.verify(package, check_resources=check_resources, extra_entries=extra_entries)
        output = result.stdout + result.stderr
        self.assertNotEqual(result.returncode, 0, output)
        self.assertIn(message, result.stderr, output)
        self.assertNotIn("SHA-256 ", result.stdout, output)

    def test_valid_signed_archive_prints_version_build_and_checksum(self):
        archive, result = self.verify(self.package())
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        version = self.info["CFBundleShortVersionString"]
        build = self.info["CFBundleVersion"]
        self.assertIn(f"Verified Tubi Desk {version} (build {build}).", result.stdout.splitlines())
        self.assertIn(f"SHA-256 {hashlib.sha256(archive.read_bytes()).hexdigest()}", result.stdout.splitlines())

    def test_signed_sparkle_framework_preserves_safe_relative_links(self):
        archive, result = self.verify(self.package(include_sparkle=True), check_resources=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Verified packaged Tubi Desk images.", result.stdout.splitlines())
        self.assertIn(f"SHA-256 {hashlib.sha256(archive.read_bytes()).hexdigest()}", result.stdout.splitlines())

    def test_symlinks_outside_sparkle_are_rejected(self):
        self.assert_rejected(
            self.package(), "Unsafe ZIP entry",
            extra_entries=[zip_symlink(RESOURCE.with_name("FixtureAlias"), "fixture.txt")],
        )

    def test_sparkle_symlinks_with_unsafe_targets_are_rejected(self):
        package = self.package(include_sparkle=True)
        for target, message in (
            ("/tmp/fixture.txt", "Unsafe ZIP symlink target"),
            ("../Sparkle.framework/Sparkle", "escapes Sparkle.framework"),
            ("Versions/Current/Missing", "Unresolved ZIP symlink"),
            (b"bad\x00path", "Unsafe ZIP symlink target"),
            (b"bad\xffpath", "Invalid ZIP symlink target"),
        ):
            with self.subTest(target=target):
                self.assert_rejected(
                    package, message, extra_entries=[zip_symlink(SPARKLE / "TestLink", target)],
                )

    def test_sparkle_symlink_cycles_are_rejected(self):
        self.assert_rejected(
            self.package(include_sparkle=True), "Cyclic ZIP symlink",
            extra_entries=[
                zip_symlink(SPARKLE / "FirstLink", "SecondLink"),
                zip_symlink(SPARKLE / "SecondLink", "FirstLink"),
            ],
        )

    def test_archive_members_cannot_use_a_sparkle_symlink_as_a_parent(self):
        self.assert_rejected(
            self.package(include_sparkle=True), "has a non-directory parent",
            extra_entries=[((SPARKLE / "RESOURCES/extra.txt").as_posix(), "Unexpected resource.")],
        )

    def test_headless_check_runs_the_executable_inside_the_extracted_zip(self):
        archive, result = self.verify(self.package(), check_resources=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Verified packaged Tubi Desk images.", result.stdout.splitlines())
        self.assertIn(f"SHA-256 {hashlib.sha256(archive.read_bytes()).hexdigest()}", result.stdout.splitlines())

    def test_headless_check_reports_the_executable_failure(self):
        self.assert_rejected(self.package(include_resource=False), "Fixture resource is missing.", check_resources=True)

    def test_headless_check_rejects_archives_without_headless_support(self):
        self.assert_rejected(self.package(TubiDeskSupportsResourceCheck=False), "does not support", check_resources=True)

    def test_app_resource_modified_after_signing_is_rejected(self):
        package = self.package()
        (package / RESOURCE).write_text("Changed after signing.\n", encoding="utf-8")
        self.assert_rejected(package, "/usr/bin/codesign")

    def test_signed_apps_with_wrong_metadata_are_rejected(self):
        major = int(self.info["CFBundleShortVersionString"].split(".")[0]) + 1
        build = int(self.info["CFBundleVersion"].split(".")[0]) + 1
        for field, value in (
            ("CFBundleIdentifier", self.info["CFBundleIdentifier"] + ".fixture"),
            ("CFBundleShortVersionString", f"{major}.0.0"),
            ("CFBundleVersion", str(build)),
        ):
            with self.subTest(field=field):
                self.assert_rejected(self.package(**{field: value}), f"Expected {field}")

    def test_missing_release_documents_are_rejected(self):
        for name in DOCUMENTS:
            with self.subTest(document=name):
                package = self.package()
                (package / name).unlink()
                self.assert_rejected(package, f"Missing {name}")

    def test_changed_release_documents_are_rejected(self):
        for name in DOCUMENTS:
            with self.subTest(document=name):
                package = self.package()
                (package / name).write_text("Incorrect release document.\n", encoding="utf-8")
                self.assert_rejected(package, f"{name} differs from the release checkout.")


if __name__ == "__main__":
    unittest.main()
