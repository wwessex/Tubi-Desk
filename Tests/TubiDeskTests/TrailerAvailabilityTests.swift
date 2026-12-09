import Foundation
import Testing
@testable import TubiDesk

@MainActor
struct TrailerAvailabilityTests {
    @Test(arguments: [true, false])
    func readsAvailabilityOnlyForTheSelectedTrailer(unavailable: Bool) async throws {
        let url = try #require(URL(string: "https://tubitv.com/en-gb/movies/480927/trailer"))
        let browser = TubiBrowser(autoplayEnabled: false) { view, request in
            view.frame.size = CGSize(width: 800, height: 600)
            let badge = unavailable ? "<div class='web-attributes__badges'><div>Content unavailable</div></div>" : ""
            return view.loadHTMLString(
                """
                <title>Trailer fixture</title>
                <link rel="canonical" href="\(url.absoluteString)">
                \(badge)
                """, baseURL: request.url
            )
        }
        browser.open(url, isTrailer: true)
        for _ in 0..<60 where browser.documentRevision == 0 {
            try await Task.sleep(for: .milliseconds(50))
        }
        let page = try #require(browser.trailerPage)
        #expect(await browser.trailerIsUnavailable(page) == unavailable)

        browser.open(url)
        #expect(browser.trailerPage == nil)
        #expect(await !browser.trailerIsUnavailable(page))
    }
}
