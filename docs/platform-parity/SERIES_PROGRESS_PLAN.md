# Series Progress for saved shows

Proposed behaviour and test plan for macOS and Windows, based on `main` at `cbd69bb`. A viewer can open a saved show, see which episodes they have watched, resume a specific episode and find the verified next episode. The design covers local Watchlist shows and uses Tubi's public catalogue through the existing lookup paths.

## The Series Progress view

Add **Series Progress** to the Watchlist actions for a saved title of kind **TV Series**. Open a native detail view in the existing library content area. **Back to Watchlist** returns to the selected show with its previous filters, scroll position and keyboard focus.

- Show the saved series title, the primary viewing action and a season picker. Start on the season containing that action. When browsing without a viewing action, open the first listed season.
- Present the selected season in a list with episode names, source episode labels, **Watched** or **Unwatched** status and a saved time when present. Both **Watched** and a saved time can appear on one row. Display a season total such as **4 of 13 episodes watched** when the catalogue provides a complete, consistent season count. For incomplete listings, show the known watched count with **Episode list incomplete**.
- On a verified episode row, show **Resume on Tubi** when a checkpoint is present, **Rewatch on Tubi** when watched with no checkpoint and **Open on Tubi** otherwise. Put **Mark Watched** or **Mark Unwatched** in the row action menu. **Rewatch on Tubi** uses the normal open path without a Tubi Desk seek. Tubi's player can apply its own account position.
- Use stable season keys and episode IDs for row identity, selection and accessibility. Follow the platform's native Tab order, selection keys and context-menu commands. Accessible row names include the episode label and title, watched state and saved time when present. A lookup or watched-state update keeps the selected season and focus. If a row leaves the current list, move focus to the nearest remaining row in that season or to the season picker when the list becomes empty. Announce a committed status change or an availability change once.

On macOS, extend the SwiftUI Watchlist actions in [LibraryView](../../Sources/TubiDesk/Views/LibraryView.swift) and route the detail through [DeskWindow](../../Sources/TubiDesk/Views/DeskWindow.swift). On Windows, use the WinUI row menu and existing library navigation in [LibraryPages](../../Windows/src/TubiDesk.Windows/LibraryPages.cs). Keep episode rows and action controls stable when their labels change, following the pattern used by the current Continue Watching views.

## Catalogue and links

The saved series route and catalogue ID identify the show. Identify each episode by its exact `tv-shows/<id>` and verify its parent against the normalised series ID. Locale, slug, season number and display name serve navigation or presentation. The existing [shared identity contract](SHARED_DATA_CONTRACTS.md) and native URL parsers handle URL normalisation.

Share an ordered season projection from [TubiSeriesCatalogue](../../Sources/TubiDesk/Site/TubiSeriesCatalogue.swift) and [SeriesCatalogue](../../Windows/src/TubiDesk.Core/SeriesCatalogue.cs). Extend their existing document, canonical-route and snapshot validation to expose season membership and completeness. For an episode action based on the current catalogue, require all of the following.

1. The current series or season catalogue includes the episode ID in its ordered records.
2. Use one distinct canonical episode link from the accepted series or matching season document. Duplicate copies of the same canonical link count once. Several distinct targets leave the action unavailable. If both ordered documents agree and supply only the ID, query Tubi’s episode-ID route in the same locale. Follow only redirects for that episode and locale, and require one distinct canonical link in the episode response. A conflicting season number also leaves the recovered action unavailable.
3. A public episode lookup confirms the same episode ID and parent series, with the episode available. Use the current [macOS lookup](../../Sources/TubiDesk/Site/TubiPublicSeriesLookup.swift) and [Windows lookup](../../Windows/src/TubiDesk.Infrastructure/PublicTitleLookup.cs). Revalidate the selected episode on activation. For **Open Next Episode**, also revalidate the anchor and the exact successor returned by the existing resolver.

Use the ordered records for membership and order. Use verified episode details for labels, including numbering that continues across seasons. A record can appear with **Episode details unavailable** while its link or title is being checked. Keep it non-actionable until identity and availability are confirmed. Show the selected season first, fetch details lazily, reuse the existing request bounds and cancel work when the view or region changes. A late response can apply only to the series, region and request that are still current. Browsing the detail page leaves the visible player and its Tubi session undisturbed.

### Unavailable and incomplete listings

| Catalogue state | Behaviour |
| --- | --- |
| A verified listing is available | Show the verified order and progressively enable eligible episode actions. |
| A season or individual episode is missing, ambiguous or fails verification | Show the confirmed portion and **Episode list incomplete** where applicable. Keep saved status for missing episodes. Only actionable rows can open, and an ambiguous immediate successor leaves **Open Next Episode** unavailable. |
| Tubi explicitly marks the listing unavailable, or a request fails | Keep the show and its local watched flags and checkpoints. Display **Series unavailable on Tubi** for a confirmed unavailable page or **Couldn’t load episodes** for a failed lookup. Show the last verified labels as saved information, or known local episodes if there is no cached listing. Use **Try Again** to refresh. |
| The listing returns | Reconcile by series and episode IDs, then update labels, counts and valid actions. Existing flags and saved seconds survive catalogue refresh and reordered episodes. |

Scope a last verified listing to its region and locale. A cached ordering is display data. **Resume on Tubi** can still open an explicitly selected known checkpoint when an independent current check of its previously verified episode link confirms the exact episode and parent and Tubi reports it available. **Open Next Episode** needs fresh catalogue evidence. **View Series on Tubi** can open the saved, validated series route as an explicit navigation action. It supplies no episode seek or autoplay change.

## Watched status, checkpoints and rewatches

Treat the watched flag as a durable answer to whether the viewer has seen an episode. Treat the checkpoint as a saved position in the current viewing. Series counts use watched flags associated with verified episodes in the listed season. They are independent of checkpoint duration and of the parent show's Watchlist watched checkbox.

Use the existing watched flag for an episode saved individually in the Watchlist. For other verified episodes, keep sparse local watched records keyed by episode ID and verified parent ID. Include an explicit unwatched value so a catalogue refresh or legacy completion cannot reapply a cleared mark. Saving or removing an individual episode transfers its effective flag between these representations. Recording a watched flag for an episode in Series Progress lets the Watchlist continue to contain only titles the viewer saves.

| Event | Watched status | Resume and Continue Watching |
| --- | --- | --- |
| Mark Watched in Series Progress | Set this episode watched and update the season count. | Retain any saved checkpoint, position and queue order. |
| Mark Unwatched in Series Progress | Clear this episode's watched flag and retain the explicit choice across relaunch. | Retain any checkpoint and preserve the existing next-suggestion dismissal. The Series Progress header stops treating this episode as a finished anchor. |
| Pause during an initial viewing or rewatch | Keep the existing watched flag. A rewatch stays watched. | The existing player writes a verified checkpoint for that episode. The row offers **Resume on Tubi** from that time. |
| Verified playback ends, or the viewer chooses **Mark Episode Finished** in Continue Watching | Set the verified episode watched once. | Keep the existing finish transition from an active checkpoint to a finished marker. Undo of the manual finish restores the prior watched flag, checkpoint and ordering when that edit still owns the episode state. |
| Dismiss a next-episode suggestion or remove a checkpoint in Continue Watching | Keep the episode's watched flag. | Apply the existing scoped dismissal or removal and its Undo. A dismissed suggestion stays dismissed in Series Progress. |
| Select Rewatch on Tubi | Keep watched status and permit a new viewing of the same episode. | Open the verified episode through the normal player path. Record new progress only after playback is observed. Opening a page alone leaves the file contents and counts intact. |

The dedicated Series Progress actions update watched status only. Existing Watchlist and Watch Next commands retain their diary and queue behaviour. Existing diary entries, including manually logged rewatches, remain historical records. Editing or removing a diary entry leaves the episode flag and checkpoint intact. Playback guards for the actual title, duration, media and active player continue to exclude trailers, ads and stale samples.

### Which action comes first

Apply the following order when opening the series. Recalculate when the user changes watched status or saves new progress. Keep a stable control identity when the action label changes.

1. If this series's latest Continue Watching entry is a finished, undismissed episode that is still watched, consider its **immediate** verified successor. If the successor has an active checkpoint, offer **Resume on Tubi** at its saved position. If it is unwatched and has no checkpoint or terminal state, offer **Open Next Episode**. If it is already watched with no checkpoint, continue to the next rule.
2. Offer **Resume on Tubi** for the most recently saved usable checkpoint in the show, including a rewatch. Other episodes remain selectable in the list. If an action loses verification during activation, keep focus in the view and show the relevant availability message.
3. On a show with no recorded viewing or watched state, offer **Start Series** for a verified first episode in a complete opening season. Otherwise offer **View Series on Tubi**.

Use the current successor resolver's ordering. The season rollover may use the first listed episode of the next contiguous season, even when the published episode label is E16. A gap, an empty next season or an unverified candidate leaves that rule without a successor. Starting, resuming and opening the next episode all use existing playback and retry paths. **Autoplay Off** leaves Play to the viewer. **Autoplay On** applies only after a viewing action is chosen.

### Upgrade and persistence

Keep the existing per-episode checkpoints and terminal markers authoritative for resume and dismissal. On upgrade, initialise watched status from an existing saved episode's flag if present. For an unsaved episode with no watched record, a retained finished or dismissed marker can seed a watched flag after parent verification. A partial checkpoint alone leaves the episode unwatched. Record adoption per episode so it happens once and an explicit choice survives. Retain records with unknown parents in their existing stores until lookup verifies membership.

Use a local library-owned record for sparse watched flags, separate from the portable backup payload. On macOS it can join the library's SwiftData transaction for transfers involving a saved episode. On Windows the library reader currently uses the portable backup codec. Keep the new local state and its recovery data outside `Library.json`'s current portable shape. Serialise transfers and finish operations per episode. A finish or its Undo that touches both stores needs recoverable persistence with expected revisions, before and after states and an idempotent retry or recovery marker. Publish success and focus changes after the intended writes commit. On a failure, preserve the prior visible state and show a retryable error. An interrupted write must recover on restart without replaying over a newer checkpoint or manual edit.

Keep [v1–v4 backup behaviour](SHARED_DATA_CONTRACTS.md) intact. The existing saved-title flags and optional v4 checkpoints and dismissals continue to export and restore through their current fields. Sparse Series Progress flags for unsaved episodes and cached listings stay on this device in the first release. A progress-only restore changes checkpoints only. A library merge retains its current saved-title merge rules. Neither operation treats an absent sparse flag as a deletion.

## Test plan

Proposed checks for the implementation. Use the same deterministic cases in Swift and .NET. The [catalogue fixtures](../../Shared/TestFixtures/Series) and [Swift](../../Tests/TubiDeskTests/SeriesCatalogueTests.swift) and [.NET](../../Windows/tests/TubiDesk.Integration.Tests/SeriesResolverTests.cs) resolver tests are the starting point.

| Case | Expected result |
| --- | --- |
| Saved show with no playback and a verified opening season | **Start Series** opens the first catalogue episode. No checkpoint or watched flag is written until playback or a mark occurs. |
| Existing watched episode, existing unwatched episode, active 165-second checkpoint, finished marker and dismissed marker | Upgrade keeps each saved flag and each progress record. Only verified, unsaved terminal records seed new watched flags. Opening the view twice and relaunching keep the same counts. |
| Mark a paused episode watched, then unwatched | Only that episode's watched flag and season count change. Its 165-second checkpoint, other episodes and queue retain their exact values. Saving and removing that episode preserves its effective flag. |
| Rewatch a watched episode, pause, relaunch and finish | Keep watched status throughout. Resume at the newly saved position after relaunch. On verified completion, commit the finished state and watched flag once. A duplicate completion or a stale callback does not change a newer manual edit. |
| Mark Episode Finished, then Undo | Restore the exact checkpoint, order and prior flag, including the already-watched rewatch case. Repeat with newer progress or a newer watched edit and verify that the old Undo cannot replace it. |
| Normal successor and season rollover | Use the captured Degrassi High transitions `200028793 → 200028792` and `200028779 → 200028778`. The rollover selects season 2 and preserves the E16 label. Repeat with a successor checkpoint and confirm **Resume on Tubi** uses that episode's position. |
| Season 2 publishes only episode IDs | Resolve the published E16 and E17 links through Tubi’s episode-ID route. Repeat with a wrong-parent episode, a different locale, conflicting canonical links or mismatched season order. Preserve checkpoints and withhold actions for rejected results. |
| Otherwise finished series, season gap, empty season, already-watched successor, dismissed suggestion | No next-episode action skips over the immediate successor. A valid checkpoint can still be resumed. The saved show's series route remains the browse fallback. |
| Tubi listing unavailable, timeout, partial season and a successful retry | Use the McLeod’s Daughters fixture for confirmed unavailability and synthetic errors for the other cases. Preserve watched state and checkpoints on all failures. Omit a misleading season total, and recover ordering by ID when verified data returns. |
| Missing, duplicate, ambiguous, renamed or wrongly scoped links | Identical canonical links deduplicate. Conflicting links, parent mismatches and wrong episode IDs withhold the action. Reject an invalid redirect or link that changes between display and click. Renamed labels retain their stored state. |
| Stale catalogue and interrupted writes | Switch series or region while a request is outstanding. Confirm the late response leaves the new view alone. Inject failures before and between writes; on relaunch verify one consistent finish or the original state, without overwriting later edits. |
| Backups and existing library behaviour | Round-trip existing v1–v4 files on both platforms. Verify progress-only restore, dismissal and partial imports, and exercise film resume, Watch Next completion Undo and Viewing Diary regressions. New sparse flags and cached listings remain readable locally after restore and relaunch. |

### Isolated guest checks

1. Run Swift tests and the Windows [offline test suites](../windows/TESTING.md). Compare the same fixture outcomes, projected labels, selected episode ID, action and checkpoint values across platforms.
2. Run the native view in the isolated Apple silicon macOS, Windows 11 x64 and Windows 11 ARM64 guests with disposable profiles. On a controlled player, exercise Start, Resume, Rewatch and rollover with Autoplay off and on. Check the title ID, Play interaction, actual advancing timeline and saved time after relaunch. Only Resume should apply the saved Tubi Desk seek. Include wrong-title, trailer and advert observations and confirm each leaves watched status intact.
3. Use VoiceOver and Narrator to open Series Progress from Watchlist, choose a season, read and toggle a row, return to Watchlist, and trigger a catalogue refresh while on a row. Capture the spoken state and focus before and after. Repeat with partial and unavailable listings and confirm the status announcement occurs once and each usable action remains keyboard reachable.
4. Recheck a normal successor, rollover and a missing or unavailable listing against current public Tubi pages in the guests. Confirm the canonical link, series and episode IDs, availability and visible fallback. Use fixture results for deterministic coverage when live availability varies. Preserve only sanitised evidence and restore the guest profiles.

The feature is ready for review when the fixture decisions agree across both implementations, the guests preserve checkpoints and watched state across relaunch and catalogue errors, and keyboard and screen-reader checks pass on all three guests.
