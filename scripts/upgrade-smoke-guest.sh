#!/bin/bash
set -euo pipefail

[[ "$(/usr/sbin/sysctl -n hw.model)" == VirtualMac* ]] || { echo 'An isolated macOS guest is required.' >&2; exit 2; }
[[ "$(/usr/bin/id -u)" != 0 && "$(/usr/bin/stat -f %Su /dev/console)" == "$(/usr/bin/id -un)" ]] ||
    { echo 'Use the signed-in guest test account.' >&2; exit 2; }

action="$1"
share="$2"
run="$3"
[[ "$run" =~ ^upgrade-smoke-[a-z0-9_]+$ ]] || exit 2

bundle=com.williamwessex.tubidesk
driver="$share/guest-ax-autoplay"
input="$share/guest-input"
library="$HOME/Library/Containers/$bundle/Data/Library/Application Support/TubiDesk"
workspace="$HOME/TubiDeskUpgradeSmoke/$run"
lock="$HOME/TubiDeskUpgradeSmoke/library.lock"
app="$workspace/installed/Tubi Desk.app"

fail() { echo "$*" >&2; exit 1; }

require_idle_app() {
    local status=0
    "$driver" dump "$bundle" >/dev/null || status=$?
    case "$status" in
        4) return 0 ;;
        0) fail 'Quit the existing Tubi Desk instance in this guest before starting the test.' ;;
        *) fail 'The helper could not check whether Tubi Desk is running. Run the guest permission probes in the README.' ;;
    esac
}

installed_pid() {
    /bin/ps -ax -o pid=,comm= | /usr/bin/awk -v path="$app/Contents/MacOS/TubiDesk" '
        { pid = $1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/, ""); if ($0 == path) print pid }
    '
}

stop_app() {
    local pid window
    pid="$(installed_pid)"
    [[ -n "$pid" ]] || return 0
    [[ "$pid" =~ ^[0-9]+$ ]] || fail 'More than one copy of the test app is running.'
    # A modal update alert can prevent the test app from quitting.
    if window="$("$driver" dump "$bundle")" && [[ "$window" == *'AXButton | OK'* ]] &&
        /usr/bin/grep -Eq '^[[:space:]]*AXStaticText \| (Update Available|Tubi Desk Is Up to Date|Could Not Check for Updates)$' <<< "$window"; then
        "$driver" press "$bundle" AXButton OK >/dev/null || true
    fi
    "$driver" quit "$bundle"
    for _ in {1..30}; do
        [[ -z "$(installed_pid)" ]] && return 0
        /bin/sleep 0.2
    done
    fail 'Tubi Desk did not quit in the guest.'
}

start_app() {
    require_idle_app
    /usr/bin/open -na "$app"
    local front pid window
    for _ in {1..40}; do
        front="$("$driver" front)"
        case "$front" in
            SecurityAgent)
                # Ratings credentials are unnecessary for this test. Decline only this known prompt.
                local prompt
                prompt="$("$driver" dump com.apple.SecurityAgent)"
                [[ "$prompt" == *'com.williamwessex.tubidesk.tmdb'* && "$prompt" == *'AXButton | Deny'* ]] ||
                    fail 'An unexpected security prompt is open in the guest.'
                "$driver" press com.apple.SecurityAgent AXButton Deny >/dev/null
                ;;
            *)
                pid="$(installed_pid)"
                if [[ "$pid" =~ ^[0-9]+$ ]] && window="$("$driver" dump "$bundle" 2>/dev/null)" &&
                    [[ "$window" == *'AXWindow | Tubi Desk'* ]]; then
                    if [[ "$front" == 'Tubi Desk' ]]; then
                        print_version
                        echo "App process $pid"
                        return 0
                    fi
                    /usr/bin/open -a "$app"
                fi
                ;;
        esac
        /bin/sleep 0.25
    done
    fail 'The test app did not open a window in the guest.'
}

print_version() {
    local plist="$app/Contents/Info.plist"
    echo "Tubi Desk $(/usr/bin/plutil -extract CFBundleShortVersionString raw "$plist") (build $(/usr/bin/plutil -extract CFBundleVersion raw "$plist"))"
}

require_owner() {
    owns_lock || fail "This run does not own the guest library lock at $lock."
}

owns_lock() { [[ -L "$lock" && "$(/usr/bin/readlink "$lock")" == "$workspace" ]]; }

case "$action" in
    fingerprint-library)
        require_idle_app
        [[ ! -e "$lock" && ! -L "$lock" ]] || fail 'Another run owns the guest library lock.'
        if [[ -d "$library" ]]; then
            cd "$library"
            /usr/bin/find . -type f -exec /usr/bin/shasum -a 256 {} + |
                LC_ALL=C /usr/bin/sort | /usr/bin/shasum -a 256
        else
            echo 'No original library directory.'
        fi
        ;;
    prepare|prepare-update)
        "$input" check
        require_idle_app
        mkdir -p "$HOME/TubiDeskUpgradeSmoke"
        mkdir "$workspace"
        archives=(baseline)
        if [[ "$action" == prepare ]]; then
            archives+=(candidate)
        fi
        for archive in "${archives[@]}"; do
            mkdir "$workspace/$archive"
            /usr/bin/ditto -x -k "$share/$run/$archive.zip" "$workspace/$archive"
            bundle_path="$workspace/$archive/Tubi Desk.app"
            /usr/bin/codesign --verify --deep --strict "$bundle_path"
            [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$bundle_path/Contents/Info.plist")" == "$bundle" ]] ||
                fail "Unexpected app identifier in the $archive ZIP."
        done
        # Create the lock and record its owner in one operation.
        { [[ ! -e "$lock" && ! -L "$lock" ]] && /bin/ln -sh "$workspace" "$lock"; } ||
            fail "Another run owns $lock. If it was interrupted, restore its library before retrying."
        require_owner
        require_idle_app
        if [[ -e "$library" ]]; then
            mv "$library" "$workspace/original-library"
        else
            touch "$workspace/no-original-library"
        fi
        mkdir "$workspace/installed"
        mv "$workspace/baseline/Tubi Desk.app" "$app"
        echo "Guest macOS $(/usr/bin/sw_vers -productVersion)"
        if [[ "$action" == prepare ]]; then
            start_app
        fi
        ;;
    launch)
        require_owner
        start_app
        ;;
    seed-watchlist)
        require_owner
        require_idle_app
        [[ -d "$workspace/original-library" || -f "$workspace/no-original-library" ]] ||
            fail 'The existing library has not been set aside.'
        [[ ! -e "$library" && ! -L "$library" ]] || fail 'The disposable library path is occupied.'
        /usr/bin/install -m 755 "$share/$run/seed-watchlist" "$workspace/seed-watchlist"
        "$workspace/seed-watchlist" "$library" "$share/$run/watchlist-fixture.json"
        /usr/bin/install -m 644 "$share/$run/IMDb-title-ratings.dataset" "$library/IMDb-title-ratings.dataset"
        ;;
    upgrade)
        require_owner
        stop_app
        [[ -f "$library/Library.store" ]] || fail 'The baseline app did not create a library to upgrade.'
        mv "$app" "$workspace/baseline/Tubi Desk.app"
        mv "$workspace/candidate/Tubi Desk.app" "$app"
        start_app
        ;;
    relaunch)
        require_owner
        previous_pid="$(installed_pid)"
        [[ -n "$previous_pid" ]] || fail 'The candidate is not running.'
        stop_app
        start_app
        [[ "$(installed_pid)" != "$previous_pid" ]] || fail 'The candidate did not start a new process.'
        ;;
    restore)
        owns_lock || exit 0
        stop_app
        require_idle_app
        if [[ -d "$workspace/original-library" || -f "$workspace/no-original-library" ]]; then
            if [[ -e "$library" ]]; then
                [[ ! -e "$workspace/test-library" ]] || fail "Test library already archived at $workspace/test-library."
                mv "$library" "$workspace/test-library"
            fi
            if [[ -d "$workspace/original-library" ]]; then
                mv "$workspace/original-library" "$library"
            fi
        fi
        rm "$lock"
        echo 'Guest library restored.'
        ;;
    *) fail "Unknown guest action: $action" ;;
esac
