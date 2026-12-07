import Foundation
import JavaScriptCore
import Testing
import WebKit
@testable import TubiDesk

@MainActor
struct PlaybackPreferencesTests {
    @Test
    func autoplayDefaultsOffAndKeepsExplicitChoicesAcrossLaunches() throws {
        let domain = "TubiDeskTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        #expect(!PlaybackPreferences.autoplayEnabled(in: defaults))
        defaults.set(true, forKey: PlaybackPreferences.autoplayKey)
        let reopened = try #require(UserDefaults(suiteName: domain))
        #expect(PlaybackPreferences.autoplayEnabled(in: reopened))
        reopened.set(false, forKey: PlaybackPreferences.autoplayKey)
        #expect(!PlaybackPreferences.autoplayEnabled(in: defaults))
    }

    @Test
    func disablingAutoplayRequiresAGestureAndKeepsThePersistentWebsiteSession() {
        let enabled = TubiBrowser.configuration(autoplayEnabled: true)
        let disabled = TubiBrowser.configuration(autoplayEnabled: false)

        #expect(enabled.mediaTypesRequiringUserActionForPlayback.isEmpty)
        #expect(disabled.mediaTypesRequiringUserActionForPlayback == .all)
        #expect(disabled.websiteDataStore === enabled.websiteDataStore)
        #expect(disabled.websiteDataStore.isPersistent)
        #expect(disabled.preferences.isElementFullscreenEnabled)
        #expect(enabled.userContentController.userScripts.map(\.source) == [
            TubiPlayerPresentation.source, TubiMyListBridge.source, TubiFilmPlayback.observeMediaActivity,
        ])
        #expect(enabled.userContentController.userScripts.last?.injectionTime == .atDocumentStart)
        #expect(enabled.userContentController.userScripts.last?.isForMainFrameOnly == true)
        #expect(disabled.userContentController.userScripts.first?.source == TubiPlayerPresentation.source)
        let script = disabled.userContentController.userScripts.last
        #expect(script?.source == TubiAutoplayGuard.source)
        #expect(script?.injectionTime == .atDocumentStart)
        #expect(script?.isForMainFrameOnly == true)
    }

    @Test
    func catalogueGesturesDoNotStartMediaAndManualPlaybackIsScopedToTheTitle() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
            class Element {
                constructor(label) { this.label = label; }
                matches() { return Boolean(this.label); }
                getAttribute(name) { return name === "aria-label" ? this.label : null; }
                closest() { return null; }
            }
            class HTMLAnchorElement extends Element {
                constructor(pathname) { super(); this.pathname = pathname; }
                hasAttribute(name) { return name === "href"; }
            }
            class HTMLMediaElement extends Element {
                pause() { this.paused = true; }
            }
            class HTMLVideoElement extends HTMLMediaElement {}
            const location = { protocol: "https:", port: "", hostname: "tubitv.com", pathname: "/search/black%20friday" };
            const hooks = {};
            function addEventListener(type, listener, capture) { if (capture) hooks[type] = listener; }
            function click(path, isTrusted = true) {
                hooks.click({ isTrusted, button: 0, composedPath: () => path });
            }
            function stayedPaused(type = "play") {
                const target = new HTMLVideoElement();
                target.paused = false;
                hooks[type]({ target });
                return target.paused;
            }
            """)
        context.evaluateScript(TubiAutoplayGuard.source)
        #expect(context.evaluateScript("""
            click([new Element('Play'), new HTMLAnchorElement('/movies/100048003/black-friday')]);
            location.pathname = '/movies/100048003/black-friday';
            stayedPaused();
            """)?.toBool() == true)
        #expect(context.evaluateScript("click([new Element('Play')], false); stayedPaused('playing');")?.toBool() == true)
        #expect(context.evaluateScript("""
            hooks.click({ isTrusted: true, button: 0, defaultPrevented: true,
                composedPath: () => [new Element('Play keyboard shortcut k')] });
            stayedPaused();
            """)?.toBool() == false)
        #expect(context.evaluateScript("stayedPaused('playing');")?.toBool() == false)
        #expect(context.evaluateScript("location.pathname = '/en-gb/movies/100048003/black-friday'; stayedPaused();")?.toBool() == false)
        #expect(context.evaluateScript("location.pathname = '/movies/100005510/black-friday'; stayedPaused();")?.toBool() == true)
        #expect(context.evaluateScript("""
            hooks.keydown({ isTrusted: true, key: 'k', target: { }, composedPath: () => [] });
            stayedPaused();
            """)?.toBool() == false)
        #expect(context.evaluateScript("hooks.pagehide(); stayedPaused();")?.toBool() == true)
        #expect(context.exception == nil)
    }
}
