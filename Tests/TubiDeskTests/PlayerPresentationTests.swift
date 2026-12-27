import JavaScriptCore
import Testing
import WebKit
@testable import TubiDesk

@MainActor
struct PlayerPresentationTests {
    @Test
    func expansionPreservesTheVideoAndRestoresTheSiteControl() throws {
        let context = try makeContext()
        #expect(context.evaluateScript("tubiDeskPresentation.expand('theatre')")?.toBool() == true)
        #expect(context.evaluateScript("stage.hasAttribute('data-tubi-desk-stage')")?.toBool() == true)
        #expect(context.evaluateScript("video.parentElement === wrapper")?.toBool() == true)
        #expect(context.evaluateScript("document.documentElement.getAttribute('data-tubi-desk-expanded')")?.toString() == "theatre")
        #expect(context.evaluateScript("tubiDeskPresentation.expand('floating'); document.documentElement.getAttribute('data-tubi-desk-expanded')")?.toString() == "floating")
        #expect(context.evaluateScript("tubiDeskPresentation.expand('fullScreen', 'Exit full screen keyboard shortcut f'); button.getAttribute('aria-label')")?.toString() == "Exit full screen keyboard shortcut f")
        #expect(context.evaluateScript("document.documentElement.getAttribute('data-tubi-desk-expanded')")?.toString() == "fullScreen")
        #expect(context.evaluateScript("tubiDeskPresentation.expand('browsing'); button.getAttribute('aria-label')")?.toString() == "Full screen keyboard shortcut f")
        #expect(context.evaluateScript("document.documentElement.hasAttribute('data-tubi-desk-expanded')")?.toBool() == false)
        #expect(context.evaluateScript("stage.hasAttribute('data-tubi-desk-stage') || wrapper.hasAttribute('data-tubi-desk-layer')")?.toBool() == false)
        #expect(context.exception == nil)
    }

    enum PlayerShell: CaseIterable {
        case macOS, windows

        @MainActor
        func script() throws -> WKUserScript {
            switch self {
            case .macOS:
                return TubiPlayerPresentation.script
            case .windows:
                let scriptURL = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .appending(path: "Windows/src/TubiDesk.Windows/Browser/Presentation.js")
                let source = try String(contentsOf: scriptURL, encoding: .utf8)
                return WKUserScript(source: "globalThis.presentWindowsPlayer = \(source);",
                                    injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)
            }
        }
    }

    @Test(arguments: PlayerShell.allCases)
    func theatreCoversPagePanelsAndPreservesThePlayerAndItsControls(shell: PlayerShell) async throws {
        let view = try await loadPlayer("""
            <!doctype html><title>Player presentation fixture</title>
            <nav id="site-nav"><svg data-test-id="icons-menu"></svg>Site navigation</nav>
            <main>
              <div style="position: relative; z-index: 0">
                <section>
                  <div><video style="width: 640px; height: 360px"></video></div>
                  <nav id="player-nav"><svg data-test-id="icons-menu"></svg><button>Playback options</button></nav>
                  <div id="ad" role="status">Advertisement</div>
                </section>
              </div>
              <aside id="details" style="position: fixed; top: 0; right: 0; z-index: 10">
                <button>Details</button>
              </aside>
            </main>
            <div id="advert-check" style="width: 1px; height: 1px"></div>
            """, script: shell.script())

        let isWindows = shell == .windows
        for (mode, siteNavVisible, detailsVisible) in [
            ("browsing", true, true), ("fullScreen", isWindows, isWindows),
            ("browsing", true, true), ("theatre", false, false),
            ("fullScreen", isWindows, isWindows), ("theatre", false, false),
            ("floating", isWindows, true), ("browsing", true, true),
            ("theatre", false, false), ("browsing", true, true),
        ] {
            let result = try await view.callAsyncJavaScript("""
                const visible = element => element.getClientRects().length > 0 &&
                    getComputedStyle(element).visibility === "visible";
                const video = document.querySelector("video");
                const present = globalThis.presentWindowsPlayer ?? tubiDeskPresentation.expand;
                if (!present(windows ? mode.toLowerCase() : mode)) return null;

                // The site may mount another panel after the player is expanded.
                const panel = document.createElement("aside");
                panel.textContent = "Recommendations";
                panel.style.cssText = "position: fixed; left: 0; bottom: 0; z-index: 10";
                document.body.append(panel);
                const stage = video.closest("section");
                const panelsCovered = mode !== "theatre" ||
                    [document.getElementById("site-nav"), document.getElementById("details"), panel].every(element => {
                        const { x, y, width, height } = element.getBoundingClientRect();
                        return width > 0 && height > 0 && stage.contains(document.elementFromPoint(x + width / 2, y + height / 2));
                    });
                const advertCheck = document.getElementById("advert-check");
                const { width, height } = advertCheck.getBoundingClientRect();
                const visibility = [
                    ...["site-nav", "details", "player-nav", "ad"].map(id => visible(document.getElementById(id))),
                    visible(video), visible(panel), panelsCovered, visible(advertCheck) && width === 1 && height === 1
                ];
                panel.remove();
                return visibility;
                """, arguments: ["mode": mode, "windows": isWindows], in: nil, contentWorld: .defaultClient)
            let keepsPageLayout = isWindows || mode == "theatre"
            #expect(result as? [Bool] == [keepsPageLayout || siteNavVisible, keepsPageLayout || detailsVisible,
                                           true, true, true, keepsPageLayout || detailsVisible, true,
                                           isWindows || mode != "fullScreen"], "Layout: \(mode)")
        }
    }

    @Test
    func windowsTheatreKeepsPagePanelsCoveredWhenThePlayerSectionIsReplaced() async throws {
        let view = try await loadPlayer("""
            <!doctype html><title>Replacement player fixture</title>
            <main id="player" style="position: relative; z-index: 0">
              <section><video style="width:320px;height:180px"></video></section>
            </main>
            <aside id="details" style="position: fixed; top: 0; right: 0; z-index: 10">Episode details</aside>
            <div id="advert-check" style="width: 1px; height: 1px"></div>
            """, script: PlayerShell.windows.script())
        let result = try await view.callAsyncJavaScript("""
            const player = document.querySelector("#player");
            const details = document.querySelector("#details");
            const advertCheck = document.querySelector("#advert-check");
            const original = player.querySelector("section");
            const next = original.cloneNode(true);
            const advertCheckHasLayout = () => {
                const { width, height } = advertCheck.getBoundingClientRect();
                return width === 1 && height === 1 && getComputedStyle(advertCheck).visibility === "visible";
            };
            const hitDetailsPosition = () => {
                const { x, y, width, height } = details.getBoundingClientRect();
                return document.elementFromPoint(x + width / 2, y + height / 2);
            };
            const entered = presentWindowsPlayer("theatre");
            const advertCheckAtEntry = advertCheckHasLayout();
            const pageScrollLocked = getComputedStyle(document.documentElement).overflow === "hidden";
            original.remove();
            await Promise.resolve();
            const hiddenWhileWaiting = getComputedStyle(document.body).opacity === "0";
            const style = document.getElementById("tubi-desk-stage-style");
            const startedMissing = style.dataset.stageMissingSince !== undefined;

            player.append(next);
            await Promise.resolve();
            const followed = next.getAttribute("data-tubi-desk-stage") === "theatre";
            const coveredAfterReplacement = next.contains(hitDetailsPosition());
            const advertCheckAfterReplacement = advertCheckHasLayout();
            const playerVisible = getComputedStyle(document.body).opacity === "1" &&
                next.querySelector("video").getBoundingClientRect().width > 0;
            const clearedMissing = style.dataset.stageMissingSince === undefined;

            presentWindowsPlayer("browsing");
            next.replaceWith(original);
            await Promise.resolve();
            const browsingRestored = details.contains(hitDetailsPosition()) &&
                !original.hasAttribute("data-tubi-desk-stage") &&
                getComputedStyle(document.documentElement).overflow !== "hidden";
            return { entered, advertCheckAtEntry, hiddenWhileWaiting, startedMissing, followed, coveredAfterReplacement,
                     advertCheckAfterReplacement, playerVisible, clearedMissing, pageScrollLocked, browsingRestored };
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let expected = ["entered", "advertCheckAtEntry", "hiddenWhileWaiting", "startedMissing", "followed",
                        "coveredAfterReplacement", "advertCheckAfterReplacement", "playerVisible", "clearedMissing",
                        "pageScrollLocked", "browsingRestored"]
        #expect(result as? [String: Bool] == Dictionary(uniqueKeysWithValues: expected.map { ($0, true) }))
    }

    @Test(arguments: ["/live/400000176/hardcore-pawn", "/en-gb/live/400000176/hardcore-pawn"])
    func windowsTheatreStagesTheDirectLiveChannelAndFollowsItsReplacement(path: String) async throws {
        let view = try await loadPlayer(liveChannelFixture, script: PlayerShell.windows.script(), path: path)
        let result = try await view.callAsyncJavaScript("""
            const stage = document.querySelector("#live-player");
            const video = stage.querySelector("video");
            const controls = stage.querySelector("#live-controls");
            const coversSite = element => element.contains(document.elementFromPoint(innerWidth - 10, 10));
            const entered = presentWindowsPlayer("theatre") &&
                stage.getAttribute("data-tubi-desk-stage") === "theatre" && coversSite(stage);
            const declinedSwitchKeepsTheatre = presentWindowsPlayer("fullscreen") === false &&
                stage.getAttribute("data-tubi-desk-stage") === "theatre" && coversSite(stage);
            controls.innerHTML = '<button>Playback options</button><div role="status">Advertisement</div>';
            const advert = controls.querySelector("[role='status']");
            const { x, y, width, height } = controls.querySelector("button").getBoundingClientRect();
            const samePlayer = stage.querySelector("video") === video &&
                controls.contains(document.elementFromPoint(x + width / 2, y + height / 2)) &&
                advert.getBoundingClientRect().height > 0;

            const replacement = stage.cloneNode(true);
            stage.remove();
            await Promise.resolve();
            const style = document.getElementById("tubi-desk-stage-style");
            const waited = style.dataset.stageMissingSince !== undefined;
            document.querySelector("#channel").append(replacement);
            await Promise.resolve();
            const followed = replacement.getAttribute("data-tubi-desk-stage") === "theatre" &&
                !stage.hasAttribute("data-tubi-desk-stage") && coversSite(replacement) &&
                style.dataset.stageMissingSince === undefined;
            const restored = presentWindowsPlayer("browsing") &&
                !replacement.hasAttribute("data-tubi-desk-stage") && !coversSite(replacement);
            replacement.querySelector("#live-controls").remove();
            const ignoresVideosWithoutLiveControls = presentWindowsPlayer("theatre") === false;
            return { entered, declinedSwitchKeepsTheatre, samePlayer, waited, followed, restored, ignoresVideosWithoutLiveControls };
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(result as? [String: Bool] == ["entered": true, "declinedSwitchKeepsTheatre": true, "samePlayer": true,
                                             "waited": true, "followed": true, "restored": true,
                                             "ignoresVideosWithoutLiveControls": true])
    }

    @Test(arguments: ["/movies/1/fixture", "/live/400000176/hardcore-pawn", "/en-gb/live/400000176/hardcore-pawn"])
    func windowsTheatreRecoversWhenTheOriginalPlayerStaysMountedButBecomesHidden(path: String) async throws {
        let playerTag = path.contains("/live/") ? "div" : "section"
        let view = try await loadPlayer("""
            <!doctype html><title>Hidden player fixture</title>
            <main><\(playerTag) id="original">
                <video style="width:320px;height:180px"></video><div>Player controls</div>
            </\(playerTag)></main>
            """, script: PlayerShell.windows.script(), path: path)
        let result = try await view.callAsyncJavaScript("""
            const marker = "data-tubi-desk-stage";
            const original = document.getElementById("original");
            const replacement = original.cloneNode(true);
            replacement.id = "replacement";
            replacement.style.opacity = "0";
            let now = 1000;
            Object.defineProperty(performance, "now", { value: () => now });
            const entered = presentWindowsPlayer("theatre");
            const style = document.getElementById("tubi-desk-stage-style");
            const timedOut = () => style.theatreStageTimedOut?.() === true;

            original.hidden = true;
            original.after(replacement);
            await Promise.resolve();
            const waitsForVisiblePlayer = original.isConnected && !original.hasAttribute(marker) &&
                !replacement.hasAttribute(marker) && !timedOut() && style.dataset.stageMissingSince === "1000";

            now = 8999;
            const waitsBeforeDeadline = !timedOut() && style.dataset.stageMissingSince === "1000";
            replacement.style.opacity = "";
            now = 9000;
            const followedVisibleReplacement = !timedOut() && replacement.getAttribute(marker) === "theatre" &&
                style.dataset.stageMissingSince === undefined && getComputedStyle(document.body).opacity === "1";

            replacement.querySelector("video").style.visibility = "hidden";
            const waitsAgain = !timedOut() && replacement.isConnected && !replacement.hasAttribute(marker) &&
                style.dataset.stageMissingSince === "9000";
            now = 16999;
            const waitsForFullGracePeriod = !timedOut();
            now = 17000;
            const canReturnToBrowsing = timedOut();
            if (canReturnToBrowsing) presentWindowsPlayer("browsing");
            const restored = !document.getElementById("tubi-desk-stage-style") &&
                !document.querySelector("[" + marker + "]") &&
                getComputedStyle(document.body).opacity === "1";
            return { entered, waitsForVisiblePlayer, waitsBeforeDeadline, followedVisibleReplacement,
                     waitsAgain, waitsForFullGracePeriod, canReturnToBrowsing, restored };
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        let expected = ["entered", "waitsForVisiblePlayer", "waitsBeforeDeadline", "followedVisibleReplacement",
                        "waitsAgain", "waitsForFullGracePeriod", "canReturnToBrowsing", "restored"]
        #expect(result as? [String: Bool] == Dictionary(uniqueKeysWithValues: expected.map { ($0, true) }))
    }

    @Test
    func windowsTheatreLeavesTheLiveGuideInBrowsing() async throws {
        let view = try await loadPlayer(liveChannelFixture, script: PlayerShell.windows.script(), path: "/en-gb/live")
        let result = try await view.callAsyncJavaScript("""
            return presentWindowsPlayer("theatre") === false &&
                !document.querySelector("[data-tubi-desk-stage]");
            """, arguments: [:], in: nil, contentWorld: .defaultClient)
        #expect(result as? Bool == true)
    }

    private let liveChannelFixture = """
        <!doctype html><title>Direct live channel fixture</title>
        <nav style="position: fixed; inset: 0 0 auto; height: 40px; z-index: 10">Site navigation</nav>
        <main>
          <div id="channel" style="position: relative; z-index: 0">
            <div id="live-player">
              <video style="width: 640px; height: 360px"></video>
              <div id="live-controls" style="position: absolute; bottom: 0; left: 0"></div>
            </div>
          </div>
          <aside><div><video style="width: 160px; height: 90px"></video></div>Programme schedule</aside>
        </main>
        """

    @Test
    func floatingPlayerFollowsReplacementAndKeepsThePageVisibleWhileWaiting() throws {
        let context = try makeContext()
        #expect(context.evaluateScript("tubiDeskPresentation.expand('floating')")?.toBool() == true)
        #expect(context.evaluateScript("!document.head.style.textContent.includes('visibility: hidden')")?.toBool() == true)
        context.evaluateScript("""
            video.isConnected = false;
            stage.isConnected = false;
            document.videos = [];
            onPageChange();
            """)
        #expect(context.evaluateScript("!document.documentElement.hasAttribute('data-tubi-desk-expanded')")?.toBool() == true)
        #expect(context.evaluateScript("messages.length")?.toInt32() == 0)
        context.evaluateScript("""
            const replacement = new Element();
            const nextStage = new Element();
            const nextWrapper = new Element();
            replacement.parentElement = nextWrapper;
            nextWrapper.parentElement = nextStage;
            replacement.closest = () => nextStage;
            replacement.getBoundingClientRect = video.getBoundingClientRect;
            document.videos = [replacement];
            onPageChange();
            """)
        #expect(context.evaluateScript("nextStage.hasAttribute('data-tubi-desk-stage') && nextWrapper.hasAttribute('data-tubi-desk-layer')")?.toBool() == true)
        #expect(context.evaluateScript("document.documentElement.getAttribute('data-tubi-desk-expanded')")?.toString() == "floating")
        #expect(context.evaluateScript("pendingTimer === null && messages.length === 0")?.toBool() == true)
        context.evaluateScript("""
            const newWrapper = new Element();
            newWrapper.parentElement = nextStage;
            replacement.parentElement = newWrapper;
            onPageChange();
            """)
        #expect(context.evaluateScript("newWrapper.hasAttribute('data-tubi-desk-layer') && !nextWrapper.hasAttribute('data-tubi-desk-layer')")?.toBool() == true)
        context.evaluateScript("""
            replacement.getBoundingClientRect = () => ({width: 0, height: 0});
            onVideoResize();
            pendingTimer();
            """)
        #expect(context.evaluateScript("messages.join(',')")?.toString() == "floatingUnavailable")
        #expect(context.evaluateScript("tubiDeskPresentation.expand('browsing'); onPageChange === null")?.toBool() == true)
        #expect(context.exception == nil)
    }

    @Test
    func theWebKitPictureInPictureRequestRespectsVideoRestrictions() throws {
        let context = try makeContext()
        #expect(context.evaluateScript("tubiDeskPresentation.togglePiP(); video.webkitPresentationMode")?.toString() == "picture-in-picture")
        #expect(context.evaluateScript("tubiDeskPresentation.togglePiP(); video.webkitPresentationMode")?.toString() == "inline")
        #expect(context.evaluateScript("video.disablePictureInPicture = true; tubiDeskPresentation.togglePiP(); video.webkitPresentationMode")?.toString() == "inline")
        #expect(context.exception == nil)
    }

    @Test
    func usesTheStandardRequestBeforeTheWebKitPresentationMode() throws {
        let context = try makeContext()
        context.evaluateScript("""
            let requests = [];
            document.pictureInPictureEnabled = true;
            video.requestPictureInPicture = function() {
                requests.push('standard');
                document.pictureInPictureElement = this;
                return Promise.resolve();
            };
            document.exitPictureInPicture = function() {
                requests.push('exit');
                document.pictureInPictureElement = null;
                return Promise.resolve();
            };
            video.webkitSetPresentationMode = () => requests.push('legacy');
            tubiDeskPresentation.togglePiP();
            """)
        #expect(context.evaluateScript("requests.join(',')")?.toString() == "standard")
        #expect(context.evaluateScript("document.pictureInPictureElement === video")?.toBool() == true)
        context.evaluateScript("tubiDeskPresentation.togglePiP()")
        #expect(context.evaluateScript("requests.join(',')")?.toString() == "standard,exit")
        #expect(context.exception == nil)
    }

    @Test
    func triesWebKitIfTheStandardRequestRejectsAnOtherwiseEligibleVideo() throws {
        let context = try makeContext()
        context.evaluateScript("""
            document.pictureInPictureEnabled = true;
            video.requestPictureInPicture = () => Promise.reject({name: 'NotSupportedError'});
            tubiDeskPresentation.togglePiP();
            """)
        #expect(context.evaluateScript("video.webkitPresentationMode")?.toString() == "picture-in-picture")
        #expect(context.exception == nil)
    }

    @Test
    func presentationControlsUseTheirIconsAndOnlyHandleTheActivePlayer() throws {
        let context = try makeContext()
        context.evaluateScript("""
            const pip = new Element();
            const icon = new Element();
            const settings = new Element();
            const theatre = new Element();
            const labelledPip = new Element();
            const playerButtons = [button, pip, settings, theatre, labelledPip];
            for (const control of playerButtons) control.matches = () => true;
            stage.contains = element => playerButtons.includes(element);
            pip.querySelector = selector => selector ===
                "svg[viewBox='0 0 24 24'] path[d='M4 9V7a3 3 0 0 1 3-3h12a3 3 0 0 1 3 3v8a3 3 0 0 1-3 3h-3']" ? icon : null;
            function setIcon(control, name) {
                const testIcon = new Element();
                testIcon.setAttribute('data-test-id', name);
                control.querySelector = selector => selector === 'svg[data-test-id]' ? testIcon : null;
            }
            setIcon(button, 'icons-fullscreen-enter');
            setIcon(theatre, 'icons-scale-up');
            setIcon(settings, 'icons-settings');
            button.setAttribute('aria-label', 'Enter picture in picture');
            theatre.setAttribute('title', 'Full screen');
            settings.setAttribute('aria-label', 'Picture in picture');
            pip.setAttribute('title', 'Full screen');
            labelledPip.setAttribute('aria-label', 'Enter picture in picture');
            function click(control, isTrusted = true, mouseButton = 0) {
                const intercepted = [];
                listeners.click({
                    isTrusted, button: mouseButton, composedPath: () => [icon, control],
                    preventDefault: () => intercepted.push('default'),
                    stopImmediatePropagation: () => intercepted.push('propagation'),
                });
                return intercepted.join(',');
            }
            """)
        #expect(context.evaluateScript("click(pip)")?.toString() == "default,propagation")
        #expect(context.evaluateScript("click(labelledPip)")?.toString() == "default,propagation")
        #expect(context.evaluateScript("click(theatre)")?.toString() == "default,propagation")
        #expect(context.evaluateScript("click(settings)")?.toString() == "")
        #expect(context.evaluateScript("click(pip, false)")?.toString() == "")
        #expect(context.evaluateScript("click(pip, true, 2)")?.toString() == "")
        #expect(context.evaluateScript("playerButtons.splice(1, 1); click(pip)")?.toString() == "")
        #expect(context.evaluateScript("click(button); messages.join(',')")?.toString() == "pip,pip,theatre,fullScreen")
        #expect(context.evaluateScript("playerButtons.shift(); click(button)")?.toString() == "")
        #expect(context.exception == nil)
    }

    @Test
    func fullScreenHoverUsesTheCommandForTheCurrentMode() throws {
        let context = try makeContext()
        context.evaluateScript("""
            button.matches = () => true;
            button.setAttribute('title', 'Picture in picture');
            button.setAttribute('aria-describedby', 'popover');
            const tooltip = new Element();
            tooltip.setAttribute('role', 'tooltip');
            const tooltipText = {nodeValue: 'Picture in picture'};
            const NodeFilter = {SHOW_TEXT: 4};
            document.getElementById = id => id === 'popover' ? tooltip : null;
            document.createTreeWalker = () => {
                const nodes = [tooltipText];
                return {nextNode: () => nodes.shift() || null};
            };
            listeners.pointerover({composedPath: () => [button]});
            """)
        let enter = String(localized: "Enter Full Screen Video")
        let exit = String(localized: "Exit Full Screen Video")
        #expect(context.evaluateScript("tooltipText.nodeValue")?.toString() == enter)
        #expect(context.evaluateScript("button.getAttribute('title')")?.toString() == enter)
        context.evaluateScript("tubiDeskPresentation.expand('fullScreen', 'Exit full screen keyboard shortcut f')")
        #expect(context.evaluateScript("tooltipText.nodeValue")?.toString() == exit)
        context.evaluateScript("listeners.pointerout({relatedTarget: null})")
        #expect(context.evaluateScript("tooltipText.nodeValue")?.toString() == "Picture in picture")
        #expect(context.evaluateScript("button.getAttribute('title')")?.toString() == "Picture in picture")
        #expect(context.exception == nil)
    }

    @Test
    func fullScreenIconLeavesHoverToTheLabelledButton() async throws {
        let view = try await loadPlayer("""
            <!doctype html><title>Full Screen tooltip fixture</title>
            <section style="position: relative">
              <video style="display: block; width: 640px; height: 360px"></video>
              <div style="position: absolute; top: 10px; left: 10px">
                <button id="fullscreen" aria-label="Full screen keyboard shortcut f" aria-describedby="popover">
                  <svg data-test-id="icons-fullscreen-enter" width="24" height="24" role="img">
                    <title>Fullscreen Enter Icon</title><path fill="black" d="M0 0H24V24H0Z"/>
                  </svg>
                </button>
                <button id="settings" aria-label="Settings">
                  <svg data-test-id="icons-settings" width="24" height="24" role="img">
                    <title>Settings Icon</title><path fill="black" d="M0 0H24V24H0Z"/>
                  </svg>
                </button>
                <div id="popover" role="tooltip">Stale hover label</div>
              </div>
            </section>
            """)

        for (mode, iconID, expectedLabel) in [
            ("browsing", "icons-fullscreen-enter", String(localized: "Enter Full Screen Video")),
            ("fullScreen", "icons-fullscreen-exit", String(localized: "Exit Full Screen Video")),
            ("browsing", "icons-fullscreen-enter", String(localized: "Enter Full Screen Video")),
        ] {
            let result = try await view.callAsyncJavaScript("""
                const button = document.getElementById("fullscreen");
                const icon = button.querySelector("svg");
                icon.setAttribute("data-test-id", iconID);
                if (!tubiDeskPresentation.expand(mode, "Exit full screen keyboard shortcut f")) return null;

                const hitIconCentre = icon => {
                    const {x, y, width, height} = icon.getBoundingClientRect();
                    return document.elementFromPoint(x + width / 2, y + height / 2);
                };
                const target = hitIconCentre(icon);
                target?.dispatchEvent(new PointerEvent("pointerover", {bubbles: true}));
                const settingsIcon = document.querySelector("#settings svg");
                const assertions = [
                    target?.closest("button") === button,
                    !icon.contains(target),
                    icon.querySelector("title").textContent === "Fullscreen Enter Icon",
                    settingsIcon.contains(hitIconCentre(settingsIcon)),
                    document.getElementById("popover").textContent === expectedLabel,
                ];
                target?.dispatchEvent(new PointerEvent("pointerout", {bubbles: true}));
                return assertions;
                """, arguments: ["mode": mode, "iconID": iconID, "expectedLabel": expectedLabel],
                in: nil, contentWorld: .defaultClient)
            #expect(result as? [Bool] == [true, true, true, true, true], "Layout: \(mode)")
        }
    }

    private func loadPlayer(
        _ html: String, script: WKUserScript = TubiPlayerPresentation.script, path: String = "/movies/1/fixture"
    ) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(script)
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 580), configuration: configuration)
        view.loadHTMLString(html, baseURL: URL(string: "https://tubitv.com\(path)"))

        for _ in 0..<60 {
            let loaded = try? await view.evaluateJavaScript(
                "document.readyState === 'complete' && Boolean(document.querySelector('video')?.clientWidth)",
                in: nil, contentWorld: .defaultClient
            ) as? Bool
            if loaded == true { return view }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The player fixture did not finish loading.")
        return view
    }

    private func makeContext() throws -> JSContext {
        let context = try #require(JSContext())
        context.evaluateScript("""
            const location = { protocol: 'https:', port: '', hostname: 'tubitv.com' };
            const listeners = {};
            const messages = [];
            let onPageChange = null;
            let pendingTimer = null;
            let onVideoResize = null;
            class ResizeObserver {
                constructor(callback) { this.callback = callback; }
                observe() { onVideoResize = this.callback; }
                disconnect() { onVideoResize = null; }
            }
            class MutationObserver {
                constructor(callback) { this.callback = callback; }
                observe() { onPageChange = this.callback; }
                disconnect() { onPageChange = null; }
            }
            function setTimeout(callback) { pendingTimer = callback; return 1; }
            function clearTimeout() { pendingTimer = null; }
            const window = { webkit: { messageHandlers: { tubiDeskPresentation: { postMessage: event => messages.push(event) } } } };
            function addEventListener(event, listener) { listeners[event] = listener; }
            class Element {
                constructor() { this.attributes = {}; this.isConnected = true; }
                setAttribute(name, value) { this.attributes[name] = value; }
                getAttribute(name) { return this.attributes[name] ?? null; }
                hasAttribute(name) { return name in this.attributes; }
                removeAttribute(name) { delete this.attributes[name]; }
                matches() { return false; }
                querySelector() { return null; }
                contains(element) {
                    for (let node = element; node; node = node.parentElement) if (node === this) return true;
                    return false;
                }
                remove() {}
            }
            const Node = Element;
            const button = new Element();
            button.setAttribute('aria-label', 'Full screen keyboard shortcut f');
            const stage = new Element();
            button.parentElement = stage;
            stage.querySelectorAll = () => [button];
            const wrapper = new Element();
            wrapper.parentElement = stage;
            const video = new Element();
            video.parentElement = wrapper;
            video.closest = () => stage;
            video.getBoundingClientRect = () => ({width: 720, height: 405});
            video.webkitPresentationMode = 'inline';
            video.webkitSupportsPresentationMode = mode => mode === 'picture-in-picture';
            video.webkitSetPresentationMode = function(mode) { this.webkitPresentationMode = mode; };
            const document = {
                videos: [video], querySelectorAll() { return this.videos; }, documentElement: new Element(),
                head: { append(style) { this.style = style; } }, createElement: () => new Element(),
            };
            """)
        context.evaluateScript(TubiPlayerPresentation.source)
        return context
    }
}
