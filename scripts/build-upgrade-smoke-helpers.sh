#!/bin/bash
set -euo pipefail

if [[ "$#" != 1 ]]; then
    printf 'Usage: %s <host QA share directory>\n' "$0" >&2
    exit 2
fi

sources="$(cd "$(dirname "${BASH_SOURCE[0]}")/upgrade-smoke-helpers" && pwd)"
mkdir -p -- "$1"
output="$(cd "$1" && pwd)"
stage="$(mktemp -d "$output/.upgrade-smoke-helpers.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

# Match the host architecture while keeping the executables usable on macOS 15 guests.
target="$(uname -m)-apple-macosx15.0"
xcrun swiftc -target "$target" "$sources/GuestSession.swift" "$sources/GuestAccessibility.swift" -o "$stage/guest-ax-autoplay"
xcrun swiftc -target "$target" "$sources/GuestSession.swift" "$sources/GuestInput.swift" -o "$stage/guest-input"

for helper in guest-ax-autoplay guest-input; do
    codesign --force --sign - --identifier "com.williamwessex.tubidesk.$helper" "$stage/$helper"
    codesign --verify --strict "$stage/$helper"
done
for helper in guest-ax-autoplay guest-input; do
    mv -f -- "$stage/$helper" "$output/$helper"
done

printf 'Built guest helpers in %s\n' "$output"
