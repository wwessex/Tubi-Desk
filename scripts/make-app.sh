#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_dir"

update_public_key="${TUBI_DESK_UPDATE_PUBLIC_KEY:-}"
sign_identity=-
if [[ -n "$update_public_key" ]]; then
    sign_identity="${TUBI_DESK_CODE_SIGN_IDENTITY:-}"
    if [[ ! "$update_public_key" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
        printf '%s\n' 'TUBI_DESK_UPDATE_PUBLIC_KEY must be a base64-encoded Ed25519 public key.' >&2
        exit 1
    fi
    case "$sign_identity" in
        'Developer ID Application: '*|'Apple Development: '*) ;;
        *)
            printf '%s\n' 'Set TUBI_DESK_CODE_SIGN_IDENTITY to a Developer ID Application or Apple Development identity for Sparkle.' >&2
            exit 1
            ;;
    esac
fi

minimum_os="$(plutil -extract LSMinimumSystemVersion raw Config/Info.plist)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
link_options=(-Xlinker -platform_version -Xlinker macos -Xlinker "$minimum_os" -Xlinker "$sdk_version")
if [[ -n "$update_public_key" ]]; then
    link_options+=(-Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
fi
# Some SwiftPM backends record the deployment target as the linked SDK.
# AppKit uses the linked SDK to opt into the current system appearance.
swift build -c release --product TubiDesk "${link_options[@]}"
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

entitlements="$stage_dir/TubiDesk.entitlements"
cp Config/TubiDesk.entitlements "$entitlements"
if [[ -n "$update_public_key" ]]; then
    mkdir "$contents/Frameworks"
    framework="$contents/Frameworks/Sparkle.framework"
    ditto --norsrc "$products_dir/Sparkle.framework" "$framework"
    install -m 644 Config/Sparkle-LICENSE "$contents/Resources/Sparkle-LICENSE"
    bundle_id="$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")"

    plutil -insert SUFeedURL -string 'https://github.com/wwessex/Tubi-Desk-macOS/releases/latest/download/appcast.xml' "$contents/Info.plist"
    plutil -insert SUPublicEDKey -string "$update_public_key" "$contents/Info.plist"
    plutil -insert SUEnableInstallerLauncherService -bool YES "$contents/Info.plist"
    plutil -insert SUEnableAutomaticChecks -bool NO "$contents/Info.plist"
    plutil -insert SUAutomaticallyUpdate -bool NO "$contents/Info.plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$contents/Info.plist"
    plutil -insert SURequireSignedFeed -bool YES "$contents/Info.plist"
    plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$contents/Info.plist"
    plutil -insert 'com\.apple\.security\.temporary-exception\.mach-lookup\.global-name' \
        -xml "<array><string>$bundle_id-spks</string><string>$bundle_id-spki</string></array>" "$entitlements"

    # Sign Sparkle inside out and preserve the Downloader service's own entitlements.
    sparkle_version="$framework/Versions/Current"
    codesign --force --sign "$sign_identity" --options runtime "$sparkle_version/XPCServices/Installer.xpc"
    codesign --force --sign "$sign_identity" --options runtime --preserve-metadata=entitlements \
        "$sparkle_version/XPCServices/Downloader.xpc"
    codesign --force --sign "$sign_identity" --options runtime "$sparkle_version/Autoupdate"
    codesign --force --sign "$sign_identity" --options runtime "$sparkle_version/Updater.app"
    codesign --force --sign "$sign_identity" --options runtime "$framework"
fi

plutil -lint "$contents/Info.plist" "$entitlements"
codesign --sign "$sign_identity" --options runtime --entitlements "$entitlements" "$staged_app"
codesign --verify --strict --deep "$staged_app"

if [[ -e "$output_app" ]]; then
    mkdir "$stage_dir/previous"
    mv "$output_app" "$previous_app"
fi
mv "$staged_app" "$output_dir/"
printf 'Built and verified %s\n' "$output_app"
