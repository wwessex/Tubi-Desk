# Tubi Desk

Tubi Desk is an unofficial native desktop companion for Tubi. The macOS app uses SwiftUI and WebKit. The Windows 11 implementation uses WinUI 3 and Microsoft Edge WebView2. Tubi’s website provides the catalogue, account features, playback, subtitles and advertising.

## Downloads

| Platform | v1.19.5 download | Checksum |
| --- | --- | --- |
| macOS 15 or later, Apple silicon | [Developer ID-signed and notarised ZIP](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-macOS-arm64.zip) | [macOS SHA-256](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-macOS-arm64.zip.sha256) |
| Windows 11 x64 | [x64 portable preview ZIP](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-windows-x64.zip) | [Windows x64 SHA-256](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-windows-x64.zip.sha256) |
| Windows 11 ARM64 | [ARM64 portable preview ZIP](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-windows-arm64.zip) | [Windows ARM64 SHA-256](https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.5/Tubi-Desk-1.19.5-windows-arm64.zip.sha256) |

<details>
<summary>SHA-256 checksums for v1.19.5</summary>

```text
c6f858d55df6d348d6d11602122941937288a6df0bf6b8d2d418e4968c8b4e79  Tubi-Desk-1.19.5-macOS-arm64.zip
8a52cc7e843d50cb2e7ffc082458f71d2fccb68f1eb374ed2ac08ab99a07f999  Tubi-Desk-1.19.5-windows-x64.zip
f5c47543faf82397f11cc25de605a6406cdc21c348f8aef9bc064200c9882910  Tubi-Desk-1.19.5-windows-arm64.zip
```

</details>

### Run the Windows preview

1. Check **Settings → System → About → System type** for your architecture, then save the matching ZIP and SHA-256 file in the same folder.
2. In PowerShell, go to that folder and run `Get-FileHash .\Tubi-Desk-1.19.5-windows-x64.zip -Algorithm SHA256` for x64 or `Get-FileHash .\Tubi-Desk-1.19.5-windows-arm64.zip -Algorithm SHA256` for ARM64. Compare the reported `Hash` with the first value in the matching `.sha256` file.
3. Extract the entire ZIP into a writable folder and run **TubiDesk.Windows.exe** from that folder.

The Windows previews are unsigned portable builds. They include the .NET and Windows App SDK runtimes. Microsoft Edge WebView2 Evergreen must be available on the PC. [WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/#download)

Use **Ctrl+K** for Quick Open, **Ctrl+L** to open a Tubi link, **Ctrl+F** to search Tubi, **Ctrl+R** to reload and **F11** for Full Screen Video. For feature coverage and setup instructions, see the [parity matrix](docs/windows/FEATURE_PARITY.md), [Windows build guide](docs/windows/BUILD.md) and [Windows packaging guide](docs/windows/RELEASE.md).

## What’s new in 1.19.5

- **macOS and Windows** keep Tubi’s navigation and details panels clear of the video in Theatre Mode.
- **Windows 11** follows a visible replacement on on-demand and direct-live routes. Theatre Mode returns to browsing if the current player becomes hidden and no replacement appears.
- **Windows 11** keeps Theatre Mode active when the compact captions drawer closes or when a Full Screen Video request is declined.

[Full v1.19.5 release notes](https://github.com/wwessex/Tubi-Desk/releases/tag/v1.19.5)

## Windows screenshots

![Tubi Desk Discover on Windows 11 with the native sidebar, browse shortcuts and film night artwork](docs/screenshots/windows-discover.jpg)

![Tubi Desk on Windows 11 showing the native warning for an unavailable Tubi trailer](docs/screenshots/windows-trailer.jpg)

## macOS screenshots

![Discover with the film night banner and genre shortcuts](docs/screenshots/discover.jpg)

**Smart Watchlist**

![Smart Watchlist with filtering, runtime labels, watched status and a pinned Saved View](docs/screenshots/watchlist.jpg)

<details>
<summary>Double Feature, Watch Next, Viewing Diary and more</summary>

**Pick a Double Feature**

![Two films that fit a 165-minute time budget, with a combined runtime and an option to add both to Watch Next](docs/screenshots/double-feature.jpg)

**Watch Next**

![Three queued films, their combined runtime and controls to mark them watched or change their order](docs/screenshots/watch-next.jpg)

**Viewing Diary**

![Viewing Diary entries grouped by month, including a rewatch of Mama](docs/screenshots/viewing-diary.jpg)

**Favourites**

![Favourites with saved films and their release years](docs/screenshots/favourites.jpg)

**Title-page toolbar**

![Black Friday’s title page with its IMDb score and the In Watch Next button in the window toolbar](docs/screenshots/title-ratings.jpg)

**Ratings settings**

![Ratings settings with automatic IMDb updates enabled and TMDB connected](docs/screenshots/ratings-settings.jpg)

**Playback settings**

![Playback settings with Autoplay turned off](docs/screenshots/playback-settings.jpg)

**Floating Player**

![Floating Player showing Tubi’s content rating notice, playback controls and Restore Window](docs/screenshots/floating-player.jpg)

</details>

The guide below uses macOS controls and terminology. The Windows preview uses the same library formats and offers the Windows shortcuts and workflows described above.

## Watch and organise

- Open a title through **Discover**, **Search Tubi** or **File → Open Tubi Link**. Discover includes shortcuts to Home, Films, TV Shows and genres, plus a filterable directory from Tubi’s public **All Categories** page. The app prepares Home in the background with media suspended to shorten the first visit. Use **Open in Browser** to continue in your default browser.
- Select **Add to Local Watchlist** on a title page. Use the heart and actions menu on a Watchlist row to add that title to Favourites or to one or more custom collections. These lists are stored on this Mac. Removing a title from the Watchlist also removes it from Favourites and its collections.
- Open **Tubi List & History** to access your Tubi account’s **My List** and viewing history. Use **Tubi Account** for account settings. Tubi opens its sign-in form when the requested page needs an active session.
- Autoplay defaults to **Off**. Select **Play** in the Tubi player when you’re ready. To allow videos to start automatically, turn on **Tubi Desk → Settings → Playback → Autoplay**. Your choice persists across launches. Changing it reloads the open Tubi page and starts a new embedded browsing history.
- Choose **Trailer** in the Tubi Desk toolbar when Tubi provides a trailer for a film or series. The trailer opens in Tubi Desk and follows the same Autoplay setting.
- On a Tubi film page, **Add to My List** also saves the film to Tubi Desk’s local Watchlist. Tubi may ask you to sign in to update your Tubi account’s list. The local copy stays in your Watchlist until you remove it there.

### Continue Watching

Choose **Continue Watching** in the sidebar to find films and TV episodes with progress saved on this device. A title appears once Tubi Desk verifies a playback position at least five seconds into the programme. Trailers and ads do not contribute progress. Each film has its own row, and episodes with a verified series ID share one row. **Resume on Tubi** returns to the selected title’s saved position. Use **Other episodes in progress** to choose another saved episode in the series.

After an episode finishes, **Open Next Episode** is available when Tubi Desk verifies a successor with no saved progress. If the successor already has a saved position, the row offers **Resume on Tubi** for that episode. With **Autoplay** off, select **Play** in Tubi’s player to start or resume playback.

Saved films and episodes with verified progress also show their time remaining and a **Resume on Tubi** button in Watchlist and Watch Next. If Tubi shows its error page while resuming one of those titles, choose **Retry Resume** to reopen it at your saved position. This also works for episodes opened from Continue Watching. The retry follows your **Autoplay** setting.

Use **Remove from Continue Watching** to clear a saved position. To transfer saved positions between devices, select **Include Continue Watching** when making a library backup.

### Smart Watchlist

- Select a saved title’s **Watched** checkbox to mark it as watched. Clear the checkbox to mark it as unwatched. Tubi Desk saves watched status on this Mac.
- Combine **Unwatched Only** with **Films**, **TV Series** or **Episodes** in the title type menu. Use **Filter Titles** to narrow the results by name.
- Use **Collection** to limit results and **Pick for Me** to a local collection. Choose **All Titles** to include titles from the entire Watchlist. Saved Views keep their selected collection when it is renamed. Deleting a collection resets that filter to **All Titles** in affected views and keeps their other settings and sidebar pins.
- Choose a **Release Decade** from the years in your Watchlist. Use **Minimum IMDb Score** to show titles at or above a score, such as **7/10**. Titles with an unknown year appear under **All Decades**, and titles with an unavailable IMDb score appear when you choose **No Minimum**.
- Set **Maximum Runtime** to find films that fit the time you have. The Watchlist switches to **Films** and hides films with unknown runtimes until you choose **No Limit**. Open a saved film’s title page in Tubi Desk to capture its runtime when Tubi provides it. The runtime limit can also be stored in a Saved View.
- Watchlist rows show a film’s runtime when known. Use **Shortest First** under **Sort by** to order films by runtime, with titles without a runtime at the end. You can combine the sort with **Collection** and **Maximum Runtime** and save it in a **Saved View**.
- Other sort options include **Date Added**, **Release Year**, **IMDb Score** and **TMDB Score**. Dates and years show newest first, and scores show highest first. Titles without the selected score or release year appear last.
- Choose **Saved Views → Save Current View…** to name the current search, filters and sort order. Choose its name from **Saved Views** to apply those settings to your current Watchlist, including after relaunch.
- In **Saved Views**, choose **Rename View**, **Update with Current Settings** or **Delete View**, then select the view you want to change. To update a view, set the search, filters and sort order in the Watchlist first.
- Choose **Saved Views → Pin to Sidebar** and tick a view. Select its name under **Pinned Views** in the sidebar to apply its saved settings. To remove a shortcut, clear its tick or choose **Unpin from Sidebar** from its context menu.
- Select **Pick for Me** for a random title from the current results, with its release year, known film runtime and any available ratings. Choose **Open on Tubi** to open it, or **Pick Again** when another title matches.
- Choose **Pick a Double Feature…** and enter a total time budget in minutes. **Find Pair** picks two unwatched films with known runtimes from the current results. Review both films and their combined runtime before choosing **Add Pair to Watch Next**. Films already queued stay in place, and the other films are appended in preview order.

When you upgrade from an earlier version, Tubi Desk carries over your saved titles, Favourites and Collections. Titles saved before Smart Watchlist was added start as unwatched.

### Watch Next

On a Tubi title page, choose **Save and Add to Watch Next** in the toolbar to save and queue a new title in one step. For a saved title, choose **Add to Watch Next** in the toolbar or the title’s actions menu. A queued title shows **In Watch Next** in the toolbar. Select it to open the queue.

Use the arrow buttons to change the order and the remove button to take a title out of the queue. The runtime total counts films with a known runtime, and the queue order is saved on this Mac across launches.

Choose **Open Next on Tubi** to open the first title. If it has verified film progress, it resumes from the saved position and honours your **Autoplay** setting. Opening a title keeps it in the queue until you remove it. Removing a title from the Watchlist also takes it out of Watch Next.

After watching a queued title, choose **Mark Watched and Remove** to update its watched status and take it out of Watch Next. It stays in your Watchlist, Favourites and Collections. While the app is open, choose **Undo** to restore the most recent completion’s watched status and queue position.

### Viewing Diary

Open **Viewing Diary** in the sidebar to find your local viewing entries by month, newest first. Ticking **Watched** in the Watchlist or choosing **Mark Watched and Remove** in Watch Next records a viewing. Choose **Log Rewatch** from a watched title’s actions menu to add another entry for that title. Select a diary entry to reopen its title on Tubi.

Use an entry’s actions menu to **Edit Date and Time…** or **Remove Entry**. The diary moves an edited entry to the right month. You can **Undo** the most recent diary removal while the app is open. These actions leave watched status and the Watch Next queue as they are.

Clearing a watched mark or removing a title from the Watchlist leaves past diary entries in place. Watch Next **Undo** also removes the diary entry from the completion it reverses. Existing watched marks keep their status after upgrading. The diary starts recording dates when you use these actions.

### Quick Open

Press **Command–K** or choose **File → Quick Open…** to search saved titles, Collections and Saved Views on this Mac. Search by name, or include a release year to distinguish titles with the same name. Use **Up** and **Down** to select a result, **Return** to open it and **Escape** to close the panel. Opening a Saved View applies its saved search, filters and sort order.

### Back up and restore your library

Choose **File → Back Up Library…** to save a portable JSON file. It includes your local Watchlist and its saved title details, Favourites, Collections, watched status, Saved Views with their filters and sidebar pins, the titles and order of your Watch Next queue, and Viewing Diary entries. Your Tubi account, viewing history, browser data, settings and credentials are separate from the backup.

On macOS or Windows, choose **File → Restore Library…** and select the backup. Review the counts of items to add or update, then choose **Merge Library** to apply the library changes.

Select **Include Continue Watching** at export to add saved film and episode positions, finished episodes and dismissed suggestions. The resulting version 4 file requires a version of Tubi Desk that supports progress backups. In the restore preview, **Restore Continue Watching** applies progress separately from **Merge Library**. Your device’s saved position takes priority. To use the backup position for an individual title, open **Review checkpoint conflicts** and choose **Use Backup Position** for that title.

Titles are matched by their Tubi catalogue ID. A merge fills in missing title details and adds Favourites and watched marks from the backup. Collections with the same ID or name are combined. A Saved View with the same ID keeps its current settings and can regain a sidebar pin from the backup. A separate view with the same name gets a numbered suffix. Reopening the same backup after a merge shows no further changes.

Watch Next keeps the order of the queue on this Mac. The preview lists which missing titles will be appended, in backup order. Restoring into an empty library recreates the backed-up queue in full. An empty backup queue leaves your current queue in place. Importing an older backup can re-add a title you removed from Watch Next if the title is still queued in that backup.

Library-only exports with diary entries use backup format version 3. Restoring them adds missing entries by viewing ID, including rewatches and entries for titles removed from the Watchlist. A merge keeps the local date and time for an existing entry. An older backup can bring back an entry you removed if that backup still contains it.

Library-only exports with an empty diary use format version 2 for compatibility with earlier versions. Version 1 backups restore the original library data, and version 2 also restores Watch Next. To restore a version 3 backup, use a version of Tubi Desk that supports Viewing Diary.

### App language

The native interface follows your macOS language preference, including any per-app language setting. Tubi Desk provides British, Canadian and US English, French and Spanish. The embedded website uses Tubi’s own language settings.

### Playback modes

Use the **Video Presentation** menu in the toolbar or the commands in **View** while a film or episode is open.

- **Theatre Mode** expands the player inside the existing window and hides the sidebar and catalogue controls. Use **Shift–Command–T** to toggle it.
- **Full Screen Video** fills the display with the embedded player and hides the surrounding Tubi page. Use Tubi’s full-screen control, **F** while the player has focus, or **Shift–Command–F**. Move the pointer to the top of the display to reveal the toolbar with Bookmark and any available IMDb and TMDB scores. Press **Escape** or select **Exit Full Screen Video** to return to the previous layout.
- Select **Picture in Picture** in the video controls or **Enter Picture in Picture** in the **View** menu. This uses the system player when WebKit supports it for the video. When the system mode is unavailable, the app can keep the existing video in a compact **Floating Player** above other windows. Select **Restore Window** to return to browsing. If Tubi removes the video player, the window restores itself so you can see Tubi’s page.

Safari can offer native Picture in Picture for a title even when the embedded player cannot. Open the title in Safari, start playback and choose **Enter Picture in Picture** from Safari’s **Page Menu**. [Apple’s Safari video guide](https://support.apple.com/en-euro/guide/safari/ibrw27291639/mac)

## Release years and ratings

A saved title shows its release year when Tubi publishes one. Open a title saved by an older build once to pick up its year. The year then appears in the Watchlist, Favourites and Collections across launches. The local library stores titles by Tubi catalogue ID, so films with the same name keep separate entries.

Scores appear in the title-page toolbar and in local library rows for films, series and episodes. Tubi Desk uses the IMDb ID published by Tubi when available. With TMDB access, films and series can also match a unique exact name and release year. Titles without a reliable match show no score.

- **IMDb** downloads its official `title.ratings.tsv.gz` file directly to this Mac for personal, non-commercial use. Tubi Desk checks for updates daily when ratings are used. **Settings → Ratings** offers a manual refresh and a switch for automatic updates. [IMDb datasets](https://data.imdb.com/non-commercial-datasets/)
- **TMDB** resolves films, series and episodes through its documented API. Enter your **API Read Access Token** under **Settings → Ratings** and select **Connect TMDB**. Tubi Desk validates the token and saves it in Keychain. [TMDB API access](https://developer.themoviedb.org/docs/authentication-application) · [TMDB terms and attribution](https://developer.themoviedb.org/docs/faq)

## App updates

The GitHub release uses manual installation. In Tubi Desk 1.5.0 or later, choose **Tubi Desk → Check for Updates…**. When a newer stable release is available, choose **View on GitHub** to open its release page. From 1.11.2 onwards, the app falls back to GitHub’s public release page when its API rate limit is reached. For a first install or an upgrade from 1.4.0, start on GitHub. [Tubi Desk releases](https://github.com/wwessex/Tubi-Desk/releases/latest)

### Install or update from the ZIP

1. Save the Apple silicon ZIP and its matching checksum in the same folder. Use the [Downloads](#downloads) table for v1.19.5 or the **Assets** for the release you’re installing.
2. In Terminal, go to that folder and run `shasum -a 256 -c Tubi-Desk-1.19.5-macOS-arm64.zip.sha256`. Use the matching checksum filename if you’re installing a different release. The ZIP should report `OK`.
3. Quit Tubi Desk if it’s running, then double-click the ZIP in Finder to extract **Tubi Desk.app**.
4. Drag the app into **Applications**, or into the folder where you keep your existing copy. Choose **Replace** if prompted, then open Tubi Desk.

macOS may block the first launch of an older ad-hoc-signed release. If you see a Gatekeeper alert, verify the download’s source and checksum before following Apple’s instructions. [Apple’s guide to opening downloaded apps](https://support.apple.com/en-gb/102445)

## Licence and third-party materials

The [MIT licence](LICENSE) applies only to Tubi Desk’s original source code and build scripts.

- **Tubi** branding, and catalogue artwork or video imagery shown in the screenshots, belong to their respective rights holders. Tubi Desk is an unofficial companion app. [Tubi Terms of Use](https://tubitv.com/static/terms)
- **IMDb** ratings come from IMDb’s official dataset, which Tubi Desk downloads to the user’s Mac for personal, non-commercial use. IMDb’s terms govern use and redistribution of the data. [IMDb data terms](https://help.imdb.com/article/imdb/general-information/can-i-use-imdb-data-in-my-software/G5JTRESSHJBBHTGX)
- **TMDB** ratings come from the optional TMDB API integration. The app bundles the TMDB logo for attribution in **Settings → Ratings → Credits**. TMDB’s terms govern API use, data and logo attribution. [TMDB API terms and attribution](https://developer.themoviedb.org/docs/faq)
- **Sparkle** provides the updater in builds configured for signed updates. Its licence and third-party notices are included in the app’s Resources directory when bundled. [Sparkle licence](https://github.com/sparkle-project/Sparkle/blob/2.10.1/LICENSE)

## Regional availability

Home, Films, TV Shows and genre shortcuts use region-neutral Tubi routes. Tubi chooses the catalogue for your location. Browsing should work in countries where Tubi offers web access. Live testing has covered the UK. The US, Canada and other supported regions have yet to be verified in Tubi Desk. Catalogue availability, account access, advertising and protected playback depend on the region and Tubi’s embedded player. [Tubi’s supported devices outside the US](https://tubitv.com/help-center/About-Tubi/articles/4409969055259)

## Build and test

Build with Xcode 26 or later. Tubi Desk targets macOS 15 or later and builds for the architecture of the development Mac. The project guards macOS 26-only interface APIs with runtime availability checks.

```sh
git clone https://github.com/wwessex/Tubi-Desk.git
cd Tubi-Desk
make test
make app
```

`make app` produces `dist/Tubi Desk.app` with a local ad-hoc signature by default and verifies the bundle. If your checkout lives in a synced folder, point `TUBI_DESK_OUTPUT_DIR` at a local, unsynced directory so the sync provider does not alter the signed bundle’s metadata.

Run `make release-zip` to build a release archive named `Tubi-Desk-<version>-macOS-<architecture>.zip` in `dist` or the directory set by `TUBI_DESK_OUTPUT_DIR`. The ZIP includes the signed app, `LICENSE` and `THIRD-PARTY-NOTICES.md` at the top level. The notices come from the licence section above.

Verify a supplied ZIP from the checkout for that release. The command uses Python 3 to extract a temporary copy, checks the app signature, compares the bundle identifier, version, build, licence and notices with the checkout, and prints the ZIP’s SHA-256.

```sh
make verify-release-zip ZIP="/path/to/Tubi-Desk-1.4.0-macOS-arm64.zip"
```

The [macOS CI check](.github/workflows/upgrade-smoke-tools.yml) tests the verifier with a temporary ad-hoc-signed app. Run the same tests locally with `python3 -B -m unittest discover -s Tests/ReleaseZipTools -v`.

### Sign and notarise the standard release ZIP

Use this workflow for a Developer ID release with manual GitHub updates. Install the **Developer ID Application** certificate and its matching private key in your login Keychain. Run these commands in the same Terminal session from the release checkout. Use a local, unsynced `release_root`. [Apple’s Developer ID certificate guide](https://developer.apple.com/help/account/certificates/create-developer-id-certificates)

#### Build the signed ZIP

Run `security find-identity -v -p codesigning` and copy the full Developer ID Application identity name into `signing_identity`. Record the SHA-256 printed by the verifier, then confirm the extracted app shows a `Developer ID Application` authority, the Hardened Runtime flag and a secure `Timestamp`. [Apple’s distribution signing guide](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)

```sh
signing_identity="Developer ID Application: Your Identity (TEAM_ID)"
release_root="$PWD/dist"
mkdir -p "$release_root"
release_dir="$(mktemp -d "$release_root/developer-id.XXXXXX")"

TUBI_DESK_CODE_SIGN_IDENTITY="$signing_identity" \
  TUBI_DESK_UPDATE_PUBLIC_KEY= \
  TUBI_DESK_OUTPUT_DIR="$release_dir/signed" make release-zip

signed_zip="$(find "$release_dir/signed" -maxdepth 1 -type f -name 'Tubi-Desk-*-macOS-*.zip' -print)"
make verify-release-zip ZIP="$signed_zip" CHECK_RESOURCES=1

package_dir="$release_dir/package"
ditto -x -k "$signed_zip" "$package_dir"
app="$package_dir/Tubi Desk.app"
codesign --display --verbose=4 "$app"
```

#### Submit the signed ZIP to Apple

Use a saved `notarytool` Keychain profile for the signing team. To create `tubi-desk-notary` once, supply your Apple Account email and Team ID, then enter an app-specific password at the secure prompt. [Apple’s app-specific password guide](https://support.apple.com/en-gb/102654) · [Apple’s notarisation workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow/)

```sh
xcrun notarytool store-credentials tubi-desk-notary \
  --apple-id "YOUR_APPLE_ACCOUNT_EMAIL" --team-id "YOUR_TEAM_ID"
```

Submit the exact signed ZIP you verified. Copy the returned submission ID into `submission_id` and wait for Apple’s result.

```sh
notary_profile="tubi-desk-notary"
xcrun notarytool submit "$signed_zip" --keychain-profile "$notary_profile"

submission_id="SUBMISSION_ID_FROM_APPLE"
xcrun notarytool wait "$submission_id" --keychain-profile "$notary_profile"
xcrun notarytool log "$submission_id" --keychain-profile "$notary_profile" \
  "$release_dir/apple-notarisation-log.json"
```

Continue when the status is `Accepted`. Review the log for issues and confirm its `sha256` matches the original signed ZIP.

#### Staple the ticket and rebuild the ZIP

Staple the ticket to the extracted app. Repack the whole directory so the app, `LICENSE` and `THIRD-PARTY-NOTICES.md` stay at the top level of the rebuilt ZIP. The original submission stays in `signed`.

```sh
xcrun stapler staple "$app"
xcrun stapler validate "$app"

archive_name="${signed_zip##*/}"
final_dir="$release_dir/notarised"
mkdir "$final_dir"
final_zip="$final_dir/$archive_name"
ditto -c -k --sequesterRsrc "$package_dir" "$final_zip"
```

#### Verify the rebuilt ZIP and its checksum

Verify the rebuilt archive and extract it again to check that the stapled ticket survived packaging. Gatekeeper should report `source=Notarized Developer ID`. Generate the SHA-256 file from the rebuilt ZIP and confirm it reports `OK`.

```sh
make verify-release-zip ZIP="$final_zip" CHECK_RESOURCES=1
verified_dir="$release_dir/verified"
ditto -x -k "$final_zip" "$verified_dir"
xcrun stapler validate "$verified_dir/Tubi Desk.app"
spctl --assess --type execute --verbose=4 "$verified_dir/Tubi Desk.app"

(
  cd "$final_dir" &&
    shasum -a 256 "$archive_name" > "$archive_name.sha256" &&
    shasum -a 256 -c "$archive_name.sha256"
)
```

Use the ZIP and its new checksum from `notarised` for the guest smoke test. Publication is a separate step.

### On-demand release build

In GitHub Actions, open **Build release ZIP**, choose **Run workflow**, and select the release branch. Before upload, the workflow runs the extracted executable in headless mode and checks that it can load the Tubi Desk and TMDB images from the packaged resources. To run the same check on a ZIP you built, add `CHECK_RESOURCES=1` to `make verify-release-zip`.

Download the **tubi-desk-release-zip** artifact from the successful run for the verified app ZIP and its SHA-256 file. Use that ZIP for the full upgrade smoke test in the isolated macOS guest and the separate release publication step.

### Build a release with automatic updates

Builds configured for signed updates offer the opt-in **Install updates automatically** setting under **Settings → Updates**.

Use Sparkle 2.10.1’s `generate_keys --account tubi-desk` to create the update signing key. Keep the private key in your Keychain or a protected signing environment. Set the build’s public key and macOS code signing identity before packaging.

```sh
export TUBI_DESK_UPDATE_PUBLIC_KEY="$(generate_keys --account tubi-desk -p)"
export TUBI_DESK_CODE_SIGN_IDENTITY="Developer ID Application: Your Identity"
make release-zip
```

The optional build embeds Sparkle’s sandbox installer service and verifies appcast and update signatures. Use an Apple Development identity for local testing and Developer ID signing and notarisation for distribution. The first update-enabled build is installed from its GitHub release.

After signing and any notarisation, place the final ZIP in an appcast staging directory. Generate the signed feed with Sparkle’s `generate_appcast --account tubi-desk --download-url-prefix <URL> <directory>`, where the prefix is the release’s versioned GitHub download URL with a trailing slash. Publish the ZIP and the resulting `appcast.xml` together on the GitHub release. The app reads the `appcast.xml` asset from the latest release. Use a higher `CFBundleVersion` for each update. [Sparkle publishing guide](https://sparkle-project.org/documentation/publishing/)

### Pre-release checklist

- [ ] Open the [Upgrade smoke test tools workflow](https://github.com/wwessex/Tubi-Desk/actions/workflows/upgrade-smoke-tools.yml) and confirm the run for the release commit passed. On that run’s **Summary** page, check the test count and runtime under **Offline smoke tests**, **Release ZIP verification** and **Player presentation tests**.
- [ ] Build the candidate with `make release-zip` or follow the [Developer ID signing and notarisation steps](#sign-and-notarise-the-standard-release-zip). Verify the final candidate with `make verify-release-zip ZIP="/path/to/candidate.zip"`, confirm its architecture and use that ZIP and its SHA-256 for the guest checks.
- [ ] Run the [upgrade smoke test](#pre-release-upgrade-smoke-test) in the isolated macOS guest with the previous published ZIP and this exact candidate ZIP. Confirm saved titles, Favourites, Collections and watched status survive a relaunch.
- [ ] Run the [Watchlist filter smoke test](#pre-release-watchlist-filter-smoke-test) against this exact candidate ZIP. Confirm Release Decade and Minimum IMDb Score work together and the pinned view restores both filters after an app restart.

After publishing, run the [post-release smoke test](#post-release-smoke-test) to confirm that **View on GitHub** opens the new release.

If Safari fails to select the expected release, run the [two-case Safari guard check](#controlled-safari-background-tab-check) with `--check-guard` in the isolated macOS guest.

### Pre-release upgrade smoke test

The [macOS CI check](.github/workflows/upgrade-smoke-tools.yml) builds both guest helpers, validates the scripts, and tests ZIP and version checks offline with synthetic archives. Run those tests locally with `python3 -B -m unittest discover -s Tests/UpgradeSmokeTools -v`. Run the end-to-end upgrade in the isolated macOS guest using the steps below.

Run the smoke test with the previous published ZIP and the candidate ZIP. You need Python 3.8 or later and the Xcode toolchain on the host, plus an isolated macOS 15 or later guest of the same architecture with an English desktop session. The helpers require the account that is signed in to the guest desktop.

From the checkout, build the two helpers into a dedicated host directory. This Tart example assumes an existing QA VM with the [Tart Guest Agent](https://tart.run/blog/2025/06/01/bridging-the-gaps-with-the-tart-guest-agent/) installed. Set `TUBI_SMOKE_VM` to its name and make sure `tart` is on your path.

```sh
qa_share="$HOME/tubi-upgrade-qa"
export TUBI_SMOKE_VM=tubi-qa
bash scripts/build-upgrade-smoke-helpers.sh "$qa_share"

cat > "$qa_share/guest" <<'SH'
#!/bin/sh
set -eu
exec tart exec "${TUBI_SMOKE_VM:?Set TUBI_SMOKE_VM to your isolated QA guest name}" "$@"
SH
chmod +x "$qa_share/guest"
```

Start the VM with the host directory mounted read-only as `QA`. With the same `qa_share` path and `TUBI_SMOKE_VM` value, leave this command running in a separate shell. [Tart directory sharing](https://tart.run/quick-start/#mounting-directories)

```sh
tart run --no-graphics "--dir=QA:$qa_share:ro" "$TUBI_SMOKE_VM"
```

With the guest signed in, check that both helpers have access.

```sh
guest_share="/Volumes/My Shared Files/QA"
"$qa_share/guest" "$guest_share/guest-ax-autoplay" check
"$qa_share/guest" "$guest_share/guest-input" check
```

If either probe reports that access is unavailable, use the guest’s console or remote display to review **Privacy & Security → Accessibility** in the guest. Authorise the helper or its launcher as identified by macOS, then repeat the probes. [Apple’s Accessibility permission guide](https://support.apple.com/en-ie/guide/mac-help/mh43185/27/mac/27)

Quit any running copy of Tubi Desk with the production bundle identifier in the guest, then run the smoke test from the host. You can also pass an existing guest transport to `--guest` if it forwards the executable and its arguments unchanged to the signed-in guest account.

```sh
python3 scripts/upgrade-smoke.py \
  --guest "$qa_share/guest" \
  --share "$qa_share" \
  /path/to/previous-release.zip /path/to/candidate.zip
```

The default guest mount is `/Volumes/My Shared Files/QA`. Set `--guest-share` if your mount differs. The test uses *Black Friday* (2021) and *Mama* (2013) from Tubi. If the guest catalogue changes, pass `--film "Title" "https://tubitv.com/movies/…"` twice to supply two available films with different names. TMDB access is unnecessary.

For v1.19.2 build 47 only, the test selects **Tubi Website** and waits up to 25 seconds for the homepage and its Play controls before opening the first film. This lets the older app finish its automatic homepage navigation. The candidate opens the first saved film immediately after launch, without a warm-up or retry. **Candidate cold start** requires the correct film ID, heading and **Show Local Watchlist** button.

The test sets the guest's existing library aside, creates the fixture in the previous app, and swaps in the candidate at the same path. It checks the Watchlist, Favourites, both collection memberships and watched status after upgrade and relaunch. Builds that already support watched status also have that value checked across the upgrade.

Each run prints its report directory and writes `report.json` with the result of each check. An incomplete or failed run exits non-zero. The test restores the guest's original library on exit. If the process is forcibly stopped, use the staged guest script from that run to restore the library before retrying. Replace `upgrade-smoke-RUN` with the reported directory name.

```sh
/path/to/qa/guest /bin/bash \
  "/Volumes/My Shared Files/QA/upgrade-smoke-RUN/upgrade-smoke-guest.sh" \
  restore "/Volumes/My Shared Files/QA" upgrade-smoke-RUN
```

### Pre-release Watchlist filter smoke test

Use the [same isolated guest and helper setup](#pre-release-upgrade-smoke-test). Build both helpers from this checkout before mounting the QA share. If a running Tart guest still sees older helpers, remount the updated share or use a fresh QA directory. Quit Tubi Desk in the guest before starting. Use the candidate ZIP and the SHA-256 recorded by `make verify-release-zip`.

```sh
candidate_zip=/path/to/Tubi-Desk-1.6.0-macOS-arm64.zip
candidate_sha256='<SHA-256 printed by the ZIP verifier>'

python3 -B scripts/watchlist-smoke.py \
  --guest "$qa_share/guest" \
  --share "$qa_share" \
  --sha256 "$candidate_sha256" "$candidate_zip"
```

Use `--guest-share` if the mount differs from `/Volumes/My Shared Files/QA`. The runner creates a disposable library from a checked-in fixture with 1990s titles scored 7.8, 7.0 and 6.9, one 1990s title with no score, and a 2021 title scored 9.1. The app reads the scores from a local IMDb-format dataset. The run needs no live IMDb scores or TMDB credential.

At **1990s** and **7/10**, two titles must appear, including the title scored exactly 7.0. The test checks the unavailable-score notice and confirms that **No Minimum** brings back the unscored title. It saves and pins the combined view, quits and relaunches the app, then checks the saved view’s identity, sidebar entry, picker values and visible results.

The runner prints a report directory with `report.json` and accessibility snapshots including `pinned-view-relaunch.txt`. It checks that Watchlist film records are unchanged and compares fingerprints of the guest’s original library before and after restoration. An unsuccessful check exits non-zero. For a forcibly interrupted run, use the [guest restoration procedure](#pre-release-upgrade-smoke-test) with the run directory printed by this command.

### Post-release smoke test

After publishing, confirm the expected stable tag is listed as **Latest** on GitHub. Verify the older test ZIP against its matching SHA-256 file. Use a ZIP with **Check for Updates…** enabled for the manual GitHub update flow. To test v1.13.0, download `Tubi-Desk-1.12.2-macOS-arm64.zip` and its matching `.zip.sha256` file from the published v1.12.2 release. [Latest release](https://github.com/wwessex/Tubi-Desk/releases/latest) · [Published v1.12.2 release and assets](https://github.com/wwessex/Tubi-Desk/releases/tag/v1.12.2)

Use `--preflight-only` to check the ZIP on the host without starting the guest or mounting a shared directory. This validates the archive and its app metadata, including the Tubi Desk bundle identifier, manual update configuration and version relative to the expected release. It prints the version, build number and SHA-256, and exits non-zero if validation fails.

```sh
python3 -B scripts/post-release-smoke.py --preflight-only \
  --sha256-file /path/to/Tubi-Desk-1.12.2-macOS-arm64.zip.sha256 \
  /path/to/Tubi-Desk-1.12.2-macOS-arm64.zip v1.13.0
```

Add `--json` to write a JSON report to standard output. Redirect it with `> preflight-report.json` to save it. The report includes `expectedTag`, the `checks["Test build"]` result and any validation `error`. It includes the version, build and computed SHA-256 under `testBuild` once those values are available, and `expectedSHA256` once the checksum file is parsed. A failed validation still prints a diagnostic to standard error and exits with status 1.

Use the [same isolated guest and helper setup](#pre-release-upgrade-smoke-test), rebuilding the helpers from this checkout for the browser URL check. Quit any running Tubi Desk instance in the guest. The guest’s default browser must be able to open GitHub and expose the active page URL to Accessibility. The check has been exercised with Safari.

```sh
python3 -B scripts/post-release-smoke.py \
  --guest "$qa_share/guest" \
  --share "$qa_share" \
  --sha256-file /path/to/Tubi-Desk-1.12.2-macOS-arm64.zip.sha256 \
  /path/to/Tubi-Desk-1.12.2-macOS-arm64.zip v1.13.0
```

Both modes accept the optional `--sha256-file` with a single SHA-256 entry and exit with an error if the file is invalid or the checksum differs. The guest run verifies the staged ZIP before contacting the guest.

The command checks that **Update Available** names the expected version and that **View on GitHub** opens the exact tagged release in the guest browser. It first opens the repository’s releases list so an already-open release page cannot satisfy the check. It uses a disposable library and restores the original on exit. If interrupted forcibly, use the same [guest restoration procedure](#pre-release-upgrade-smoke-test) with the report directory printed by this run.

The command prints separate results for both controls and writes `report.json` with the input build and SHA-256, expected tag and URL, the URL observed in the browser and the elapsed browser wait. Any failed or incomplete check exits non-zero. Use `--guest-share` if the guest mount differs from `/Volumes/My Shared Files/QA`.

For Safari, use one window with the tab bar visible and close any existing tab for the target release. The test checks for a match before clicking. If the releases list stays selected for 25 seconds, the test can verify a single new background tab. It selects the unique match and allows five seconds for the active web page to show the exact tagged URL. A matching title alone cannot pass. A wrong release URL, ambiguous match or missing tab count prevents background verification.

The 25-second foreground and five-second post-selection checks accept only replies received before their respective deadlines. The report lists any complete replies received at or after the cutoff under `lateBrowserPages`.

The report records a successful `destination` as `foreground` or `background`. For a background tab, compare `safariBeforeClick`, `safariDiagnostics` and `selectedTabURL`. Use `--require-active-tab` to require the exact URL within the original 25 seconds without selecting a tab. The controlled Safari check below uses this strict mode.

#### Controlled Safari background-tab check

Use the same isolated guest, read-only share and rebuilt guest helpers as the standard smoke test. Set Safari as the guest’s default browser, use an English desktop session and quit Tubi Desk in the guest before starting. Close any Safari tabs already showing the expected release. If Safari reports a matching tab before **View on GitHub** is clicked, the run stops and asks you to close it. The command simulates a rejected accessibility press, forwards the smoke test’s real guest click and keeps the releases list selected while the tagged release is in another tab. The smoke-test process measures the browser wait.

```sh
python3 -B scripts/post-release-safari-timeout-qa.py \
  --guest "$qa_share/guest" \
  --share "$qa_share" \
  --sha256-file /path/to/Tubi-Desk-1.12.0-macOS-arm64.zip.sha256 \
  /path/to/Tubi-Desk-1.12.0-macOS-arm64.zip v1.12.1
```

The QA command exits successfully when the standard smoke test fails at **View on GitHub** after the real 25-second deadline, records the releases list as Safari’s selected address and finds the expected release in another tab. It also compares the guest library fingerprint before and after restoration. The printed evidence directory contains the smoke log, Safari control trace and fingerprints. The log identifies the standard smoke test’s JSON report and, if needed, its [guest restoration command](#pre-release-upgrade-smoke-test).

Add `--check-guard` to the same command to exercise both cases in one run. Start with the expected release closed in the guest and Safari set to open pages in tabs. The runner opens the release in a test tab, selects the releases list and verifies that the guard blocks the click. It closes the test tab, repeats the smoke test, and verifies the 25-second timeout. The runner also closes the tagged tab created by the second run so the check can be repeated.

The printed **Safari guard check report** links to each case’s evidence and records the **View on GitHub** press attempts and guest clicks, the smoke-test exit status and the library fingerprints before and after each run. It also records the elapsed browser wait for the controlled timeout. Both cases must restore the library. If either case fails, inspect its smoke log and the guard report before retrying.

## Live service checks

The automated tests cover Tubi routes, local-library persistence, release metadata, ratings matching, autoplay and video presentation controls.

Live checks in an isolated macOS 26.6.2 guest on a UK connection confirmed that Home (**Browse Tubi**), Films, TV Shows, Horror, Thrillers, Sci-fi Thrillers and Cult Classics opened their catalogue pages. IMDb and TMDB scores appeared for a film, a series and an episode, and their badges opened the corresponding provider pages. Scores also appeared when opening titles from Search. Using Back and Forward between titles opened from Discover restored each title’s scores.

On *Black Friday* (2021), both the in-video Picture in Picture button and the **View** menu opened the Floating Player. Playback continued after restoring the window. Native system Picture in Picture from Tubi Desk remains unverified in this guest.

Earlier checks in the same guest confirmed that existing saves for the 2007 and 2021 films *Black Friday* acquired distinct release years, retained them after relaunch and displayed separate IMDb scores. A UK film and TV episode started with Autoplay on, stayed paused with it off and could be started manually. The Off setting survived a relaunch.

Catalogue availability, account sign-in, ads and protected playback depend on Tubi and WebKit. Check the first ad break, subtitles, full-screen controls and accessibility on your setup. For a playback or sign-in problem, try **Open in Browser**. Your browser and Tubi Desk each keep their own Tubi session. Live TMDB lookups require a valid read access token.

Tubi officially supports Safari, Chrome, Firefox and Edge for web playback. [Tubi’s supported browsers](https://tubitv.com/static/supported-browsers)
