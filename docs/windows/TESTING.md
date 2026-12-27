# Windows testing

## Offline checks

Run `Windows/scripts/test.ps1 -Audit` from PowerShell. The .NET suites exercise route validation, Smart Watchlist and Quick Open, picking, library persistence, collections and views, queue and diary undo, progress and settings persistence, metadata, ratings, update selection, malformed imports and merge behaviour. Node fixtures exercise timeline identity, ambiguous streams and the autoplay retry. The resource validator checks key coverage and format fields for the five locales.

The .NET 10 test projects use xUnit v3 with Microsoft.Testing.Platform. To reproduce the CI parity checks from the repository root, run this on a native Windows x64 or ARM64 runner with the live checks disabled.

```powershell
$results = Join-Path ([IO.Path]::GetTempPath()) "tubi-windows-tests-$([guid]::NewGuid())"
./Windows/scripts/test.ps1 -Audit -ParityResultsDirectory $results
```

Both CI jobs check the full names and outcomes of individual cases, including every theory row, against the [test case inventory](../../Windows/tests/test-parity-baseline.json). A separate job compares the uploaded x64 and ARM64 discovery listings and TRX reports after both test jobs pass.

The inventory uses full case names from matching Windows MTP runs. Its method counts and outcomes were verified against the original VSTest baseline, with 48 Core passes, 78 Integration passes and two live Integration checks skipped. Update the inventory when intentionally adding, removing or changing a case or its expected outcome.

The files under `Shared/TestFixtures/Library` contain fictional catalogue entries. The Swift tests generate v2 and v3 through the production Swift encoder. The v1 fixture uses the v2 body with the queue field removed. The .NET tests consume all three versions, and Swift reads the v3 file emitted by .NET.

To repeat the live codec exchange from a Mac, use a temporary output path.

```bash
export TUBI_DESK_WINDOWS_BACKUP_OUTPUT="$(mktemp -t tubi-backup)"
(cd Windows && dotnet test --project tests/TubiDesk.Core.Tests/TubiDesk.Core.Tests.csproj)
/usr/bin/swift test --filter SharedBackupFixturesTests
rm "$TUBI_DESK_WINDOWS_BACKUP_OUTPUT"
unset TUBI_DESK_WINDOWS_BACKUP_OUTPUT
```

## Public service checks

Set `TUBI_DESK_LIVE_PUBLIC_SMOKE=1` and run `dotnet test --project tests/TubiDesk.Integration.Tests/TubiDesk.Integration.Tests.csproj -- --filter-trait "Category=Live"` from `Windows/` to check the public Tubi directory and download and reopen the IMDb dataset. These requests use the current network region and a temporary directory. Account, media, protected playback and optional TMDB credentials are checked separately on Windows.

## Windows desktop checks

On each architecture, build on an isolated Windows 11 desktop. Run the build in PowerShell 7 and the UI Automation script in Windows PowerShell in STA mode. Use a desktop wide enough to display the navigation pane. The smoke script starts the Debug app with a temporary profile, verifies accessible fixture items and sends keyboard input in that desktop.

```powershell
./script/build_and_run.ps1 verify
powershell.exe -NoProfile -Sta -File ./Windows/tests/TubiDesk.UI.Tests/Smoke.ps1 -Executable '<debug executable path>' -IsolatedDesktop
```

Run the compact caption drawer regression with an unpackaged Windows build in the named isolated guest. The test supplies a compact WebView2 fixture and enters Theatre Mode. It waits for the open drawer's viewport and close button position to stay unchanged for one second, then sends a desktop pointer click. It verifies that the drawer closes and Theatre Mode stays active. The runner restores the guest's portable profile on exit.

Use `TUBI-X64` for the x64 QA guest or `TUBI-ARM64` for the ARM64 QA guest.

```powershell
powershell.exe -NoProfile -Sta -ExecutionPolicy RemoteSigned -File ./Windows/tests/TubiDesk.UI.Tests/TheatreCaptionSmoke.ps1 `
    -Executable '<portable executable path>' -GuestComputerName TUBI-X64 -IsolatedDesktop
```

Use the same desktop for the MSIX check, with a disposable Windows user and two signed packages for its native architecture. The packages need the same identity and publisher and increasing manifest versions. Windows must already trust the signing certificate. The script installs the baseline and opens a fixture, applies the newer package, checks the library, settings and playback-position files, then opens the upgraded app to verify the accessible fixture again. It removes the test registration at the end.

```powershell
powershell.exe -NoProfile -Sta -File ./Windows/tests/TubiDesk.UI.Tests/MsixUpgrade.ps1 -BaselinePackage '<baseline.msix>' -UpgradePackage '<upgrade.msix>' -IsolatedDesktop
```

| Area | Evidence to capture |
| --- | --- |
| Native shell | Build XAML and PRI resources. Open Settings and Quick Open. Operate lists, overflow commands, native file pickers, context menus, filters and pinned entries with the keyboard. Record focus and Narrator announcements. |
| Localisation and layout | Inspect every language, high contrast, system/light/dark, reduced-motion settings, text scaling, touch, Snap and movement between two different DPI monitors. Reopen with a monitor disconnected. |
| Browser | Check guest access and an authorised account separately. Exercise sign-in/out, My List, History, native search, back/forward and external link confirmation. Restart and check session persistence. |
| Live playback | Use Tubi in a supported region. Check film, trailer, series/episode, ads, captions, volume, autoplay and manual play. Capture a valid local position, seek from Watchlist and Watch Next, exercise Retry Resume, and verify the position stays unchanged through an intervening advert. |
| Presentation and recovery | Exercise Theatre, full screen, CompactOverlay and Chromium PiP where available. Watch for timeline restarts when changing mode. Close or minimise, sleep and resume, and exercise WebView2 renderer and browser process recovery. |
| Ratings | Download the official IMDb dataset, verify refresh and corruption recovery, and use an authorised TMDB token to validate connect, restart, disconnect and failure cases. |
| Distribution | Install each signed architecture package on Windows 11, create a library and position, upgrade in place, confirm package identity and preserved data, then test uninstall in the disposable profile. |
| Performance | Time cold launch to interactive Discover and first WebView2 paint. Sample CPU and working set at idle, then measure filter latency and scrolling with a large local library. Record Windows version, hardware, architecture and dataset size. |

## Preserved-profile episode resume on x64

Run this smoke test from an interactive session in the dedicated Windows x64 guest. Extract the entire x64 portable build to a writable folder, close any running Tubi Desk window, and use an offline copy of the guest profile that reproduced the startup issue. The preserved directory must be separate from the guest's active `%LOCALAPPDATA%\TubiDesk` folder. It needs `Settings.json`, a WebView2 data directory and an episode checkpoint at least 12 seconds in, with at least 30 seconds remaining.

```powershell
powershell.exe -NoProfile -Sta -File .\Windows\tests\TubiDesk.UI.Tests\EpisodeResumeSmoke.ps1 `
    -Executable 'C:\TubiQa\build\TubiDesk.Windows.exe' `
    -PreservedProfile 'C:\TubiQa\preserved-profile' -EpisodeId 380852 `
    -GuestComputerName TUBI-X64 -IsolatedDesktop
```

The runner moves any active guest profile aside, boots the app against a fresh copy and restores the active profile on exit. In the copy, it adjusts language and Autoplay and makes the specified episode the first checkpoint so it becomes its series row’s primary action. Other checkpoints keep their order. A process-local WebView2 setting keeps the copied browser data in a separate run directory, so browser file handles cannot hold the active library folder open.

For an archived profile, use `-WebView2Directory`, `-CheckpointFile` or `-ImdbDatasetFile` if a pre-crash file or folder was saved separately. Each run prints the path to its JSON report under `%LOCALAPPDATA%\TubiDesk-EpisodeSmoke-*`. A failed check returns a non-zero exit status.

If the run is interrupted or a file lock prevents restoration, the guest’s original data stays in the run directory’s `original-profile` folder. Close Tubi Desk, set aside the test profile at `%LOCALAPPDATA%\TubiDesk` and move `original-profile` back to that path before running again.

The native Continue Watching row opens the selected episode in WebView2. A guest-loopback connection supplies a controlled episode page with a simulated timeline. The runner checks that Autoplay on seeks and advances without a Play click, that Autoplay off waits for a user-equivalent Play click before seeking, and that the app saves the advanced position. A final launch with no playback probe checks the remaining time in Continue Watching. Use the live playback checks above for Tubi availability, advertising and protected media.

Record live results separately from the offline suite. See [Known limitations](KNOWN_LIMITATIONS.md) for the current verification state.

### Verify a published update

Run the post-release smoke check in each isolated Windows 11 x64 and ARM64 guest. Close Tubi Desk and start with the target release page closed in the guest browser so the check can observe it open from **View on GitHub**. Use Windows PowerShell in STA mode.

```powershell
powershell.exe -NoProfile -Sta -File ./Windows/tests/TubiDesk.UI.Tests/PostReleaseSmoke.ps1 -BaselineTag v1.18.1 -ExpectedTag v1.18.2 -IsolatedDesktop
```

The script runs **Help → Check for Updates…** from the published baseline. It checks the offered version, then waits for the exact release URL and the visible release tag in the foreground browser's active document. Both the baseline and update ZIP must match their published SHA-256 files and contain one root-level Tubi Desk executable of the expected version and native guest architecture. The script launches only the baseline. Supply `-BaselineSHA256` and `-ExpectedSHA256` to also check against independently approved hashes.

The script prints its local report directory and saves the JSON results, downloaded ZIPs and screenshots there. It temporarily swaps out the guest's normal portable profile at `%LOCALAPPDATA%\TubiDesk`. On exit it restores the original profile and checks the library, settings and Continue Watching hashes.

#### Recover an interrupted Windows run

Confirm that the smoke-test PowerShell process has exited, then close Tubi Desk in the guest. Read `%LOCALAPPDATA%\TubiDeskPostReleaseSmoke\profile.lock` to find the run directory. Keep that lock in place while recovering so another run cannot start a profile swap.

| State on disk | Recovery |
| --- | --- |
| The lock is empty or incomplete | The script writes the run path before moving the profile. Check the printed report directory or the run directories under `TubiDeskPostReleaseSmoke`. If you find a backup or marker for the interrupted run, use its row below. If the interruption occurred before either was created, leave the live profile as it is. If the run cannot be identified and the state is unclear, preserve the lock and all folders. |
| The run contains `original-profile` | The original profile is in that backup. If `%LOCALAPPDATA%\TubiDesk` exists, move it to an unused path inside the run directory to preserve the temporary data. Then move `original-profile` back to `%LOCALAPPDATA%\TubiDesk`. If `test-profile` already exists, keep it and use a different unused path for any temporary profile still in place. |
| The run contains `no-original-profile` and no backup | The guest had no portable profile. If `%LOCALAPPDATA%\TubiDesk` exists, move it to an unused path inside the run directory. If the live path is already absent, the original state is already restored. |
| The run has no backup or marker and the live profile exists | The interruption occurred before the original was moved or after it was moved back. Leave the live profile in place. If `test-profile` exists, keep that snapshot of the temporary profile. |
| The live profile, backup and marker are all absent | If the run had yet to swap the profile, leave the live path absent. If evidence shows that a swap occurred, keep the lock and run directory for diagnosis. |

Verify the resulting live profile or its intended absence before removing `profile.lock`. Retain the run directory if any move fails or the live state remains unclear.

Run the offline checksum, executable and profile-recovery tests in the guest with Tubi Desk closed.

```powershell
powershell.exe -NoProfile -File ./Windows/tests/TubiDesk.UI.Tests/PostReleaseSupport.Tests.ps1
```
