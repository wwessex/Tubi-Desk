# Tubi Desk

Tubi Desk is an unofficial native macOS companion for Tubi. It wraps Tubi’s public website in a SwiftUI window for catalogue browsing, search, account access and playback. Tubi’s embedded web player handles video, subtitles and advertising.

## Watch and organise

- Open a title through **Discover**, **Search Tubi** or **File → Open Tubi Link**. The toolbar includes **Open in Browser** for continuing in your default browser.
- Select **Add to Local Watchlist** on a title page. Use the heart and actions menu on a Watchlist row to add that title to Favourites or to one or more custom collections. These lists are stored on this Mac. Removing a title from the Watchlist also removes it from Favourites and its collections.
- Open **Tubi List & History** to access your Tubi account’s **My List** and viewing history. Use **Tubi Account** for account settings. Tubi opens its sign-in form when the requested page needs an active session.
- Go to **Tubi Desk → Settings → Playback → Autoplay**. **On** allows Tubi to start videos automatically. **Off** waits for you to select **Play** in the Tubi player, so you can read the description first. The switch persists across launches. Changing it reloads the open Tubi page and starts a new embedded browsing history.

## Release years and film ratings

A saved title shows its release year when Tubi publishes one. Open a title saved by an older build once to pick up its year. The year then appears in the Watchlist, Favourites and Collections across launches. The local library stores titles by Tubi catalogue ID, so films with the same name keep separate entries.

Open **Tubi Desk → Settings → Ratings** to configure a source. Scores appear when the source has a rating for the exact IMDb title ID published by Tubi.

- **IMDb** accepts the official `title.ratings.tsv.gz` or uncompressed `title.ratings.tsv` file for personal, non-commercial use. Replace the file to refresh the snapshot. [IMDb datasets](https://data.imdb.com/non-commercial-datasets/)
- **TMDB** resolves films through its documented API. Supply a read access token with permission for your use. Tubi Desk saves the token in Keychain. [TMDB API access](https://developer.themoviedb.org/docs/authentication-application) · [TMDB terms and attribution](https://developer.themoviedb.org/docs/faq)
- **Rotten Tomatoes** provides application access through its licensing programme. Display is pending approved data access. [Rotten Tomatoes licensing](https://www.rottentomatoes.com/help_desk/licensing)

## Build and test

Build with Xcode 26 or later. Tubi Desk targets macOS 15 or later and builds for the architecture of the development Mac. The project guards macOS 26-only interface APIs with runtime availability checks.

```sh
git clone https://github.com/wwessex/Tubi-Desk-macOS.git
cd Tubi-Desk-macOS
make test
make app
```

`make app` produces `dist/Tubi Desk.app` with a local ad-hoc signature and verifies the bundle. If your checkout lives in a synced folder, point `TUBI_DESK_OUTPUT_DIR` at a local, unsynced directory so the sync provider does not alter the signed bundle’s metadata.

## Live service checks

The automated tests cover Tubi routes, local-library persistence, release metadata, ratings matching and the WebKit autoplay policy. In an isolated macOS 26.6.2 guest, the UK catalogue tests confirmed that existing saves for the 2007 and 2021 films *Black Friday* acquired distinct release years, retained them after relaunch and displayed their separate IMDb scores from the imported dataset. The same guest verified that a UK film and TV episode started with Autoplay on, stayed paused with it off, and could be started manually. The Off setting survived a relaunch.

Catalogue availability, account sign-in, ads and protected playback depend on Tubi and WebKit. Check the first ad break, subtitles, full-screen controls and accessibility on your setup. For a playback or sign-in problem, try **Open in Browser**. Your browser and Tubi Desk each keep their own Tubi session. Live TMDB lookups require a valid read access token.

Tubi lists web access in the UK and officially supports Safari, Chrome, Firefox and Edge. [Tubi supported devices](https://tubitv.com/help-center/About-Tubi/articles/4409969055259) · [Tubi supported browsers](https://tubitv.com/static/supported-browsers)

## Discover artwork

The Discover screen uses original artwork generated with the built-in image tool. The JPEG assets are in `Sources/TubiDesk/Resources`.

<details>
<summary>Image generation prompts</summary>

**Cinema hero**

> Use case: photorealistic-natural. Original editorial artwork for a macOS film discovery app, very wide landscape roughly 2.6:1, to be cropped to a 2.5:1 hero. Cinematic still of a retro independent cinema exterior at blue hour on a rainy London side street, an elegantly lit blank marquee, purple neon lining the canopy, plum and ink-blue night, warm pale amber spill from the glass doors reflecting on wet tarmac. The right two-thirds carry the theatre geometry and the doorway is near the right third; the left 40% is nearly black shadow with subdued rain haze, suitable for white native SwiftUI text laid over later. Keep ground and roof within the middle horizontal 70% for safe cropping. Real cinematic composition, shot on 35mm film, premium high-end contemporary editorial colour grade, atmospheric with richer highlights on the right. No people necessary. Do not render any legible characters, logos, graphic overlay, interface, badges, layout or borders. Artwork only.

**Genre artwork**

> Use case: photorealistic-natural. Create one production artwork sheet composed of exactly four cinematic film stills in an edge-to-edge 2x2 contact sheet, equal rectangular quadrants, no gutters, no divider lines, no frames, no graphic overlays and no text. Overall wide 16:9. Each quadrant will be cropped out into a standalone macOS film genre tile, with no overlap across quadrant boundaries. Position visual interest within the centre-right of each quadrant, with lower edges moderately dark for overlaid labels to be added separately. Top-left HORROR: distant dark hilltop stone house seen from a low angle with a single crimson window, bare trees and plum/red ground fog at late night, no human figures. Top-right THRILLER: a lone distant silhouette at the vanishing point of a rain-soaked alley, cyan practical lighting and warm amber street lamps. Bottom-left SCI-FI: observatory in a dark desert beneath a huge violet-blue eclipsed planet, crisp atmospheric light. Bottom-right CULT CLASSICS: a pair of retro American muscle car taillights on an isolated desert highway under sunset-orange clouds and mauve distant mountains, car low and right, fine analogue texture. All four have distinct restrained colour grades, dark luminous high-end screening programme imagery, realistic photography and compelling graphic silhouettes. No letters, no watermark, no typography, no decorative marks. Put the crossing of the four straight edges at the exact image centre.

</details>
