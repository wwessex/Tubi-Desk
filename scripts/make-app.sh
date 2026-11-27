#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_dir"

minimum_os="$(plutil -extract LSMinimumSystemVersion raw Config/Info.plist)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
# Some SwiftPM backends record the deployment target as the linked SDK.
# AppKit uses the linked SDK to opt into the current system appearance.
swift build -c release --product TubiDesk \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum_os" -Xlinker "$sdk_version"
products_dir="$(swift build -c release --show-bin-path)"

build_version="$(xcrun vtool -show-build "$products_dir/TubiDesk")"
if [[ "$(awk '$1 == "minos" { print $2 }' <<< "$build_version")" != "$minimum_os" ||
      "$(awk '$1 == "sdk" { print $2 }' <<< "$build_version")" != "$sdk_version" ]]; then
    printf 'The executable must target macOS %s and link against SDK %s.\n' "$minimum_os" "$sdk_version" >&2
    exit 1
fi

output_dir="${TUBI_DESK_OUTPUT_DIR:-$project_dir/dist}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
output_app="$output_dir/Tubi Desk.app"
# Sign before moving the app into a directory where a sync provider can add Finder metadata.
staging_parent="${TMPDIR:-/tmp}"
stage_dir="$(mktemp -d "${staging_parent%/}/tubi-desk-package.XXXXXX")"
staged_app="$stage_dir/Tubi Desk.app"
previous_app="$stage_dir/previous/Tubi Desk.app"

cleanup() {
    if [[ -e "$previous_app" && ! -e "$output_app" ]]; then
        if ! mv "$previous_app" "$output_dir/"; then
            printf 'The previous build is still available at %s\n' "$previous_app" >&2
            return
        fi
    fi
    rm -rf "$stage_dir"
}
trap cleanup EXIT

contents="$staged_app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$products_dir/TubiDesk" "$contents/MacOS/TubiDesk"
install -m 644 Config/Info.plist "$contents/Info.plist"
install -m 644 Config/TubiDesk.icns "$contents/Resources/TubiDesk.icns"
ditto --norsrc "$products_dir/TubiDesk_TubiDesk.bundle" "$contents/Resources/TubiDesk_TubiDesk.bundle"
for localisation in Config/Localizations/*.lproj; do
    ditto --norsrc "$localisation" "$contents/Resources/${localisation##*/}"
    plutil -lint "$contents/Resources/${localisation##*/}/Localizable.strings"
done

plutil -lint "$contents/Info.plist" Config/TubiDesk.entitlements
codesign --sign - --options runtime --entitlements Config/TubiDesk.entitlements "$staged_app"
codesign --verify --strict --deep "$staged_app"

if [[ -e "$output_app" ]]; then
    mkdir "$stage_dir/previous"
    mv "$output_app" "$previous_app"
fi
mv "$staged_app" "$output_dir/"
printf 'Built and verified %s\n' "$output_app"
