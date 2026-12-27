# Windows feature parity

Reference: `origin/main` at `d646a8836ef2ccd09da811bf5741b60ef3a5be34` (macOS 1.17.1). Paths in the macOS column are relative to `Sources/TubiDesk`. Uncommitted Floating Player and resume diagnostic changes in other checkouts are outside this baseline.

| Behaviour | macOS source and regression coverage | Windows equivalent and acceptance check |
| --- | --- | --- |
| Discover artwork, Home, Films, TV Shows, horror, cult classics, thrillers, sci-fi thrillers | `Views/DiscoverView`, `Site/TubiSite`, `TubiResources`; Site and Resources tests | Native Discover page and same region-neutral routes; check images, route and keyboard focus |
| All Categories, section names, filter, refresh and failure fallback | `Site/TubiCategoryDirectory`, `Views/DiscoverView`; CategoryDirectory tests | Native filterable category index with validated category links; verify in supported markets |
| Search, Open Tubi Link, Back, Forward, Reload, Open in Browser | `Site/TubiSite`, `Site/TubiBrowser`, `Views/DeskWindow`, `TubiDeskApp`; Site tests | Persistent WebView2 plus native commands; test path encoding, redirects, error recovery and browser hand-off |
| Account, sign in/out, Tubi List & History, persistent session | `Site/TubiBrowser`, `Views/DeskWindow` | WebView2 user data folder; verify guest and authorised account separately |
| Tubi film Add to My List makes a local copy | `Site/TubiMyListBridge`, `Views/DeskWindow`; TubiMyList tests | Scoped top-document bridge; verify signed-out prompt, signed-in list and local save |
| Title identity, title toolbar, year, duration, IMDb ID, trailers | `Site/TubiTitleDetails`, `Site/TubiSite`, `Views/DeskWindow`; TitleDetails and Site tests | Read bounded public page metadata; match identity before applying results; verify navigation races and trailers |
| Watchlist, Favourites, watched/unwatched, collections, many-to-many membership and removal | `Library/LibraryStore`, `Views/LibraryView`; Library tests | Native lists and context menus backed by atomic library state; verify duplicate IDs and removal side effects |
| Watchlist title search, unwatched, type, collection, decade, minimum IMDb, maximum runtime | `Library/WatchlistOptions`, `Views/LibraryView`; Library tests and watchlist smoke helper | Composable filters, rounded-up runtime, missing-value exclusions; test combinations |
| Date Added, Release Year, Shortest First, IMDb, TMDB | `Library/WatchlistOptions`; Library tests | Missing metadata sorts last; date descending then ID breaks ties |
| Saved View create, rename, update, delete, pin, restore, collection rename/delete | `Library/LibraryStore`, `Views/LibraryView`, `Views/DeskWindow`; Library and LibraryBackup tests | Stable GUIDs, native pin commands and sidebar entries; verify collection deletion clears just that filter |
| Quick Open, name/year token matching, title/collection/view groups, keyboard bounds | `Library/QuickOpenSearch`, `Views/QuickOpenPanel`; QuickOpenSearch tests | Ctrl+K, native searchable dialogue, arrows, Enter and Escape |
| Pick for Me, another result, Double Feature time budget, preview and queue both | `Library/WatchlistOptions`, `Library/DoubleFeature`, `Views/DoubleFeaturePicker`; DoubleFeature tests | Native dialogues; reuse current filters; test exact time budgets and exclude watched and unknown-runtime films |
| Watch Next add/save and add, remove, reorder, total known film runtime, open next, mark watched/remove, undo | `Library/LibraryStore`, `Views/WatchNextView`, `Views/DeskWindow`; Library and LibraryBackup tests | Ordered ID list, single-operation completion with diary record and one-step undo; opening preserves membership |
| Viewing Diary, month grouping, rewatch, edit, remove, undo, reopen, retain after title deletion | `Library/ViewingDiaryEntry`, `Library/LibraryStore`, `Views/ViewingDiaryView`; ViewingDiary tests | Stable GUID and UTC instant with local presentation; validate gaps/ambiguity at daylight-saving transitions |
| Continue Watching, remaining time, progress, clear, Watchlist/Watch Next resume, retry after Tubi error | `Library/ContinueWatchingStore`, `Site/TubiBrowser`, `Site/TubiPlayback`, `Views/ResumeControls`; ContinueWatching, FilmResumeAutoplay and RetryResume tests | Separate position store for films and episodes; require a verified timeline, canonical ID and duration; show episode numbers when supplied |
| Embedded player, autoplay, captions, play/pause, mute, volume | `Site/TubiWebView`, `Site/TubiAutoplayGuard`, `Site/TubiBrowser`; PlaybackPreferences and FilmResumeAutoplay tests | Tubi player in WebView2; confirm actual player behaviour in Windows and resume selection |
| Theatre, full screen, Picture in Picture, Floating Player, restore | `Site/TubiPlayerPresentation`, `Site/TubiBrowser`, `Views/BrowserPane`; PlayerPresentation tests and guest smoke | Reuse WebView2 across layout and presenter changes; verify CompactOverlay and PiP separately |
| IMDb title matching, automatic/manual refresh, cache, ratings links, attribution | `Ratings/IMDbRatings`, `Ratings/FilmRatings`, `Views/RatingsSettings`, `Views/TitleRatingLinks`; FilmRatings tests | Download official basics/ratings independently of UI; validate corrupt input and atomic replacement |
| TMDB film/series/episode matching, cache, validate token, connect/disconnect, attribution | `Ratings/TMDBRatings`, `Ratings/FilmRatings`, `Views/RatingsSettings`; FilmRatings tests | Protect token with Windows user credential protection; verify API errors and cache expiry |
| Backup export and import preview, legacy versions, merge and repeat imports | `Library/LibraryBackup`, `Library/LibraryStore`, `Views/LibraryBackupPreview`; LibraryBackup tests | Native pickers, shared JSON, preview and atomic commit; exercise actual Swift and .NET codecs both ways |
| Settings, app menu, credits, theme, window handling | `TubiDeskApp`, `Views/DeskTheme`, `Views/PlaybackSettings`, `Views/RatingsSettings`, `Config/Info.plist` | Native settings, system/light/dark, persisted bounds, keyboard menus and Windows About |
| French, Spanish, US English, base UK English | `Config/Localizations` and base SwiftUI text | WinUI resources, system/application preference, add Canadian English per brief; check labels and format in each locale |
| Check for updates, fallback on GitHub rate limits, configurable Sparkle | `Updates/AppUpdates`, `Updates/GitHubUpdates`; GitHubUpdates tests | Check for a stable Windows MSIX or portable ZIP for the running architecture and open the release page. Automatic installation requires authenticated update infrastructure |
| Release, notices, application identity and QA | `Makefile`, macOS scripts, `.github/workflows`, `Config`; release ZIP and upgrade checks | Separate x64 and ARM64 builds, package inspection, checksums, signed install/upgrade/uninstall evidence |
| Native accessibility, active keyboard commands, resilient window layout | `TubiDeskApp`, `Views`, guest accessibility helpers | Narrator, high contrast, keyboard, touch, Snap, DPI and monitor checks in Windows |

The macOS audit found no local artwork or numeric score fields in the portable format. TMDB and IMDb scores are resolved through ratings services. The backup persists IMDb title IDs and film runtimes. Continue Watching and account history are separate datasets. The macOS source includes automatic local saving from Tubi's My List action, retries through internal Tubi errors, and queue completion undo that removes its diary record.

## Settings parity

| macOS setting or source | macOS default | Windows mapping | Acceptance check |
| --- | --- | --- | --- |
| `autoplayEnabled` | False | Autoplay preference applied to embedded playback | New profile, manual play and persisted toggle |
| `automaticallyUpdatesIMDb` | True | IMDb automatic refresh setting | Stale and fresh dataset cases |
| TMDB Keychain item | Empty | User-protected Windows credential | Connect, validate, restart, disconnect |
| Sparkle `SUEnableAutomaticChecks` / automatic downloads | Conditional on a signed Sparkle build and feed | Manual stable Windows release check; authenticated self-installation remains separate | Wrong platform, architecture, prerelease and rate-limited requests |
| Preferred system language | OS preference | Windows preference or in-app override | Five resource variants and restart |
| SwiftUI preferred appearance | Dark | System, Light or Dark | System change and high-contrast mode |
| Main window and sidebar | 1160 × 780, standard browser mode | Persist standard bounds and selected theme; transient player presentation | Close, reopen, disconnected monitor and DPI change |

## Implementation status

| Area | Windows implementation | Current evidence | Remaining gate |
| --- | --- | --- | --- |
| Discover, categories, navigation, account, My List, title commands | WinUI sidebar, menus and title toolbar, HtmlParser directory, single WebView2 profile, scoped bridge | Public category request passed again from macOS. Permitted routes and title metadata fixtures passed. The native x64 Trailer command opened the expected clips and played the available clip | Verify sign-in/out, persisted account sessions and live My List |
| Trailer unavailable feedback | Native WinUI warning and SwiftUI banner use the same detector for the selected trailer’s Tubi badge | macOS VoiceOver, Windows ARM64 Narrator and [Windows x64 Narrator](#live-windows-x64-narrator-verification-20-december-2026) passed. The unavailable warning was announced once and cleared on navigation. The playable trailer played without a new warning | — |
| Watchlist, Favourites, Collections, filters, sorting, Saved Views, Quick Open, Pick and Double Feature | Immutable snapshot, atomic local store and native commands | Offline library and matching tests passed. The probe on each architecture found the Watchlist and its accessible fixture title | Verify native context menus, selection, filters and Saved Views |
| Watch Next and Diary | Ordered ID list, title/collection invariants, completion and diary edits with undo | Local persistence, atomic failure and undo, rewatches, historical records and backup merge tested. The probe on each architecture found the queued fixture | Verify the native calendar, daylight-saving behaviour and focus |
| Continue Watching, Autoplay and Retry Resume | Separate position store for films and episodes, verified duration and identity, visible-player sampling and one scoped autoplay retry | Offline position, route and browser fixture tests passed. Both probes found the fixture, and a live film on both architectures recorded and resumed a position through Continue Watching. Live x64 and ARM64 trailer playback preserved the position file and created no trailer entry | Verify ad transitions, Watchlist and Watch Next resume, and Tubi error redirects |
| Presentation | One WebView2 surface, in-page Theatre, AppWindow FullScreen and CompactOverlay, PiP request where Chromium allows | Managed API type-check and source checks passed. Live Theatre Mode transitions and English captions passed in the [ARM64 guest](#live-theatre-mode-on-macos-and-windows-arm64-25-december-2026) and [emulated x64 guest](#live-theatre-mode-on-windows-x64-26-december-2026). The [ARM64 caption check](#live-english-captions-on-windows-arm64-20-december-2026) also covered seeking and disabling captions. | Native full screen, CompactOverlay topmost behaviour, PiP, hardware-dependent playback and captions on hardware-accelerated x64 |
| IMDb and TMDB | Dataset cache and integrity checks, rating matcher and API cache, Windows user-protected credentials | Live IMDb download/reopen and offline TMDB matching passed | Real credential lifecycle and authenticated TMDB request from Windows |
| Portable backups | Versions 1–3, native pickers, preview, conflict resolution and atomic merge | Actual Swift-to-.NET and .NET-to-Swift codec tests passed | Native pickers and import preview accessibility |
| Preferences and localisation | WinUI controls, persisted app settings and five PRI resource variants | Settings round-trip and resource key/format validation passed | Native resource loading, visual language pass, Narrator, multi-monitor and DPI |
| Release selection, MSIX and CI | Architecture-specific update check, two runner jobs, packaging, signature inspection and checksums | Offline update selection and NuGet audit passed. Both architectures’ development packages passed SignTool and completed the lifecycle in the initial run. The unchanged x64 lifecycle also passed with ReadyToRun packages in the Mac VM using a 1 GiB QEMU translation cache. [Live v1.19.2 update discovery](#version-1192-update-discovery-19-december-2026) passed on macOS and both Windows architectures | Verify on x64 hardware and verify production signing |

## Windows 11 execution status

Two private QEMU guests ran headlessly on the Apple silicon development Mac. ARM64 uses Hypervisor Framework acceleration, and x64 uses QEMU software emulation. Both booted Microsoft Windows 11 26H2 installation media with a virtual TPM 2.0. These environments exercise the target CPU and OS architecture. Playback performance and GPU-dependent behaviour need separate hardware verification.

| Check, 7–8 December 2026 | x64 | ARM64 |
| --- | --- | --- |
| Windows 11 guest setup | Windows 11 Enterprise Evaluation 26H2, build 26300.9457, booted to the desktop from the guest NVMe disk. | Windows 11 Pro 26H2, build 26300.9457, reached the desktop with Secure Boot firmware and a virtual TPM using UTM’s QEMU build. |
| Native WinUI compile | Passed the WinUI Debug build with the portable x64 .NET SDK 10.0.402. Zero warnings and errors. | Passed the WinUI Debug build with .NET SDK 10.0.402. Zero warnings and errors. |
| Desktop UI Automation | Passed Discover, Watchlist, Watch Next and Continue Watching with the fixture profile. | Passed the same fixture. |
| Tubi video playback | Passed guest film playback and local resume in WebView2. The timeline advanced from 75.0 s to 99.0 s at 854 × 480. The software-emulated session reported 154 additional dropped frames over that interval. Continue Watching saved approximately 105 s, and playback reopened and advanced from the saved position. | Passed guest film playback and local resume in WebView2. The timeline advanced from 30.2 s to 50.4 s at 854 × 480 with zero reported dropped frames. The title recorded a position in Continue Watching and resumed from it. |
| Signed MSIX installation | Passed. Windows registered signed 1.17.1.0 and launched the accessible fixture. The package was built and signed on ARM64 Windows after the x64 guest restarted during packaging. | Passed. Windows registered the signed development package 1.17.1.0 and launched the accessible fixture. |
| Signed MSIX upgrade | Passed with a longer window-creation deadline in the emulated guest. Signed 1.17.2.0 upgraded in place, preserved all three saved-data hashes and relaunched the accessible fixture. | Passed. Signed 1.17.2.0 upgraded in place, preserved library, settings and playback-position file hashes, and relaunched the fixture. |
| Signed MSIX uninstall | Passed. The x64 test package registration was removed. | Passed. The ARM64 test package registration was removed. |

Both architecture pairs passed SignTool trust verification with isolated development certificates. Each upgrade package used the same source with a higher manifest version. The final x64 run allowed 120 seconds for window creation in a guest-only copy of the probe. The final run recorded no forced exits. Earlier runs reported app-close failures and the standard 30-second window-creation timeout. The repository probe retains its standard deadline. See [Progress](PROGRESS.md) for the test totals and [Testing](TESTING.md) for the executable checks.

## Hardware-accelerated Windows 11 x64 retest

The 8 December 2026 retest stayed on the development Mac. The local preflight matched the signed x64 packages to their SHA-256 files and verified the x64 executables, development signer and worktree build inputs. Hardware results still require an isolated Windows 11 x64 desktop on Intel or AMD hardware.

| Check | Status | Evidence to record on the target desktop |
| --- | --- | --- |
| Signed MSIX install, upgrade and uninstall | NOT RUN | Run the standard repository probe with versions 1.17.1.0 and 1.17.2.0. Record both accessible launches, preserved data hashes and removal of the test registration. |
| Live playback performance | NOT RUN | Record the Windows and WebView2 versions, graphics adapter, decode acceleration, playback resolution, and total and dropped frames over a measured interval in the signed-out catalogue. |
| Live captions | NOT RUN | Select captions on a title with an available track. Verify visible cue text during playback and after a seek, then verify that turning captions off hides the cues. |

## Mac-local x64 retest, 8 December 2026

- **Standard signed MSIX probe.** The Windows 11 26H2 guest confirmed that both probe scripts matched the worktree hashes. Signed 1.17.1.0 registered. The probe ended with its app-close error before the upgrade. After cleanup, Windows reported zero Tubi Desk registrations and the temporary signing certificate was absent. The follow-up below records what happened before the app-close error.
- **Live playback performance in software emulation.** *Invasion of the Body Snatchers* (1978) played in the signed-out UK catalogue. WebView2 reported 854 × 480 and no media errors. Over 22.7 s of wall time, the film advanced from 55.7 s to 78.1 s and the player counted 216 dropped frames out of 535. The guest used the Microsoft Basic Display Adapter. WebView2 reported Edge major version 152.
- **Live captions.** The Tubi player offered English and Español. English cues rendered during playback and after seeking with the timeline. Selecting Off hid the cue on the same paused scene. Spanish cue rendering was not checked.

### x64 launch and close diagnosis

A diagnostic copy of the probe exposed the error that preceded cleanup. The packaged process had no main window after the 30-second launch allowance. `CloseMainWindow()` returned false, and the five-second wait failed because the process had received no close message. The cleanup exception replaced the launch exception in the standard probe. With a window present, the original and instrumented packages closed in 2.6 s and 2.0 s respectively. The instrumented app completed its managed cleanup in about 0.12 s. Windows also logged an access violation in a separate PowerShell probe process in the earlier emulation configuration.

A second run used the original signed packages and the verified repository probe on QEMU 11.1.4 with four Haswell-v2 vCPUs and a 256 MiB translation cache. It returned the same app-close error before the upgrade completed. The probe retained its 30-second window-creation deadline and five-second close deadline.

A separately signed diagnostic build on QEMU 11.1.4 reached the app constructor 33.6 s after process creation and exposed a main window after 54.3 s. The window XAML initialised in 2.1 s. After the accessible fixture completed, the process closed normally in 3.25 s. This run timed startup separately and does not count as a pass of the standard lifecycle.

The Microsoft Defender performance recording showed a 124.4 s file scan of the newly staged diagnostic MSIX. The scan overlapped the entire 54.3 s launch. The recording also showed Defender scans of installed runtime and app assemblies during startup, including a 7.0 s trust check of `Microsoft.Windows.SDK.NET.dll`. These measurements describe the Mac VM.

Reusing the checksum-verified archives and waiting for Defender activity to settle before invoking the unchanged probe also returned the app-close error. Defender real-time protection stayed active. Cleanup confirmed zero package registrations, zero app processes and removal of the temporary signing certificate.

A comparison used temporary Defender exclusions for the two verified Tubi QA package installation folders in the disposable guest. The unchanged probe still returned the app-close error. Both exclusions were removed and real-time protection was confirmed active after the comparison.

The original pair and unchanged probe also failed after rebooting the guest at normal macOS scheduling priority. The preflight measured 5.95 s of Defender CPU time over 6.04 s at launch of the probe. That retest ended in **FAIL**. The earlier pass with the longer window-creation allowance is recorded separately.

### Startup changes and x64 retest

The native shell defers creation of the WebView2 control until the first browser visit and creates the shared HTTP client on first use. The package takes the WinUI component of Windows App SDK 2.7.0. The signed x64 baseline shrank from 93.7 MiB to 68.1 MiB and still carried the WinUI and .NET binaries. The ARM64 Release MSIX build and archive inspection also passed. The packaging environment lacks the optional symbol package tool.

Two runs of the unchanged x64 probe still reported the close error with the smaller package, even after Defender activity subsided. Separate measurements with the follow-up signed baseline found first-window times of 62.19 s while the ARM64 build guest was active and 43.60 s on a repeat. The repeat reached accessible Discover after 80.50 s. Both window measurements exceed the probe’s 30 s window-creation allowance.

The repeated diagnostic opened Browse Tubi and the public page rendered in the deferred WebView2 control. The document locator in the diagnostic did not return a matching UI Automation element. This is visual navigation evidence.

ReadyToRun precompiles the app, WinUI and Windows SDK managed assemblies for x64 Release MSIX builds. SignTool verified both x64 packages and the guest verified both archive and probe checksums. The unchanged lifecycle still failed on the 256 MiB translation cache. QEMU reported 22 additional translation-cache flushes over a 73 s interval during that run. Cleanup removed both the package registration and the temporary certificate.

#### Standard x64 lifecycle result

**PASS** on 8 December 2026. Windows 11 26H2 build 26300.9457 ran in QEMU 11.1.4 with four Haswell-v2 vCPUs and a 1 GiB translation cache. The same ReadyToRun package pair and probe hashes matched the earlier 256 MiB run. Defender real-time protection stayed active. The cache telemetry recorded eight flushes across the 160 s sample spanning the passing lifecycle.

| Check | Result |
| --- | --- |
| Signed install | 1.17.1.0 registered and opened the accessible test fixture within the standard launch allowance. |
| Signed upgrade | 1.17.2.0 upgraded in place. The library, settings and playback-position file hashes matched and the accessible fixture relaunched. |
| Normal close | Both app exits satisfied the unchanged probe’s five-second check. |
| Signed uninstall and cleanup | The probe reported `Uninstall passed`. Windows confirmed zero app registrations, zero app processes and removal of the temporary signing certificate. |

The passing configuration is the software-emulated x64 guest on the Mac. Physical x64 launch and GPU-dependent performance remain pending.

#### Five cold launches of signed x64 1.17.1.0, 8–9 December 2026

All five launches used the same ReadyToRun baseline as the passing lifecycle. The installed MSIX matched SHA-256 `8ec6131a6741413b514bdc5f525cbdd8f99887748157f5268a94a410376a006f`. Each run started with a clean Windows shutdown and a new QEMU process, retaining the package installation and fixture profile. The Mac ran QEMU 11.1.4 with four Haswell-v2 vCPUs, a 1 GiB translation cache and Windows 11 26H2 build 26300.9457. Microsoft Defender real-time protection was enabled for every run. Each launch began after Defender used less than one quarter of a CPU core over six seconds.

The first window is the signed process’s first visible main window handle. Accessible Discover is the point at which Windows UI Automation found the visible, enabled **Browse Tubi** button and the visible **Film Night** pinned collection. Shell-to-window and shell-to-Discover include the time Windows spent starting the registered package.

| Run | Guest boot (UTC) | Process to first window | Process to accessible Discover | Shell to first window | Shell to accessible Discover |
| --- | --- | ---: | ---: | ---: | ---: |
| 1 | 8 Dec 23:43:28 | 26.86 s | 39.01 s | 35.68 s | 47.83 s |
| 2 | 8 Dec 23:48:00 | 8.96 s | 17.86 s | 15.22 s | 24.11 s |
| 3 | 8 Dec 23:52:38 | 8.25 s | 19.33 s | 15.35 s | 26.43 s |
| 4 | 8 Dec 23:57:10 | 8.63 s | 18.80 s | 15.70 s | 25.88 s |
| 5 | 9 Dec 00:01:41 | 7.09 s | 17.65 s | 14.17 s | 24.73 s |
| Median | | **8.63 s** | **18.80 s** | **15.35 s** | **25.88 s** |

All five launches reached accessible Discover and closed normally. Run 1 had the longest times, with 35.68 s to the first window from the shell request and 26.86 s from process creation. These results describe the software-emulated x64 guest. The standard MSIX lifecycle result is recorded above.

#### Native Trailer command on signed x64 1.17.1.0

After the five timed launches, Windows UI Automation found and invoked the native **Trailer** button on the same installed package. The signed-out UK session opened each film through **Open Tubi Link**. A temporary guest-only WebView2 diagnostic verified the resulting Tubi page and sampled playback.

| Film | Trailer result |
| --- | --- |
| *Wynonna Earp: Vengeance* (2024) | **PASS.** The native button opened Tubi trailer `600016981`. With autoplay off, pressing the player’s **Play** control started the 90.09 s clip. Playback advanced from 5.55 s to 13.01 s with no media error. The player counted 179 additional frames, including 61 dropped frames in software emulation. The Continue Watching file hash stayed the same and there was no trailer entry. |
| *Invasion of the Body Snatchers* (1978) | **Navigation passed. Playback unavailable.** The native button opened Tubi trailer `480927`. Tubi displayed **Content Unavailable** and the page exposed no video element. |

#### Native unavailable-trailer feedback, 9 December 2026

Windows and macOS display **This trailer is currently unavailable on Tubi.** when the selected clip’s page shows Tubi’s unavailable badge. The shared detector confirms the trailer ID against the current and canonical URLs before reading the badge. The warning clears when navigating to another title.

Windows tests used a newly built and development-signed x64 ReadyToRun MSIX, version 1.17.1.0, SHA-256 `9d9adf6f1ba5b2c1111321c5c77d5e598e852310cc7ece429115a9a42380a8ed`. SignTool verified the package and the Mac guest verified its checksum before installation. The Windows 11 26H2 guest (build 26300.9457) used the 1 GiB QEMU translation cache with Defender active.

| Case | Signed Windows x64 result |
| --- | --- |
| *Invasion of the Body Snatchers* trailer `480927` | **PASS.** The native Trailer command opened the clip. Tubi reported **Content Unavailable** and exposed no video. Windows UI Automation read the native warning text. The warning cleared on opening the next film. |
| *Wynonna Earp: Vengeance* trailer `600016981` | **PASS.** The native Trailer command opened the playable 90.09 s clip. With autoplay off, manual Play advanced it from 4.09 s to 9.65 s, with video frames advancing and no media error. The native warning stayed absent. The Continue Watching file hash stayed the same. |

The ad-hoc signed macOS release bundle passed signature and resource verification. The Swift suite passed 124 tests, including both headless WebKit fixture cases and ordinary navigation to the same URL. The shared browser fixture suite passed seven tests, including the English, French and Spanish badge text.

#### Live macOS VoiceOver verification, 9 December 2026

The ad-hoc signed macOS 1.17.1 build 41 ran in an isolated ARM64 Tart clone on macOS 26.6.2 (25G83). Both films were opened in the app’s signed-out UK Tubi session and tested through its native **Trailer** button with VoiceOver active. The guest’s VoiceOver caption panel provided the announcement evidence.

| Case | macOS result |
| --- | --- |
| *Invasion of the Body Snatchers* trailer `480927` | **PASS.** The app banner displayed **This trailer is currently unavailable on Tubi.** The caption panel showed one warning sequence, first visible 2.66 s after selecting **Trailer**. The native banner cleared on **Back**. The caption panel retained the last spoken line until the next focus announcement. The trace captured 142 samples over 34.36 s. |
| *Wynonna Earp: Vengeance* trailer `600016981` | **PASS.** VoiceOver announced the trailer page. After pressing **Play**, the timeline advanced from 00:02 to 00:10 of the 01:30 clip. The native warning stayed absent and none of the 196 caption samples across 48.95 s contained the warning. |

#### Live Windows ARM64 Narrator verification, 9 December 2026

Windows 11 26H2 build 26300.9457 ran in the isolated ARM64 QEMU guest on the Mac with Defender real-time protection active. SignTool verified the development-signed ARM64 MSIX, version 1.17.1.0, SHA-256 `bde9ce45b2458b34c0485332159508a6e3e875c935663e54f5324ad7135435d6`. Both cases used the app’s native **Trailer** button and the signed-out UK Tubi catalogue. Narrator’s Speech Recap contained zero copies of the warning at baseline.

| Case | Signed Windows ARM64 result |
| --- | --- |
| *Invasion of the Body Snatchers* trailer `480927` | **PASS.** Tubi displayed **Content Unavailable** and exposed no video. Windows UI Automation read the native **This trailer is currently unavailable on Tubi.** warning. Speech Recap gained exactly one copy of that warning. The warning bar cleared when the next film opened. |
| *Wynonna Earp: Vengeance* trailer `600016981` | **PASS.** With autoplay off, pressing **Play** advanced the 90.09 s clip from 0.48 s to 6.54 s. WebView2 counted 146 additional video frames with zero dropped frames in that interval. The native warning stayed absent, Speech Recap gained no further copy of the warning through navigation and playback, and the Continue Watching hash matched. |

#### Live Windows x64 Narrator verification, 20 December 2026

The published v1.19.2 x64 portable ZIP matched its SHA-256, `8c6f24c1d03186f18f51fb98c3a6a5db7d06729b0147bce10fb51c08dd1af6de`. The app ran in the isolated Windows 11 26H2 guest, build 26300.9457, using QEMU software emulation on the Mac with Defender real-time protection active. Both cases used the native **Trailer** button in the signed-out UK catalogue with Narrator active.

| Case | Published Windows x64 result |
| --- | --- |
| *Invasion of the Body Snatchers* trailer `480927` | **PASS.** Tubi reported **Content Unavailable** and exposed no video. The native warning was visible and Speech Recap gained exactly one **This trailer is currently unavailable on Tubi.** announcement. The warning cleared on navigation to *Wynonna Earp: Vengeance*. |
| *Wynonna Earp: Vengeance* trailer `600016981` | **PASS.** With autoplay off, pressing **Play** advanced the 90.09 s clip from 0.65 s to 6.63 s, with video frames advancing and no media error. The native warning stayed absent and Speech Recap showed no additional trailer warning. |

The guest profile was restored. The local run directory is `~/.local/share/tubi-windows-validation/trailer-narrator-x64.09Onqh/`. See `NARRATOR-VERIFICATION.md`, the guest `evidence/report.json` and the baseline, unavailable and playable Speech Recap captures under `evidence/`.

## Version 1.18.0 release verification, 9 December 2026

Both final Windows ZIPs were built in the isolated ARM64 guest. Each archive matched its published SHA-256 and contained a native executable for its architecture. Each matching Windows 11 26H2 guest (build 26300.9457) launched the app directly from the verified ZIP extraction. Windows UI Automation found **Browse Tubi** and the fixture’s pinned **Film Night** view on both architectures. The x64 guest used software emulation on the Mac.

In the ARM64 portable build, the native warning appeared for unavailable trailer `480927` and disappeared when the next film opened. Trailer `600016981` played without a warning. WebView2 reported the 90.09 s video advancing from 0.14 s to 4.17 s, with 96 additional frames and zero dropped frames in that interval.

The x64 portable build confirmed both trailer cases on a repeat run after the first WebView2 diagnostic timed out. The native warning appeared for trailer `480927` and cleared on navigation. Trailer `600016981` played without a warning, advancing from 6.35 s to 13.54 s of the 90.09 s clip. WebView2 counted 173 additional video frames, including 61 dropped frames in software emulation.

The public Windows downloads are unsigned portable ZIPs. The signed MSIX results, Narrator and VoiceOver results above used development builds. The [Windows screenshots](../../README.md#windows-screenshots) show the 1.18.0 release build.

The final Developer ID-signed, notarised macOS ZIP passed Gatekeeper, ticket and packaged-resource verification. The isolated macOS 26.6.2 guest upgraded from the published 1.17.1 ZIP to 1.18.0 (build 42). It preserved saved titles, Favourites, Collections and watched status across upgrade and relaunch. The test restored the original guest library.

## Continue Watching series rows, 15 December 2026

Continue Watching groups episodes by their verified Tubi parent ID. Each episode retains its own position. The newest checkpoint is the default resume action, and other episodes remain selectable within the series row. A completed episode can offer **Open Next Episode** after the catalogue order, link and target have been verified. The action revalidates the target when opened. A successor with saved progress uses its own position. An unavailable listing leaves the existing checkpoints available.

The isolated guests used the UK catalogue and disposable progress fixtures. The completed *Degrassi High* S01:E01 record offered S01:E02 `200028792`. The unavailable *McLeod’s Daughters* listing offered **View Series**. The older Degrassi checkpoint retained its 165-second offset.

| Guest | Autoplay off | Autoplay on |
| --- | --- | --- |
| macOS 26.6.2 ARM64, Tart | The live page opened at 00:00. The progress file matched the seed before Play. One guest click on Play advanced the episode and saved 5 seconds. | The live page opened the same episode and saved 5 seconds without pressing Play. |
| Windows 11 ARM64, QEMU | The native WinUI row opened the verified target in a controlled WebView2 player. One Play click advanced the timeline to 7 seconds with zero seeks. | The same target advanced to 7 seconds with zero Play clicks and zero seeks. |
| Windows 11 x64, QEMU software emulation | The native WinUI row opened the verified target in a controlled WebView2 player. One Play click advanced the timeline to 7 seconds with zero seeks. | The same target advanced to 7 seconds with zero Play clicks and zero seeks. |

Windows used the live catalogue to verify the successor before the WebView2 test supplied its controlled playback page. macOS exercised live Tubi playback and restored the original guest library and Autoplay preference.

### Screen reader and keyboard verification

The isolated macOS 26.6.2 ARM64 and Windows 11 ARM64 guests used a disposable Degrassi High profile with a saved episode and distinct checkpoints for two other episodes. **Mark Episode Finished** triggered the live lookup for S01:E02. The checks kept the 165-second checkpoint for S02:E17.

| Guest | Keyboard access | Focus and speech |
| --- | --- | --- |
| macOS with VoiceOver | Tab reached **Other episodes in progress**, Space expanded it, and Tab reached S02:E17. Shift-Tab returned from that episode to the disclosure. | Keyboard focus stayed on the same series button as its label changed from **Resume** to **Open Next Episode**. VoiceOver captions showed the disclosure, the alternate episode title and the updated action. |
| Windows 11 ARM64 with Narrator | Tab reached **Actions for Degrassi High**. The arrow keys opened **Other episodes in progress** and reached the alternate episode’s **Resume on Tubi** command. | Focus stayed on **Actions for Degrassi High** when the menu closed and the catalogue updated. A second run kept focus on the primary button across the **Resume on Tubi** to **Open Next Episode** change. Speech Recap recorded the disclosure, the alternate episode and the updated primary action. |

SwiftUI now keeps the primary button’s identity across label changes. WinUI updates the existing Continue Watching list items and action controls when catalogue results arrive.

## Continue Watching library backups, 15 December 2026

Local development builds used the shared backup fixtures and separate guest test data. Tab reached the unchecked export option in both guests, and Space selected it. Each guest wrote a v4 JSON file with three progress records. The restore kept the destination film at 130 seconds and replaced the selected episode’s position and duration with 180 and 1,889 seconds. The finished episode adopted the backup’s dismissed state.

| Guest | Keyboard and screen reader | Restore result |
| --- | --- | --- |
| macOS 26.6.2 ARM64, Tart and VoiceOver | Tab reached the conflicts disclosure and the individual episode choice. VoiceOver captions identified the checked export option and spoke **Use Backup Position** with the time. After restore, VoiceOver identified **Done**, which had keyboard focus. | A progress-only backup applied through **Restore Continue Watching**. A separate **Merge Library** run preserved the restored progress. A version 3 file opened the library-only preview. |
| Windows 11 ARM64 build 26300, QEMU and Narrator | Tab and Space reached the conflicts and the episode choice. Narrator Speech Recap recorded the export option before and after selecting it, both checkpoint choices, and **Continue Watching restored**. | Restoring progress wrote only the progress file and moved focus to **Merge Library**. Merging the library added three titles and moved focus to **Done**. The development app used a dedicated test profile. |

The macOS guest library was restored after verifying its saved file hashes. Both guests were stopped after testing.

## Version 1.19.0 update discovery, 16 December 2026

**Check for Updates** in each published v1.18.2 build offered v1.19.0. **View on GitHub** opened the tagged release in the active guest browser. Each guest downloaded the ZIP for its architecture. Its SHA-256 matched the published checksum file and the approved release hash. Each ZIP contained a v1.19.0 executable for the expected architecture. [Tubi Desk v1.19.0 release](https://github.com/wwessex/Tubi-Desk/releases/tag/v1.19.0)

The evidence paths below are relative to the local run directory, `~/.local/share/tubi-windows-validation/post-release-1.19.0.uRRW2S/`. The run summary is `POST-RELEASE-VERIFICATION.md`.

| Isolated guest | Published v1.18.2 baseline | Update discovery | Verified ZIP and SHA-256 | Guest evidence |
| --- | --- | --- | --- | --- |
| macOS 26.6.2 Apple silicon, Tart | Build 44 | **PASS.** The selected Safari tab reached the exact v1.19.0 release URL. | `Tubi-Desk-1.19.0-macOS-arm64.zip`<br>`c8b318a08a57c9221bd3ef016c0068cb335f71dfb16c7c1742d240ee5fb5bf62` | `qa/upgrade-smoke-x23zrycx/report.json`, `evidence/mac-smoke.log`, `evidence/mac-download.log` |
| Windows 11 26H2 build 26300.9457, QEMU x64 software emulation | x64 portable ZIP | **PASS.** Edge rendered v1.19.0 at the exact release URL. | `Tubi-Desk-1.19.0-windows-x64.zip`<br>`094e93f9b31a5da7ac0b1db0f04ed200ce801b14cd5ad7d9bf20bac4a703b830` | `evidence/x64-report.json`, `evidence/x64-alert.png`, `evidence/x64-browser.png` |
| Windows 11 26H2 build 26300.9457, QEMU ARM64 virtualisation | ARM64 portable ZIP | **PASS.** Edge rendered v1.19.0 at the exact release URL. | `Tubi-Desk-1.19.0-windows-arm64.zip`<br>`ab22efde181ffb7b0bdeaf603c047684678d3a9b9dfb8c38c267fe4ca2f68caa` | `evidence/arm64-report.json`, `evidence/arm64-alert.png`, `evidence/arm64-browser.png` |

The macOS accessibility press reported an error as Safari took focus. The harness confirmed the release URL in Safari’s selected tab. The macOS library and both Windows profiles were restored, and all three guests were shut down.

## Version 1.19.2 update discovery, 19 December 2026

**Check for Updates** in each published v1.19.1 build offered v1.19.2. **View on GitHub** opened the exact tagged release in the active guest browser. Each guest downloaded the ZIP for its architecture and matched its SHA-256 to both the published checksum file and the approved release hash. The macOS ZIP contained an ARM64 executable and bundle version 1.19.2 build 47. Each Windows ZIP contained the native executable for its architecture with product version 1.19.2. [Tubi Desk v1.19.2 release](https://github.com/wwessex/Tubi-Desk/releases/tag/v1.19.2)

The evidence paths below are relative to the local run directory, `~/.local/share/tubi-windows-validation/post-release-1.19.2.ZyGAE5/`. The run summary is `POST-RELEASE-VERIFICATION.md`.

| Isolated guest | Published v1.19.1 baseline | Update discovery | Verified ZIP and SHA-256 | Guest evidence |
| --- | --- | --- | --- | --- |
| macOS 26.6.2 Apple silicon, Tart | Build 46 | **PASS.** Safari’s selected tab opened the v1.19.2 release. | `Tubi-Desk-1.19.2-macOS-arm64.zip`<br>`514ecc7a399c2d28900074e38c54abbbc2627ef0fafaa0f72f6e33e7afcf81a7` | `qa/upgrade-smoke-81jlw6g0/report.json`, `evidence/mac-smoke.log`, `evidence/mac-download.log` |
| Windows 11 26H2 build 26300.9457, QEMU x64 software emulation | x64 portable ZIP | **PASS.** Edge rendered v1.19.2 at the exact release URL. | `Tubi-Desk-1.19.2-windows-x64.zip`<br>`8c6f24c1d03186f18f51fb98c3a6a5db7d06729b0147bce10fb51c08dd1af6de` | `evidence/x64-report.json`, `evidence/x64-alert.png`, `evidence/x64-browser.png` |
| Windows 11 26H2 build 26300.9457, QEMU ARM64 virtualisation | ARM64 portable ZIP | **PASS.** Edge rendered v1.19.2 at the exact release URL. | `Tubi-Desk-1.19.2-windows-arm64.zip`<br>`d03fb61d4519491a85535d4f37ee9caddaa45e4b448d4803c3e73476b01ce0d8` | `evidence/arm64-report.json`, `evidence/arm64-alert.png`, `evidence/arm64-browser.png` |

Safari took focus during the macOS accessibility press. The harness confirmed the exact release URL in the selected tab. The macOS library and both Windows profiles were restored, and all three guests were shut down.

## Live English captions on Windows ARM64, 20 December 2026

The published v1.19.2 ARM64 portable build passed in the isolated Windows 11 26H2 guest, build 26300.9457, using QEMU hardware virtualisation on the Mac and WebView2 `159.0.4402.55`. The guest verified the ZIP’s SHA-256 and ARM64 executable before launching the app. The test used the live UK catalogue while signed out and played *Invasion of the Body Snatchers* (1978) through the embedded Tubi player.

| Check | ARM64 result |
| --- | --- |
| English captions enabled | **PASS.** The Tubi player marked **English** as selected. English cues were visible during playback, including at 09:40. |
| Captions after seeking | **PASS.** A timeline seek moved playback from about 10:01 to 20:44. English dialogue was visible at 21:02 without reselecting the track. |
| Captions disabled | **PASS.** Selecting **Off** hid the visible cue on the same paused scene at 21:23.62. WebView2 reported the same playback position and video frame count before and after. |

The guest profile was restored. The local run directory is `~/.local/share/tubi-windows-validation/live-captions-arm64.IyK43T/`. See `CAPTIONS-VERIFICATION.md`, the guest `evidence/guest-report.json`, and the English selection, post-seek and paired paused-frame captures under `evidence/`.

## Live Theatre Mode on macOS and Windows ARM64, 25 December 2026

Local Tubi Desk 1.19.3 builds from `CC/tubi-theatre-overlay`, based on `04dff2a`, played the same episode in signed-out sessions in both isolated guests. The macOS candidate was build 49. The Windows candidate was a native WinUI Debug build published for `win-arm64` with .NET SDK 10.0.402. [Jiya Kapur Films S01:E03, *Dogsitter: The Beginning*](https://tubitv.com/tv-shows/200439383/s01-e03-dogsitter-the-beginning-horror-short-film)

| Guest | Overlay and player controls | Playback across transitions |
| --- | --- | --- |
| macOS 26.6.2 (25G83), Apple silicon Tart | Site navigation and episode details disappeared in Theatre Mode and returned on exit. On-screen Play and Pause worked. An English caption rendered at 01:27, and English stayed selected after exit. The forward seek passed through Accessibility. The scripted pointer attempt did not seek. | In the 1024 × 682 point split layout, the playhead advanced from 02:07 to 02:11 on entry and from 03:20 to 03:23 on exit. |
| Windows 11 26H2 (26300.9457), QEMU ARM64, 800 × 600 | Site navigation, episode details and tabs disappeared in Theatre Mode and returned on exit. Clicks on Play, Pause and Forward 30 seconds worked. An English caption rendered at 01:28. The caption menu closed while Theatre Mode stayed active after Restore Window moved into a separate row above the player. | The playhead advanced from 2.576 s to 4.271 s on entry and from 97.767 s to 99.466 s on exit. The decoded-frame count increased across both transitions, and the samples reported no pause or seek. |

Both guests were shut down after testing. Host audio pass-through was disabled. These checks cover local development builds. Final distribution packages remain to be verified.

The local reports, screenshots and playback samples are under `dist/guest-theatre.4V3yWI/` and `dist/guest-theatre-arm64.EdmPsa/` in the Theatre Mode worktree. Each run contains `VERIFICATION.md`.

## Live Theatre Mode on Windows x64, 26 December 2026

The isolated QEMU x64 guest ran Windows 11 26H2 (26300.9457) at 1280 × 800. The WinUI 1.19.3 Debug app was built from commit `8a6b41a` for `win-x64` with .NET SDK 10.0.402. The executable identified as AMD64 and the bundled presentation script matched the commit. The run used a disposable, signed-out WebView2 profile. [Jiya Kapur Films S01:E03, *Dogsitter: The Beginning*](https://tubitv.com/tv-shows/200439383/s01-e03-dogsitter-the-beginning-horror-short-film)

| Check | Result |
| --- | --- |
| Overlay | **Pass.** Entering Theatre Mode from the native Playback menu hid the site navigation, episode details and episode tabs. Restore Window returned them to the browsing layout. |
| Caption menu and playback controls | **Pass.** Pause held playback at 56.712 s. The caption menu opened, accepted **English**, and closed via the captions button while Theatre Mode stayed active. Play resumed, an English caption rendered at about 01:27, and English captions were still visible on returning to browsing. |
| Playback on entry | **Pass.** The playhead advanced from 21.410 s to 24.040 s and WebView2's total video frame count rose from 521 to 582. |
| Playback on exit | **Pass.** The playhead advanced from 175.934 s to 185.445 s and the total video frame count rose from 4,228 to 4,456. |

The episode and document stayed the same across both transitions. The WebView2 samples reported no pause or seek during either transition. The emulated renderer dropped frames, and the exit samples had a 14-second gap. These results confirm playback position advanced across each change. Frame pacing on physical x64 hardware and the final distribution packages remain to be verified. Host audio pass-through was disabled.

The local report, screenshots and WebView2 samples are under `dist/guest-theatre-x64.MYHDQ7/` in the Theatre Mode worktree. See `VERIFICATION.md`.

### Physical Windows x64 release candidate

**Physical playback not run (26 December 2026).** No accessible physical Windows x64 QA session was available for the staged `8a6b41a` ZIP. The overlay, English caption menu and playback continuity on entry and exit remain pending on physical hardware.

The 1.19.3 Windows x64 Release ZIP built directly from `8a6b41a` is staged under `~/.codex/tubi-desk-releases/v1.19.3-theatre-8a6b41a.BXrTUUxA/`. Package preflight reconfirmed its SHA-256 (`995a52c6b45d8d6a138f2f99040a986d232926a13fba6b8f6862ee7f516c9e01`), ZIP integrity and AMD64 binaries. Its presentation script matches the commit, and the compiled presenter includes the caption-menu layout fix. See `PHYSICAL-QA.md` in the staging directory for the package, checksum and the *Dogsitter: The Beginning* playback steps. The two earlier v1.19.4 x64 ZIPs bundled the presentation script from before this fix.

## Staged Windows x64 Release ZIP in the VM, 26 December 2026

**Pass in the isolated QEMU x64 guest.** The Windows 11 26H2 guest (26300.9457, WebView2 159.0.4402.55 installed, 1280 × 800 desktop) verified the staged `8a6b41a` ZIP's SHA-256 before extracting and launching it in a disposable, signed-out profile. The extracted Release assembly and presentation script matched the staged package. [Jiya Kapur Films S01:E03, *Dogsitter: The Beginning*](https://tubitv.com/tv-shows/200439383/s01-e03-dogsitter-the-beginning-horror-short-film)

| Check | VM result |
| --- | --- |
| Overlay | Site navigation, episode details and tabs disappeared on Theatre Mode entry and returned on exit. |
| Player and English captions | Pause held at 31.020 s, and Play resumed. The wide menu accepted **English** and closed from the captions button. English cues rendered in Theatre Mode around 01:27 and again in the restored browsing layout around 03:05. |
| Compact caption drawer | At a 638 × 675 CSS pixel viewport, the drawer opened on retry with English still selected. Its close button worked below the separate **Restore Window** row, and Theatre Mode stayed active. Play resumed before the compact exit. |
| Playback continuity | The playhead advanced from 23.849 s to 28.743 s on wide entry, from 89.531 s to 91.880 s on wide exit, and from 160.062 s to 162.802 s on compact exit. The total video frame count rose each time. Samples showed the same episode and document across each transition, with no pause or seek reported. |

Frame drops occurred under emulation. The largest gap in the transition samples was 5.8 seconds on wide entry. Host audio pass-through was disabled. Physical x64 playback remains pending. The local report, screenshots and playback measurements are under `dist/guest-theatre-x64-release.vJPjg0hu/` in the Theatre Mode worktree. See `VERIFICATION.md`.

## Windows ARM64 compact caption drawer regression, 26 December 2026

**Pass in the isolated QEMU ARM64 guest.** The guest ran Windows 11 26H2 (26300.9457) at 800 × 600 on a disposable disk overlay. The test used an unpackaged native `win-arm64` Release build from `2ccbd6a`, built in the guest with .NET SDK 10.0.402. Its Theatre Mode and caption menu code matches `8a6b41a`.

The committed `TheatreCaptionSmoke.ps1` runner loaded its synthetic WebView2 fixture at 624 × 468 CSS pixels in Theatre Mode. A desktop pointer click closed the compact caption drawer, the fixture registered one trusted close, and Theatre Mode stayed active. The runner exited successfully and restored the guest profile. See `evidence/fixed.log` and `evidence/native-build.json`.

The separate native Release control build omitted only the **Restore Window** row assignment. The runner sent the click at 624 × 376 CSS pixels and timed out waiting for the drawer to close. The final state at 624 × 512 CSS pixels showed the drawer still open, zero trusted closes, and Theatre Mode still active. The earlier v1.19.4 ARM64 ZIP stopped during setup when UI Automation could not find **Open Tubi Link…**, so that run did not reach the drawer assertion. Both runs restored the guest profile. See `evidence/control.log` and `evidence/pre-fix-zip.log`.

This run used the fixture. Live episode playback is covered in the 25 December QA entry above. The ARM64 guest was shut down after testing. The local evidence is under `dist/theatre-caption-regression-arm64.NLQQflTl/` in the Theatre Mode worktree.

## Compact caption drawer regression with viewport settling, 26 December 2026

The updated runner waits for the open drawer's compact Theatre Mode viewport and close button position to stay unchanged for one second before sending the desktop click. A viewport resize restarts the wait, including when the viewport returns to the same dimensions between samples. The fixture verifies that the trusted click closes the drawer and leaves Theatre Mode active.

| Isolated Windows 11 26H2 guest | Fixed build | Result |
| --- | --- | --- |
| ARM64, QEMU hardware virtualisation, build 26300.9457 | Native unpackaged `win-arm64` Release from `2ccbd6a` with the updated runner and fixture | **Pass.** The viewport settled at 624 × 468 CSS pixels. The drawer closed, Theatre Mode stayed active and the guest profile was restored. |
| x64, QEMU software emulation, build 26300.9457 | Checksum-verified staged `8a6b41a` Release ZIP with the updated runner and fixture | **Pass.** The viewport settled at 624 × 556 CSS pixels. The drawer closed, Theatre Mode stayed active and the guest profile was restored. |

A separate timing check in the x64 guest used simulated fixture samples. In each case the runner waited another full second after an intervening resize with unchanged final dimensions, a change in the close button's position, or the drawer closing and reopening.

The pre-fix x64 ZIP reached the stable viewport at 624 × 600 CSS pixels. The same click exited Theatre Mode, so the updated regression failed as expected. Its guest profile was restored.

These runs used the synthetic fixture. The local logs are under `dist/theatre-caption-settled.Ccz7Pktz/` in the Theatre Mode worktree. See `arm64/evidence/fixed.log`, `x64/evidence/fixed.log`, `x64/evidence/baseline.log` and `x64/evidence/status.txt`.

## Live Windows x64 Theatre Mode auto-next and recovery, 26 December 2026

An unpackaged `win-x64` Release build from `ecf4fa5` and the local replacement-player and browsing-fallback changes ran in the isolated QEMU x64 guest. The guest ran Windows 11 26H2 (26300.9457) and built the app with .NET SDK 10.0.402. The executable identified as AMD64, and the bundled presentation script matched the local source checksum.

| Check | Result |
| --- | --- |
| Auto-next in Theatre Mode | **Pass for the layout hand-off.** On two runs, *Dogsitter: The Beginning* (S01:E03) reached its end and Tubi automatically opened *The Man at the Door* (S01:E04) in the same WebView2 document. The fix marked each replacement player section and kept the site panels hidden. |
| Browsing fallback | **Pass.** Tubi removed the replacement player in both Theatre Mode runs. The window returned to browsing automatically after approximately 10.1 s and 10.2 s without a player section, revealing Tubi's ad-blocker warning. Both failures occurred during live playback attempts. |
| Episode 4 playback | **Open in Theatre Mode.** Episode 4 began playing in the intervening browsing-mode control and reached 16.8 s. Both Theatre Mode runs stopped at the warning before episode 4 began playing. The trigger of the warning remains undetermined. |

The guest profile was restored and the guest was shut down. The local evidence is under `dist/theatre-x64-fixed-live.12Qzy3kf/x64/evidence/` in the Theatre Mode worktree. See `build.log`, `manifest.json`, `verified-results.txt`, `timeline.log`, and the browsing control and fallback screenshots.

## Windows x64 Theatre Mode advert-warning investigation, 26 December 2026

An unpackaged `win-x64` Release rebuild used the same checksum-verified source archive from `ecf4fa5` and the local replacement-player and browsing-fallback changes. The isolated QEMU x64 guest ran Windows 11 26H2 (26300.9457), .NET SDK 10.0.402 and WebView2 reporting `Edg/159.0.4402.55`. The published presentation script matched the previous run's SHA-256.

With autoplay enabled in a signed-out session, *Dogsitter: The Beginning* (S01:E03) was played briefly from 10:00, then allowed to finish from 30 seconds before the end. The first Theatre Mode run and the browsing control used the same WebView2 document. The Theatre Mode repeat followed a page reload in the same session. All three runs used the live auto-next transition to *The Man at the Door* (S01:E04).

| Run | Player and advert observations | Outcome |
| --- | --- | --- |
| Theatre Mode, two auto-next attempts | The fix marked each replacement section. A `div` matching the probe's advert-related selectors was outside that section and had `display: none` in both attempts. Each video emitted `loadstart` and was removed after about 2.1 s and 1.2 s, respectively, before `loadedmetadata`. | Both videos stayed at 0 s with zero frames. The app returned to browsing about 10 s after each removal and revealed Tubi's ad-blocker warning. |
| Browsing control | A `div` matching the same selector set had a visible box at the equivalent point. The replacement video emitted `loadedmetadata` and `playing`, and the media CDN returned HTTP 200 and 206 responses. | Episode 4 played to 20.47 s with 494 video frames observed. The previous browsing run reached 16.8 s. |

In the eight seconds before and after the first sample on the episode 4 route, the main WebView2 target reported zero request failures or HTTP error responses in all three runs. The `mcdn.tubitv.com` fetch returned HTTP 200 in both modes. The browsing control recorded 48 successful media responses in that window, while both Theatre runs recorded zero media responses. No request matched the probe's advert-host or path rules, and no advert playback or advert countdown was observed. This trace covers browser events delivered to the main target. The element's role and Tubi's advert decision remain unconfirmed.

The same warning also appeared during the first retry setup after returning to episode 3. Playback had reached about 6 s when Theatre Mode was entered. Tubi removed the player about 2.7 s after the stage was marked, before the planned seek or another auto-next. Reloading in browsing restored episode 3 playback. The warning text is confirmed by screenshots because the probe's text selector missed that page element.

Theatre Mode auto-next playback remained unverified at this stage. The rule that hid branches outside the player was a plausible trigger. The later [advert layout comparison](#theatre-mode-advert-layout-and-auto-next-follow-up-26-december-2026) tested that rule separately. Guest profile restoration passed and the guest was shut down.

Local evidence is under `dist/theatre-x64-ad-investigation.tQEN8Guz/x64/evidence/` in the Theatre Mode worktree. See `comparison.txt`, `samples.jsonl`, `status.log`, `manifest.json`, `theatre-handoff.png`, `browsing-handoff.png`, `retry-episode-three.png` and `theatre-handoff-retry.png`.

## Theatre Mode advert layout and auto-next follow-up, 26 December 2026

The controlled comparison ran in one WebView2 159.0.4402.55 document at 723 × 481 CSS pixels in the isolated Windows 11 x64 guest. Both runs let *Dogsitter: The Beginning* finish naturally after the same seek targets, with autoplay enabled. The x64 Release build used the checksum-verified `ecf4fa5` source snapshot with the local player replacement and browsing fallback.

| Theatre Mode run | Episode 4 result |
| --- | --- |
| Original CSS | Tubi removed the replacement player before it loaded metadata. The warning was present in the document while Theatre Mode waited for another player and became visible after the automatic fallback to browsing. |
| Test session with only the outside-branch `display: none` rule removed | Tubi's `.pub_300x250` element outside the player retained a 1 × 1 pixel box. Episode 4 started and reached 64.30 s while Theatre Mode stayed active. Tubi's fixed navigation returned over the player. |

The Theatre Mode fix raises the player's stacking layers above the site panels. This preserves the page layout used by the advert check across player replacements. Windows also locks page scrolling during Theatre Mode to keep the site scrollbar out of the player. The macOS Theatre presentation used the same broad rule, so its Theatre CSS received the equivalent stacking change. The presentation fixture suite passed for both implementations, covering the overlay, player controls, advert-check geometry and restoration. The Windows browser suite also passed.

The fixed x64 verification reused the same executable and assembly and checked the updated presentation script's SHA-256 before launch. The guest reported WebView2 159.0.4402.78. With the stacking and scroll changes, playback advanced from *Dogsitter: The Beginning* to *The Man at the Door* in Theatre Mode. Episode 4 loaded metadata and played through 30.32 s in Theatre Mode, then continued when restoring browsing. The advert-check element kept its 1 × 1 pixel box. The player covered the navigation and panels at all five sampled viewport points and occupied the full 723 CSS pixels of viewport width without a scrollbar. Live playback verification used the Windows x64 guest. The macOS change was verified with the offscreen presentation fixtures.

**Live advert playback remains open.** Playback was monitored for 6 min 10 s into episode 4 in the stacking-only check and 10 min 37 s into *Priest* on the final build. Neither run produced an identifiable live advert break in the player or request trace. The fixture verified that an in-player advert indicator stayed visible and that an element outside the player retained its dimensions.

The probe recovered the disposable profile after the first launch stalled before the controlled comparison. The experiment and final verification both passed profile restoration. Evidence is under `dist/theatre-x64-ad-layout.tUK15ckJ/x64/evidence/`. See `experiment-comparison.txt`, `final-comparison.txt`, `advert-observation.txt`, `manifest.json` and `final-dogsitter-auto-next.png`.

## Windows x64 live advert follow-up, 26 December 2026

The isolated Windows 11 x64 guest (26H2, build 26300.9457) published the final native `win-x64` Release checkout with .NET SDK 10.0.402 and ran it with WebView2 159.0.4402.55. The guest verified the AMD64 executable and the published presentation script's SHA-256 against the final checkout (`6ee595b09b51ab54e40042eb5f4cfaadb396983109e3aa0f943f57f55fcb078b`). Testing used a disposable, signed-out profile.

| Title or route | Result |
| --- | --- |
| *Hellboy* (Tubi title `100016127`) | Manually started in Theatre Mode. The film reached 20 min 22 s with video frames advancing and the player covering all five sampled viewport points. The trace recorded no advert countdown, identifiable advert request or ad-blocker warning. |
| *The Librarians*, S01:E01, *And the Crown of King Arthur* (Tubi title `200374095`) | Manually started in Theatre Mode. The episode reached 10 min 22 s with video frames advancing and the player covering all five sampled viewport points. The trace recorded no advert countdown, identifiable advert request or ad-blocker warning. |
| UK Live TV guide, *Tipping Point UK Season 03* | The guide's video loaded outside a player section. The app's Theatre Mode command reported that a Tubi video must be open and left the guide in browsing mode. |
| Direct *Hardcore Pawn* channel (`/live/400000176/hardcore-pawn`) | The stream played in browsing after enabling Autoplay in the disposable profile. The video was outside a player section and the Theatre Mode command returned the same message while the programme continued in browsing. |

**Live advert playback remains open.** The two on-demand checks covered 30 min 44 s of programme playback in Theatre Mode, with no identifiable advert break. Advert completion and return to programme in Theatre Mode remain unverified. Guest profile restoration passed. Local evidence is under `dist/theatre-x64-live-ad.L6CSmopV/x64/evidence/`. See `playback-summary.txt`, `samples.jsonl`, `manifest.json`, `status.log`, `live-theatre-attempt.png` and `direct-channel-theatre-attempt.png`.

## Windows x64 direct Hardcore Pawn channel, 26 December 2026

The isolated Windows 11 x64 guest (26H2, build 26300.9457) opened the direct *Hardcore Pawn* channel at `/live/400000176/hardcore-pawn` in a disposable, signed-out profile. The guest built the native x64 Release app with .NET SDK 10.0.402 and ran it with WebView2 159.0.4402.55. The comparison used the same executable and assembly. The guest verified the final presentation script against the local checkout SHA-256 `a457fd30a066e1f34c24d5f1739e362e6f9e2e4c96cd33e676115a91c77b6b43`.

The original selector required a video inside a `section`. The direct channel places its video and controls layer in the same `div`, so the app reported that a Tubi video must be open while the stream continued playing. The live badge was available only when the controls were shown. The final selector uses the persistent sibling layout on direct channel routes, and the Windows timeout can restore browsing after stage loss on a live route without a catalogue title.

| Check | Guest result |
| --- | --- |
| Enter Theatre Mode through the native menu with the controls hidden | Passed. At entry the same video advanced from 74.65 s to 76.42 s and the stage covered all five viewport sample points. |
| Channel breaks and return | Passed for two channel-branded breaks. The first countdown advanced from 1 min 10 s at entry to 6 s, then *Hardcore Pawn* resumed automatically. During the second break, Theatre Mode stayed active from the episode credits through the countdown and into the next episode. Both transitions used the same video and stage. |
| Restore browsing during the programme | Passed. The same video advanced from 164.27 s to 166.50 s across the switch, and the Tubi navigation returned. Theatre Mode also re-entered during the programme. |

The presentation suite passed all 12 tests, including direct live routes with and without a locale prefix, entry with the controls faded out, stage replacement and the Live TV guide. The Windows browser suite passed all 10 tests.

Over 16 min 40 s of live observation, the player covered all five points in every Theatre Mode sample. The video and source identities stayed the same, and the trace recorded no advert UI or ad-blocker warning. **Paid advert playback remains open.** The sampled break footage showed channel-branded countdowns, with no identifiable paid advert.

Guest profile restoration passed. The guest was shut down and the persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-x64-live-stage.pxQh7PFH/x64/evidence/`. See `baseline-theatre-attempt.png`, `baseline-live-dom.json`, `manifest.json`, `playback-summary.txt`, `fixed-theatre-entry.png`, `fixed-browsing-restored.png`, `channel-break-resume.png`, and the `second-break-*.png` sequence.

## Windows x64 paid advert QA, 27 December 2026

The isolated Windows 11 x64 guest (26H2, build 26300.9457) published a local Release build from `CC/tubi-theatre-overlay` with .NET SDK 10.0.402. The guest verified the AMD64 executable and the checkout's presentation script SHA-256 (`a457fd30a066e1f34c24d5f1739e362e6f9e2e4c96cd33e676115a91c77b6b43`). The default-consent run used WebView2 159.0.4402.55 in a disposable, signed-out profile.

The app entered Theatre Mode before the first programme frame of *Sidelined 3: End Game*. With optional advertising cookies declined, it played through 10 min 16 s. The player covered all five viewport sample points in each of the 641 Theatre Mode samples. The probe recorded no advert UI, advert-classified requests or ad-blocker warning. [Tubi title page](https://tubitv.com/en-gb/movies/100066346/sidelined-3-end-game)

The authorised retry used the same checksum-verified executable, assembly and presentation script with WebView2 159.0.4402.78. In the disposable profile, Tubi's preference controls were set to Personalised Advertising, storage or access on the device, and use of limited data to select advertising. The app played the opening of the same film to about 3 min 14 s in Theatre Mode, then used Tubi's seek bar to resume from 8 min 26 s. Playback reached 12 min 35 s before restoring browsing. No paid advert was identified in the observed playback windows.

During the preference setup, Windows Defender flagged the command that retrieved a temporary consent inspection script from the local QA relay as `Trojan:Win32/SuspClickFix.A`. The command is identified in the guest's Defender event. Preference changes for the retry were made through Tubi's visible controls.

The same retry played the direct *Christmas Movies by Lifetime* channel (`/live/400000191/christmas-movies-by-lifetime`) for six minutes in Theatre Mode. A scheduled break showed a channel-branded countdown from 1 min 58 s, followed by trailers for the channel's own programmes. The film resumed automatically with the same video, media source and Theatre Mode stage. The player covered all five viewport sample points in all 324 Theatre Mode samples, including the break and resumption.

**Paid advert completion remains unverified.** No identifiable paid commercial was observed in the app runs. The trace recorded no advert-classified requests or ad-blocker warning.

Guest profile restoration passed for every app session. The shutdown request left the virtual machine running, so the disposable guest was closed through QEMU after the app and monitor had exited. Its disposable disk, including the advertising cookie profile, was removed. The persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-x64-paid-ad.czvEKYKZ/x64/evidence/`. See `default-consent/playback-summary.txt`, `opt-in-playback-summary.txt`, `opt-in-choices.json`, `manifest.json`, `guest-defender-event.png`, `lifetime-break-countdown-118s.png`, `lifetime-channel-promo.png` and `lifetime-break-resume.png`.

## Windows x64 paid commercial follow-up, 27 December 2026

The isolated Windows 11 x64 guest (26H2, build 26300.9457) published a Release build from `ecf4fa5` and the uncommitted Theatre Mode changes on `CC/tubi-theatre-overlay`, using .NET SDK 10.0.402. The guest verified the AMD64 executable and presentation script SHA-256 (`a457fd30a066e1f34c24d5f1739e362e6f9e2e4c96cd33e676115a91c77b6b43`). The first launch timed out while finding the Open Tubi Link menu item through UI Automation. The retry verified and reused the same binary hashes, opened the links through the visible native menu and used WebView2 159.0.4402.55 in a fresh signed-out profile with optional advertising cookies declined.

In the guest browser, Tubi returned **Content Unavailable** for *Soft & Quiet* and the *Everybody Hates Chris* pilot. The direct *UFC* channel played for about six minutes during browser discovery with no identifiable commercial in the sampled footage. Tubi Desk also showed **Content Unavailable** for *Kissing Is the Easy Part*.

The native app played the direct *UFC* channel (`/live/400000106/ufc`) for 4 min 33 s in Theatre Mode. The break displayed the channel's own “Break in progress” slate. The captures show the countdown at 67 s and 2 s, then the Diaz–McGregor programme resuming automatically. The same video, media source and Theatre Mode stage persisted across the break. The player covered all five viewport sample points in each of the 250 Theatre Mode samples.

The app then played *A Walk Among the Tombstones* (Tubi title `100044436`) from the opening through 15 min 16 s without seeking. The player covered all five viewport sample points in all 921 Theatre Mode samples. Neither native run produced an identifiable paid commercial. The trace recorded no advert UI, advert-classified request or ad-blocker warning.

**Paid commercial check remains open.** An identifiable paid commercial is still needed to verify advert completion and the return to programme in Theatre Mode.

The guest profile restoration passed on both launches. The guest shut down, its disposable disk was removed and the persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-x64-confirmed-commercial.GZC3rXeK/x64/evidence/`. See `manifest.json`, `playback-summary.txt`, `samples.jsonl`, `ufc-break-slate-67s.png`, `ufc-break-slate-2s.png`, `ufc-programme-resumed.png` and `tombstones-theatre-end-of-observation.png`.

## Theatre Mode review verification, 27 December 2026

The review of `edaacc8` found that a declined Full Screen Video request could dismantle Theatre Mode on a direct live channel. The Windows presentation script now checks whether the requested mode can use the player before changing the active stage. The regression fixture reproduced the failure on direct live URLs with and without a locale prefix. Both cases passed after the change, including following a replacement player after the declined switch.

All 12 offscreen presentation tests and 10 Windows browser tests passed. The offline .NET suites passed 126 tests, with two live public-service checks skipped. The x64 live playback entries above use the earlier presentation script revisions recorded in their manifests.

The isolated Windows 11 ARM64 guest (26H2, build 26300.9457) published the reviewed source with .NET SDK 10.0.402 and verified the native executable and bundled presentation script. The compact caption fixture held the viewport and close button steady for at least one second at 624 × 468 CSS pixels. A desktop pointer click closed the drawer while Theatre Mode stayed active. Guest profile restoration passed. The guest shut down, its disposable disk was removed and the persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-arm64-final-review.j4jPszLb/arm64/evidence/`. See `native-build.json`, `fixed.log`, `presentation-fixtures.log` and `guest-cleanup.txt`.

## Windows x64 Full Screen Video decline on UFC, 27 December 2026

The ARM64 Windows builder published the exact `edaacc8` source for `win-x64` in Release configuration with .NET SDK 10.0.402. The isolated Windows 11 x64 guest (26H2, build 26300.9457) verified the ZIP, AMD64 executable, application assembly and presentation script checksums before launch. The first QA monitor timed out before collecting samples. The corrected harness reused the same verified ZIP, and the playback run used WebView2 159.0.4402.55 in a fresh signed-out profile with optional advertising cookies declined.

**Passed.** On the direct *UFC* channel (`/live/400000106/ufc`), the native Playback menu entered Theatre Mode and F11 invoked Full Screen Video. Tubi Desk displayed “Open a Tubi video to use this playback mode.” The Theatre Mode stage, video and media source stayed the same in all 19 samples spanning the request. Playback advanced from 168.60 s to 194.62 s and the reported video frame count rose from 3,798 to 4,578. The player covered all five sampled WebView points throughout. The same stage, video and source persisted through 149 samples from before the request to the programme's return after the channel slate.

**Paid commercial check remains open.** This run verified the declined playback-mode switch on the direct live channel.

Guest profile restoration passed on both launches. The x64 guest shut down, its disposable disk was removed and the persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-x64-edaacc8-ufc.2Noe7fKX/x64/evidence/`. See `manifest.json`, `verified-result.txt`, `samples.jsonl`, `first-attempt/f11-declined.png`, `ufc-programme-resumed.png` and `guest-cleanup.txt`.

## Windows ARM64 and x64 Theatre Mode recovery when a player is hidden, 27 December 2026

The isolated Windows 11 guests both ran 26H2 (build 26300.9457). The ARM64 builder published native `win-arm64` and `win-x64` Release builds with .NET SDK 10.0.402 from `08e08fe` and the working changes now committed as `b56e415`. The build manifests match the reviewed Windows sources, including the presentation script. The x64 guest verified the staged ZIP, executable, assembly and presentation script before launch.

Each fixture entered Theatre Mode through the native Playback menu. The original video stayed mounted while its player was hidden. Theatre Mode followed a visible replacement in the same document and the replacement covered the viewport. The fixture then hid the replacement through CSS visibility, leaving both videos mounted. When no visible player appeared, the app restored site navigation and the native Playback menu after the eight-second grace period.

| Route | ARM64 guest | x64 guest |
| --- | --- | --- |
| On-demand episode | **Pass.** Followed the replacement and returned to browsing after 9.11 s. | **Pass.** Followed the replacement and returned to browsing after 9.23 s. |
| Direct live channel | **Pass.** Followed the replacement and returned to browsing after 9.15 s. | **Pass.** Followed the replacement and returned to browsing after 9.18 s. |
| Direct live channel with a locale prefix | **Pass.** Followed the replacement and returned to browsing after 9.14 s. | **Pass.** Followed the replacement and returned to browsing after 9.06 s. |

The regression covers all three route variants, including a replacement that remains transparent until it becomes visible and a fresh grace period when that player is hidden. The review reran the offscreen presentation suite (13 passed), the Windows browser suite (10 passed) and the offline .NET suites (126 passed, two live public-service checks skipped).

**Paid commercial check remains open.** These guest runs used synthetic player pages. An identifiable paid commercial is still needed to verify advert completion and the return to programme in Theatre Mode.

Guest profile restoration passed on both architectures. Both guests shut down, their disposable disks were removed and the persistent guest-base fingerprints matched their pre-run values.

Local evidence is under `dist/theatre-hidden-recovery.aGX6pJux/` in the Theatre Mode worktree. See `build/arm64-recovery.log`, `build/arm64-manifest.json`, `x64/evidence/x64-recovery.log`, `x64/evidence/manifest.json` and the `guest-cleanup.txt` files in each guest's evidence directory.

## Windows ARM64 and x64 integration Release ZIPs, 27 December 2026

The packages were built from detached integration tree `777be9976341213e736411421f1408fdadcf157b`, combining `origin/main` at `4a9e604` with `CC/tubi-theatre-overlay` at `daf002c`. The ARM64 Windows builder used .NET SDK 10.0.402 to publish self-contained Release builds for `win-arm64` and `win-x64`. The portable ZIPs use the source tree's 1.19.3 version metadata. Both ZIPs passed archive integrity and architecture checks. The ZIP SHA-256 checksums and the executable, assembly and presentation script hashes matched the build manifests.

```text
659d0ec4b278a52effffcc8afc755f04e20f6d866a6f1beee6e71640fe709323  Tubi-Desk-1.19.3-windows-arm64.zip
946e326bced51ac86939a610d8d4ddba312bc8fefe3c78935df8ab01b913a411  Tubi-Desk-1.19.3-windows-x64.zip
```

Both isolated Windows 11 guests (26H2, build 26300.9457) ran the app extracted from their Release ZIP. Theatre Mode followed a visible replacement while the hidden original stayed mounted, then restored site navigation and the native Playback menu when neither mounted player was visible.

| Route | ARM64 return to browsing | x64 return to browsing |
| --- | --- | --- |
| On-demand episode | **Pass**, 9.16 s | **Pass**, 9.31 s |
| Direct live channel | **Pass**, 9.08 s | **Pass**, 9.20 s |
| Direct live channel with a locale prefix | **Pass**, 9.12 s | **Pass**, 9.39 s |

Guest profile restoration passed. Both guests shut down, their disposable disks were removed and their persistent guest-base fingerprints matched their pre-run values.

**Paid commercial check remains open.** This verification used synthetic player pages. An identifiable paid commercial is still needed to verify advert completion and the return to programme in Theatre Mode.

The ZIPs, checksum files and manifests are under `dist/windows-integration-qa/packages/` in the detached `tubi-theatre-integration.rrKVeK9k` worktree. The same QA directory holds `source.json`, `build/arm64-recovery.log` and `x64/evidence/x64-recovery.log`.
