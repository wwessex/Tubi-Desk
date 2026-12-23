import Foundation
import SwiftData
import Testing
import WebKit
@testable import TubiDesk

@MainActor
struct RetryResumeTests {
    private static let filmURL = URL(string: "https://tubitv.com/en-gb/movies/100048003/black-friday")!
    private static let anotherURL = URL(string: "https://tubitv.com/movies/585218/mama")!
    private static let errorURL = URL(string: "https://tubitv.com/static/web500_en-US.html")!

    @Test(arguments: [true, false])
    func websiteSelectionPreservesFirstExplicitNavigation(autoplay: Bool) async throws {
        for url in [Self.filmURL, TubiSite.search("Mama")] {
            let fixture = BrowserFixture(pages: [.film])
            let browser = fixture.browser(autoplay: autoplay)
            // Open Link and search start navigation before switching the sidebar.
            browser.open(url)
            browser.openWebsiteIfNeeded(resuming: nil)
            try await waitForPage(in: browser, at: url)
            browser.openWebsiteIfNeeded(resuming: Self.anotherURL)
            #expect(fixture.requestedURLs == [url])
            #expect(!browser.canGoBack)
        }
    }

    @Test
    func websiteLoadsOnlyOnDemandAndOnce() async throws {
        for page in [nil, Self.filmURL] {
            let fixture = BrowserFixture(pages: [.film])
            let browser = fixture.browser(autoplay: false)
            #expect(fixture.requestedURLs.isEmpty)
            browser.openWebsiteIfNeeded(resuming: page)
            browser.openWebsiteIfNeeded(resuming: nil)
            try await waitForPage(in: browser, at: page ?? TubiSite.home)
            #expect(fixture.requestedURLs == [page ?? TubiSite.home])
        }
    }

    @Test
    func websiteSelectionDoesNotReplaceFailedResume() {
        let fixture = BrowserFixture(pages: [])
        let browser = fixture.browser(autoplay: false)
        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                     releaseYear: 2021, seconds: 25, duration: 5077)
        browser.showResumeFailure(saved)
        browser.openWebsiteIfNeeded(resuming: nil)
        #expect(fixture.requestedURLs.isEmpty)
        #expect(browser.failedResume == saved)
    }

    @Test(arguments: [true, false])
    func repeatsTheFilmRequestAndRetainsItsOffsetAndQueueOrder(autoplay: Bool) async throws {
        let fixture = BrowserFixture(pages: [.error, .error, .film])
        let browser = fixture.browser(autoplay: autoplay)
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let page = try #require(TubiSite.titlePage(for: Self.filmURL))
        let other = try #require(TubiSite.titlePage(for: Self.anotherURL))
        let queued = try library.saveAndAddToWatchNext(title: page, name: "Black Friday")
        let following = try library.saveAndAddToWatchNext(title: other, name: "Mama")
        let order = [queued.id, following.id]
        let saved = PlaybackPosition(url: Self.filmURL, name: queued.name,
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let progressFile = directory.appending(component: "ContinueWatching.json")
        let progress = try ContinueWatchingStore(fileURL: progressFile)
        try progress.record(saved, paused: true)
        let originalProgress = try Data(contentsOf: progressFile)

        let position = try #require(progress.position(for: queued))
        browser.resumePlayback(position, allowsPageRetry: true)
        try await waitForPage(in: browser, at: Self.errorURL)
        #expect(browser.failedResume == saved)
        #expect(browser.failure != nil)
        #expect(browser.fallbackURL == Self.filmURL)
        #expect(fixture.requestedURLs == [Self.filmURL])
        #expect(try Data(contentsOf: progressFile) == originalProgress)
        #expect(library.watchNextTitles.map(\.id) == order)

        let firstErrorRevision = browser.documentRevision
        browser.reload()
        #expect(browser.failedResume == nil)
        try await waitForPage(in: browser, at: Self.errorURL, after: firstErrorRevision)
        #expect(browser.failedResume == saved)
        #expect(browser.fallbackURL == Self.filmURL)
        #expect(fixture.requestedURLs == [Self.filmURL, Self.filmURL])
        #expect(try Data(contentsOf: progressFile) == originalProgress)
        #expect(library.watchNextTitles.map(\.id) == order)

        browser.reload()
        try await waitForPage(in: browser, at: Self.filmURL)
        #expect(browser.failedResume == nil)
        #expect(browser.failure == nil)
        #expect(browser.titlePage?.id == saved.id)
        #expect(fixture.requestedURLs == Array(repeating: Self.filmURL, count: 3))

        try await installPausedPlayer(in: browser)
        #expect(await browser.playback(for: page, duration: saved.duration) == nil)
        _ = try await script(in: browser, "fixtureClock = 2100")
        #expect(await browser.playback(for: page, duration: saved.duration) == nil)
        let automaticPlayCalls = try await script(in: browser, "return fixturePlayer.playCalls") as? Int
        #expect(automaticPlayCalls == (autoplay ? 1 : 0))
        if !autoplay {
            let paused = try await script(in: browser, "return fixturePlayer.paused") as? Bool
            #expect(paused == true)
            _ = try await script(in: browser, "await fixturePlayer.play()")
        }
        let sample = try #require(await browser.playback(for: page, duration: saved.duration))
        #expect(sample.resumed && sample.position == Double(saved.seconds))
        #expect(try Data(contentsOf: progressFile) == originalProgress)
        #expect(library.watchNextTitles.map(\.id) == order)
    }

    @Test
    func ordinaryNavigationAndUnscopedResumeKeepTheWebsiteErrorPage() async throws {
        let fixture = BrowserFixture(pages: [.error, .error])
        let browser = fixture.browser(autoplay: true)

        browser.open(Self.filmURL)
        try await waitForPage(in: browser, at: Self.errorURL)
        #expect(browser.failedResume == nil)
        #expect(browser.failure == nil)

        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        let firstErrorRevision = browser.documentRevision
        browser.resumePlayback(saved)
        try await waitForPage(in: browser, at: Self.errorURL, after: firstErrorRevision)
        #expect(browser.failedResume == nil)
        #expect(browser.failure == nil)
    }

    @Test
    func unrelatedNavigationClearsAResumeFailure() async throws {
        let fixture = BrowserFixture(pages: [.error, .film, .error])
        let browser = fixture.browser(autoplay: false)
        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        browser.resumePlayback(saved, allowsPageRetry: true)
        try await waitForPage(in: browser, at: Self.errorURL)
        #expect(browser.failedResume == saved)

        browser.open(Self.anotherURL)
        try await waitForPage(in: browser, at: Self.anotherURL)
        #expect(browser.failedResume == nil)
        browser.open(Self.filmURL)
        try await waitForPage(in: browser, at: Self.errorURL)
        #expect(browser.failedResume == nil)
        #expect(browser.fallbackURL == Self.errorURL)
        #expect(fixture.requestedURLs == [Self.filmURL, Self.anotherURL, Self.filmURL])
    }

    @Test
    func clientSideErrorRouteOffersRetryWithoutReloadingTheDocument() async throws {
        let fixture = BrowserFixture(pages: [.film, .film])
        let browser = fixture.browser(autoplay: true)
        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        browser.resumePlayback(saved, allowsPageRetry: true)
        try await waitForPage(in: browser, at: Self.filmURL)
        let filmRevision = browser.documentRevision

        _ = try await script(in: browser, "history.replaceState({}, '', '/static/web500_en-US.html')")
        try await waitForPage(in: browser, at: Self.errorURL)
        #expect(browser.documentRevision == filmRevision)
        #expect(browser.failedResume == saved)
        #expect(fixture.requestedURLs == [Self.filmURL])

        browser.reload()
        try await waitForPage(in: browser, at: Self.filmURL, after: filmRevision)
        #expect(browser.failedResume == nil && browser.failure == nil)
        #expect(fixture.requestedURLs == [Self.filmURL, Self.filmURL])
    }

    @Test(arguments: [true, false])
    func cancelledProvisionalResumeFollowsOnlyTheTubiErrorRedirect(errorRedirect: Bool) async throws {
        let tokenView = WKWebView()
        let filmNavigation = try #require(tokenView.loadHTMLString("<html></html>", baseURL: nil))
        var requests: [URL] = []
        let browser = TubiBrowser(autoplayEnabled: false) { view, request in
            guard let url = request.url else { return nil }
            requests.append(url)
            switch requests.count {
            case 1:
                return view.loadHTMLString("<title>Tubi Home</title>", baseURL: url)
            case 2:
                return filmNavigation
            default:
                return view.loadHTMLString("<title>Saved film</title>", baseURL: url)
            }
        }
        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        browser.open(TubiSite.home)
        try await waitForPage(in: browser, at: TubiSite.home)

        let view = browser.webView
        browser.resumePlayback(saved, allowsPageRetry: true)
        browser.webView(view, didStartProvisionalNavigation: filmNavigation)
        // On the live error path, WebKit cancels the provisional film load and
        // briefly exposes the previous page before continuing to the static error.
        browser.webView(view, didFailProvisionalNavigation: filmNavigation, withError: URLError(.cancelled))
        #expect(browser.currentURL == TubiSite.home)
        #expect(browser.failure == nil)

        if !errorRedirect {
            _ = try #require(view.loadHTMLString("<title>Another film</title>", baseURL: Self.anotherURL))
            try await waitForPage(in: browser, at: Self.anotherURL, after: browser.documentRevision)
        }
        let previousRevision = browser.documentRevision
        let errorNavigation = try #require(view.loadHTMLString(
            "<title>Tubi</title><h1>Plot twist!</h1><p>Internal error</p>", baseURL: Self.errorURL
        ))
        #expect(errorNavigation !== filmNavigation)
        try await waitForPage(in: browser, at: Self.errorURL, after: previousRevision)

        #expect(browser.fallbackURL == (errorRedirect ? Self.filmURL : Self.errorURL))
        if errorRedirect {
            try #require(browser.failedResume == saved)
            let errorRevision = browser.documentRevision
            browser.reload()
            try await waitForPage(in: browser, at: Self.filmURL, after: errorRevision)
            #expect(browser.failure == nil)
            #expect(requests == [TubiSite.home, Self.filmURL, Self.filmURL])
        } else {
            #expect(browser.failedResume == nil)
        }
    }

    @Test
    func aBrowserWithTheNewAutoplaySettingKeepsTheErrorUntilExplicitRetry() async throws {
        let originalFixture = BrowserFixture(pages: [.error])
        let original = originalFixture.browser(autoplay: true)
        let saved = PlaybackPosition(url: Self.filmURL, name: "Black Friday",
                                         releaseYear: 2021, seconds: 25, duration: 5077)
        original.resumePlayback(saved, allowsPageRetry: true)
        try await waitForPage(in: original, at: Self.errorURL)

        let replacementFixture = BrowserFixture(pages: [.film])
        let replacement = replacementFixture.browser(autoplay: false)
        replacement.showResumeFailure(try #require(original.failedResume))
        #expect(replacement.failedResume == saved)
        #expect(replacement.fallbackURL == Self.filmURL)
        #expect(replacement.failure != nil)
        #expect(replacementFixture.requestedURLs.isEmpty)
        #expect(replacement.webView.configuration.mediaTypesRequiringUserActionForPlayback == .all)

        replacement.reload()
        try await waitForPage(in: replacement, at: Self.filmURL)
        #expect(replacement.failedResume == nil)
        #expect(replacementFixture.requestedURLs == [Self.filmURL])

        let page = try #require(replacement.titlePage)
        try await installPausedPlayer(in: replacement)
        #expect(await replacement.playback(for: page, duration: saved.duration) == nil)
        _ = try await script(in: replacement, "fixtureClock = 2100")
        #expect(await replacement.playback(for: page, duration: saved.duration) == nil)
        let playCalls = try await script(in: replacement, "return fixturePlayer.playCalls") as? Int
        #expect(playCalls == 0)
    }

    @Test(arguments: [
        "https://tubitv.com/static/web500_en-US.html",
        "https://www.tubitv.com/static/web500_en-gb.html?source=load",
        "https://tubitv.com/static/web500.html",
    ])
    func recognisesTubiErrorPages(_ address: String) throws {
        #expect(TubiSite.isInternalErrorPage(try #require(URL(string: address))))
    }

    @Test(arguments: [
        "https://tubitv.com/movies/123/web500_en-US.html",
        "https://example.com/static/web500_en-US.html",
        "https://tubitv.com.example.com/static/web500_en-US.html",
        "https://tubitv.com/static/web500_en-US.html/extra",
        "https://tubitv.com/static/web500_en-US.html.exe",
        "https://tubitv.com/static/web404_en-US.html",
    ])
    func rejectsUnrelatedURLs(_ address: String) throws {
        #expect(!TubiSite.isInternalErrorPage(try #require(URL(string: address))))
    }

    private enum FixtureFailure: Error { case navigationTimedOut }

    private func waitForPage(in browser: TubiBrowser, at url: URL, after revision: Int = 0) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if !browser.isLoading, browser.currentURL == url, browser.documentRevision > revision { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("The local fixture did not reach \(url). Observed \(String(describing: browser.currentURL)).")
        throw FixtureFailure.navigationTimedOut
    }

    private func script(in browser: TubiBrowser, _ source: String) async throws -> Any? {
        try await browser.webView.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    private func installPausedPlayer(in browser: TubiBrowser) async throws {
        _ = try await script(in: browser, #"""
            globalThis.fixtureClock = 0;
            Object.defineProperty(performance, "now", { value: () => globalThis.fixtureClock });
            globalThis.fixturePlayer = {
                currentSrc: "blob:verified-film", currentTime: 0, duration: 5077, readyState: 4,
                paused: true, ended: false, seeking: false, played: { length: 0 },
                seekable: { length: 1, start: () => 0, end: () => 5077 },
                getBoundingClientRect: () => ({ width: 960, height: 540 }),
                playCalls: 0,
                async play() {
                    this.playCalls += 1;
                    this.paused = false;
                    this.played.length = 1;
                }
            };
            document.querySelectorAll = selector => selector === "section video" ? [globalThis.fixturePlayer] : [];
            """#)
    }

    @MainActor
    private final class BrowserFixture {
        enum Page { case error, film }

        private var pages: [Page]
        private(set) var requestedURLs: [URL] = []

        init(pages: [Page]) { self.pages = pages }

        func browser(autoplay: Bool) -> TubiBrowser {
            TubiBrowser(autoplayEnabled: autoplay) { [self] view, request in
                guard let url = request.url, !pages.isEmpty else {
                    Issue.record("Unexpected request for \(String(describing: request.url)).")
                    return nil
                }
                requestedURLs.append(url)
                switch pages.removeFirst() {
                case .error:
                    return view.loadHTMLString(
                        "<title>Tubi</title><h1>Plot twist!</h1><p>Internal error</p>", baseURL: errorURL
                    )
                case .film:
                    return view.loadHTMLString(
                        """
                        <title>Saved film fixture</title>
                        <link rel="canonical" href="\(url.absoluteString)">
                        <section></section>
                        """, baseURL: url
                    )
                }
            }
        }
    }
}
