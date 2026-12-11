import Foundation
import Testing
@testable import TubiDesk

@MainActor
struct TrailerAvailabilityTests {
    @Test(arguments: [true, false])
    func reportsAvailabilityOncePerSelectedTrailerVisit(unavailable: Bool) async throws {
        let url = try #require(URL(string: "https://tubitv.com/en-gb/movies/480927/trailer"))
        let browser = TubiBrowser(autoplayEnabled: false) { view, request in
            view.frame.size = CGSize(width: 800, height: 600)
            let badge = unavailable ? "<div class='web-attributes__badges'><div>Content unavailable</div></div>" : ""
            return view.loadHTMLString(
                """
                <title>Trailer fixture</title>
                <link rel="canonical" href="\(request.url?.absoluteString ?? "")">
                \(badge)
                """, baseURL: request.url
            )
        }
        browser.open(url, isTrailer: true)
        try await waitForNavigation(in: browser, after: 0)
        let page = try #require(browser.trailerPage)
        let firstVisit = browser.documentRevision
        #expect(await browser.checkTrailerAvailability(page, revision: firstVisit) == unavailable)
        #expect(browser.showsUnavailableTrailer == unavailable)
        #expect(await !browser.checkTrailerAvailability(page, revision: firstVisit))
        #expect(browser.showsUnavailableTrailer == unavailable)

        browser.open(url)
        #expect(browser.trailerPage == nil)
        #expect(!browser.showsUnavailableTrailer)
        #expect(await !browser.checkTrailerAvailability(page, revision: firstVisit))

        browser.open(try #require(URL(string: "https://tubitv.com/en-gb/movies/310137/film")))
        try await waitForNavigation(in: browser, after: firstVisit)
        let away = browser.documentRevision
        browser.open(url, isTrailer: true)
        try await waitForNavigation(in: browser, after: away)
        #expect(await !browser.checkTrailerAvailability(page, revision: firstVisit))
        #expect(await browser.checkTrailerAvailability(page, revision: browser.documentRevision) == unavailable)
    }

    private func waitForNavigation(in browser: TubiBrowser, after revision: Int) async throws {
        for _ in 0..<60 where browser.documentRevision == revision {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(browser.documentRevision > revision)
    }
}
