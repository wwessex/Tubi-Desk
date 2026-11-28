#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_dir="${TUBI_DESK_OUTPUT_DIR:-$project_dir/dist}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"

staging_parent="${TMPDIR:-/tmp}"
stage_dir="$(mktemp -d "${staging_parent%/}/tubi-desk-release.XXXXXX")"
staged_zip=""
cleanup() {
    if [[ -n "$staged_zip" ]]; then rm -f -- "$staged_zip"; fi
    rm -rf -- "$stage_dir"
}
trap cleanup EXIT

package_dir="$stage_dir/archive"
mkdir "$package_dir"
install -m 644 "$project_dir/LICENSE" "$package_dir/LICENSE"

# Keep the archive notices in sync with the README.
if ! awk '
    /^## Licence and third-party materials$/ { section = 1; print "# Tubi Desk licence and third-party notices"; next }
    section && /^## / { exit }
    section { print; if (NF) has_body = 1 }
    END { exit !has_body }
' "$project_dir/README.md" > "$package_dir/THIRD-PARTY-NOTICES.md"; then
    printf 'The licence and third-party materials section in README.md is missing or empty.\n' >&2
    exit 1
fi

TUBI_DESK_OUTPUT_DIR="$package_dir" "$project_dir/scripts/make-app.sh"
contents="$package_dir/Tubi Desk.app/Contents"
version="$(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist")"
architectures="$(xcrun lipo -archs "$contents/MacOS/TubiDesk")"
output_zip="$output_dir/Tubi-Desk-$version-macOS-${architectures// /-}.zip"

# Publish the file locally only after the archive passes its integrity check.
staged_zip="$(mktemp "$output_dir/.tubi-desk-release.XXXXXX")"
ditto -c -k --sequesterRsrc "$package_dir" "$staged_zip"
unzip -tq "$staged_zip"
mv -f "$staged_zip" "$output_zip"
staged_zip=""
printf 'Built and verified %s\n' "$output_zip"
