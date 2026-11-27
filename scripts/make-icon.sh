#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
icon_work="$(mktemp -d -t tubidesk-icon)"
trap 'rm -rf "$icon_work"' EXIT
icon_set="$icon_work/TubiDesk.iconset"
mkdir "$icon_set"

swift "$project_dir/scripts/draw-icon.swift" "$icon_set"
iconutil -c icns "$icon_set" -o "$project_dir/Config/TubiDesk.icns"
