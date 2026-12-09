# Windows port progress

Validation ran on 7–8 December 2026. Branch `codex/tubi-windows-11` is based on `origin/main` at `d646a8836ef2ccd09da811bf5741b60ef3a5be34` (macOS 1.17.1). The original checkout and parallel local playback and smoke-test changes are preserved. The Windows implementation and shared verification changes are local to this worktree.

## Implemented

- Repository and preference audit. The [feature matrix](FEATURE_PARITY.md) links the Swift reference files and their Windows counterparts.
- Native WinUI 3 shell, platform services and one persistent WebView2 session for browsing and playback. The library, settings, menus, categories, Quick Open and backup dialogues use native controls.
- Film, series and episode library with collections, filters, Saved Views, Favourites, Watch Next and Viewing Diary. Core rules are portable C# and the local library uses atomic writes.
- Scoped title metadata, Continue Watching and presentation code, IMDb and TMDB services, resources for five languages, architecture-specific update checks and MSIX packaging tooling.
- Shared version 1–3 JSON fixtures, cross-codec tests, a Windows CI workflow and a separate UI Automation smoke script for an isolated Windows desktop.

## Verification

| Check | Result |
| --- | --- |
| macOS Swift release build | Passed on Apple silicon using Xcode 27.2 and bundled Swift 6.4.2. An earlier attempt through the Swiftly-selected compiler failed before the Xcode retry. |
| macOS tests | 123 passed, including Swift import of the actual .NET v3 export. |
| macOS release ZIP and upgrade tooling | 13 ZIP tests and 55 upgrade/smoke tooling tests passed. |
| .NET 10.0.402 Release suites on macOS | 19 core and 10 integration tests passed. Two public service tests were opt-in and skipped in this invocation. |
| Opt-in public service checks from the Mac | Both passed. The category directory returned entries and IMDb downloaded, verified and reopened its dataset. |
| JavaScript browser fixtures | 5 passed with Node.js. These are deterministic document fixtures. |
| Resources and script syntax | 239 resources across five locales validated. XAML and manifests parsed as XML. Workflow YAML, Codex TOML and PowerShell script syntax checked. |
| Managed WinUI code-behind | Type-checked against Windows SDK and WebView2 reference assemblies using temporary declarations for generated XAML fields. |
| NuGet vulnerability audit | The source reported no known vulnerable direct or transitive packages for five projects. |
| Native WinUI ARM64 build | Passed on Windows 11 Pro 26H2 under hardware-accelerated QEMU with .NET SDK 10.0.402. The Debug build reported zero warnings and errors. |
| Native WinUI x64 build | Passed on Windows 11 Enterprise Evaluation 26H2 build 26300.9457 under x64 QEMU emulation. The portable .NET SDK 10.0.402 built Debug with zero warnings and errors. |
| Windows desktop UI Automation | Passed on ARM64 and x64 for Discover, Watchlist, Watch Next and Continue Watching. |
| ARM64 live Tubi playback | *Invasion of the Body Snatchers* (1978) advanced from 30.2 s to 50.4 s in WebView2 at 854 × 480 without reported dropped frames. Continue Watching saved approximately 72 s. The first sample after reopening the title showed 86.8 s and subsequent samples advanced. The session used a signed-out UK catalogue and declined optional cookies. |
| ARM64 signed MSIX lifecycle | Both development signatures verified. Version 1.17.1.0 installed and launched, 1.17.2.0 upgraded in place and preserved library, settings and playback data, and uninstall removed the registration. The Windows SDK reported an optional symbols-package warning. |
| x64 live Tubi playback | *Invasion of the Body Snatchers* (1978) advanced from 75.0 s to 99.0 s at 854 × 480 in the signed-out UK session. The guest recorded 154 additional dropped frames during those samples. Continue Watching saved approximately 105 s. After reopening the title and pressing Play, the first diagnostic sample showed 133.4 s. |
| x64 signed MSIX lifecycle | The first native packaging attempt was interrupted by Windows bugcheck `0x3B`. Signed x64 MSIX versions 1.17.1.0 and 1.17.2.0 subsequently built and passed SignTool on ARM64 Windows. Their checksums and x64 executable headers were verified again on the Mac. The x64 guest registered and opened 1.17.1.0, upgraded to 1.17.2.0 with all three saved-data hashes preserved, passed both accessible launch checks and removed the registration. Earlier checks hit shutdown and window-creation timeouts. The final pass gave the emulated desktop a 120-second window-creation deadline in a guest-only copy of the probe and recorded no forced exits. |
| Windows benchmarks | Pending on both architectures. |

## Windows validation follow-up

Validation uses headless local QEMU guests on Apple silicon. Windows 11 Pro ARM64 ran in UTM’s QEMU 10.0.12 with Hypervisor Framework acceleration, Secure Boot firmware and a virtual TPM. Windows 11 Enterprise Evaluation x64 booted from NVMe using QEMU 11.1.4 in software emulation with a virtual TPM. After repeated Windows bugchecks and an unresponsive one-CPU attempt, the x64 guest ran its MSIX tests with UTM’s QEMU and the Haswell-v2 virtual CPU. Both Microsoft ISOs matched the published SHA-256 checksums. The branch, VM images, logs and development packages stay local.

The desktop probe now checks Discover, Watchlist, Watch Next and Continue Watching with a portable fixture. A separate signed MSIX probe stages the baseline, verifies the accessible app, upgrades in place, checks the saved data hashes, launches the upgrade and removes the disposable test registration. The probe rejects an already registered Tubi Desk installation.

Rerun results on macOS: 29 .NET offline tests, five browser fixtures, the Swift shared-backup test, the two separately opted-in public service tests and resource validation all passed. Managed WinUI code-behind type-checked. PowerShell parsing and synthetic MSIX identity/version checks passed, including rejection of a wrong architecture, a downgrade and an unsigned archive. A fresh attempt for each native architecture restored successfully and stopped when macOS could not execute the Windows XAML compiler. The ARM64 native build and desktop fixture also passed in Windows. The ARM64 guest also passed a live film playback and Continue Watching resume check. The ARM64 signed development packages completed the install, upgrade and uninstall checks. The first packaging attempt failed when Visual Studio MSBuild could not locate the .NET SDK in the provisioned session. Packaging now uses the .NET SDK and resolves SignTool from the restored Windows SDK build tools. The x64 guest recovered after Windows bugcheck `0x3B`. The SDK installer then returned `1618` while another installer was active. The verified portable x64 SDK completed the native build, and the desktop fixture passed.

## Remaining release gates

Verify packaged launch and shutdown with the standard desktop probe on x64 hardware. Run the remaining parts of the [Windows test matrix](TESTING.md) on both architectures with authorised guest and account sessions, including captions, ads, resume and presentation. Verify Narrator, Snap, DPI, locale loading and performance, and capture real screenshots. Choose the production publisher, verify signatures and test clean installation, upgrades and uninstall with the [release procedure](RELEASE.md). See [Known limitations](KNOWN_LIMITATIONS.md) for the current PiP, media session and automatic update boundaries.

## Changed files

- `.codex/environments/environment.toml`
- `.github/workflows/windows-ci.yml`
- `CONTRIBUTING.md`
- `README.md`
- `Shared/Schemas/library-backup.schema.json`
- `Shared/TestFixtures/Library/macos-v1.json`
- `Shared/TestFixtures/Library/macos-v2.json`
- `Shared/TestFixtures/Library/macos-v3.json`
- `Shared/TestFixtures/Library/windows-v3.json`
- `Tests/TubiDeskTests/SharedBackupFixturesTests.swift`
- `Windows/.gitignore`
- `Windows/Directory.Build.props`
- `Windows/TubiDesk.Windows.sln`
- `Windows/global.json`
- `Windows/packaging/THIRD-PARTY-NOTICES.txt`
- `Windows/scripts/package.ps1`
- `Windows/scripts/test.ps1`
- `Windows/scripts/validate-resources.py`
- `Windows/src/TubiDesk.Core/Catalogue.cs`
- `Windows/src/TubiDesk.Core/LibraryBackup.cs`
- `Windows/src/TubiDesk.Core/LibraryModels.cs`
- `Windows/src/TubiDesk.Core/LibraryQueries.cs`
- `Windows/src/TubiDesk.Core/TitleDetails.cs`
- `Windows/src/TubiDesk.Core/TubiDesk.Core.csproj`
- `Windows/src/TubiDesk.Infrastructure/AtomicFile.cs`
- `Windows/src/TubiDesk.Infrastructure/CategoryDirectory.cs`
- `Windows/src/TubiDesk.Infrastructure/GitHubUpdates.cs`
- `Windows/src/TubiDesk.Infrastructure/HttpBodies.cs`
- `Windows/src/TubiDesk.Infrastructure/ImdbRatings.cs`
- `Windows/src/TubiDesk.Infrastructure/LibraryStore.cs`
- `Windows/src/TubiDesk.Infrastructure/LocalSettings.cs`
- `Windows/src/TubiDesk.Infrastructure/PublicTitleLookup.cs`
- `Windows/src/TubiDesk.Infrastructure/TmdbRatings.cs`
- `Windows/src/TubiDesk.Infrastructure/TubiDesk.Infrastructure.csproj`
- `Windows/src/TubiDesk.Windows/App.xaml`
- `Windows/src/TubiDesk.Windows/App.xaml.cs`
- `Windows/src/TubiDesk.Windows/Assets/Square150x150Logo.png`
- `Windows/src/TubiDesk.Windows/Assets/Square44x44Logo.png`
- `Windows/src/TubiDesk.Windows/Assets/Square44x44Logo.targetsize-256.png`
- `Windows/src/TubiDesk.Windows/Assets/StoreLogo.png`
- `Windows/src/TubiDesk.Windows/Assets/TubiDesk.ico`
- `Windows/src/TubiDesk.Windows/Browser/Autoplay.js`
- `Windows/src/TubiDesk.Windows/Browser/Metadata.js`
- `Windows/src/TubiDesk.Windows/Browser/MyList.js`
- `Windows/src/TubiDesk.Windows/Browser/Playback.js`
- `Windows/src/TubiDesk.Windows/Browser/Presentation.js`
- `Windows/src/TubiDesk.Windows/Browser/WebSession.cs`
- `Windows/src/TubiDesk.Windows/DeskCommands.cs`
- `Windows/src/TubiDesk.Windows/DeskServices.cs`
- `Windows/src/TubiDesk.Windows/LibraryPages.cs`
- `Windows/src/TubiDesk.Windows/MainWindow.xaml`
- `Windows/src/TubiDesk.Windows/MainWindow.xaml.cs`
- `Windows/src/TubiDesk.Windows/Package.appxmanifest`
- `Windows/src/TubiDesk.Windows/SettingsAndPlayer.cs`
- `Windows/src/TubiDesk.Windows/Strings/en-CA/Resources.resw`
- `Windows/src/TubiDesk.Windows/Strings/en-GB/Resources.resw`
- `Windows/src/TubiDesk.Windows/Strings/en-US/Resources.resw`
- `Windows/src/TubiDesk.Windows/Strings/es/Resources.resw`
- `Windows/src/TubiDesk.Windows/Strings/fr/Resources.resw`
- `Windows/src/TubiDesk.Windows/TubiDesk.Windows.csproj`
- `Windows/src/TubiDesk.Windows/app.manifest`
- `Windows/tests/TubiDesk.Core.Tests/LibraryContractTests.cs`
- `Windows/tests/TubiDesk.Core.Tests/TubiDesk.Core.Tests.csproj`
- `Windows/tests/TubiDesk.Integration.Tests/LivePublicServicesTests.cs`
- `Windows/tests/TubiDesk.Integration.Tests/LocalServicesTests.cs`
- `Windows/tests/TubiDesk.Integration.Tests/TubiDesk.Integration.Tests.csproj`
- `Windows/tests/TubiDesk.UI.Tests/DesktopSmoke.ps1`
- `Windows/tests/TubiDesk.UI.Tests/MsixUpgrade.ps1`
- `Windows/tests/TubiDesk.UI.Tests/Smoke.ps1`
- `Windows/tests/browser.test.cjs`
- `docs/platform-parity/FEATURE_MATRIX.md`
- `docs/platform-parity/SHARED_DATA_CONTRACTS.md`
- `docs/windows/BUILD.md`
- `docs/windows/FEATURE_PARITY.md`
- `docs/windows/KNOWN_LIMITATIONS.md`
- `docs/windows/PROGRESS.md`
- `docs/windows/RELEASE.md`
- `docs/windows/TESTING.md`
- `script/build_and_run.ps1`
