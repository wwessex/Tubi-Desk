import Foundation
import Testing
@testable import TubiDesk

struct SiteTests {
    @Test
    func browsingStartsOnTubiRoutesWithoutForcingARegion() {
        #expect(TubiSite.home.absoluteString == "https://tubitv.com/")
        #expect(TubiSite.movies.absoluteString == "https://tubitv.com/movies")
        #expect(TubiSite.series.absoluteString == "https://tubitv.com/tv-shows")
        #expect(TubiSite.collection(.horror).absoluteString == "https://tubitv.com/category/horror")
        #expect(TubiSite.collection(.cultClassics).absoluteString == "https://tubitv.com/category/cult_favorites")
        #expect(TubiSite.collection(.thrillers).absoluteString == "https://tubitv.com/category/thrillers")
        #expect(TubiSite.collection(.sciFiThrillers).absoluteString == "https://tubitv.com/category/sci_fi_thriller")
    }

    @Test(arguments: [
        "https://tubitv.com/en-gb",
        "https://www.TUBITV.com:443/en-gb/movies"
    ])
    func acceptsTubiWebsiteOrigins(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(TubiSite.isTubiURL(url))
    }

    @Test(arguments: [
        "http://tubitv.com/en-gb",
        "https://tubitv.com:444/en-gb",
        "https://tubitv.com.example.com/en-gb",
        "https://tubitv.com@example.com/en-gb",
        "https://account@example.com@tubitv.com/en-gb",
        "tubi://tubitv.com/en-gb"
    ])
    func rejectsUnsupportedWebsiteOrigins(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(!TubiSite.isTubiURL(url))
        #expect(!TubiSite.allowsEmbeddedNavigation(to: url))
    }

    @Test
    func canDisplayOfficialRegionPageAfterRedirect() throws {
        let url = try #require(URL(string: "https://gdpr.tubi.tv/"))
        #expect(TubiSite.allowsEmbeddedNavigation(to: url))
        #expect(!TubiSite.isTubiURL(url))
        #expect(TubiSite.titlePage(for: url) == nil)
    }

    @Test
    func accountAndListUseTheOfficialSettingsPages() {
        #expect(TubiSite.account.absoluteString == "https://tubitv.com/account")
        #expect(TubiSite.listAndHistory.absoluteString == "https://tubitv.com/account/history")
        for url in [TubiSite.account, TubiSite.listAndHistory] {
            #expect(TubiSite.allowsEmbeddedNavigation(to: url))
            #expect(TubiSite.titlePage(for: url) == nil)
        }
    }

    @Test
    func searchEncodesTheTermAsOnePathComponent() {
        let url = TubiSite.search("  sci/fi? #+ é  ")
        #expect(url.absoluteString == "https://tubitv.com/search/sci%2Ffi%3F%20%23%2B%20%C3%A9")
        #expect(TubiSite.search("   ").absoluteString == "https://tubitv.com/search")
        #expect(TubiSite.search("..").absoluteString == "https://tubitv.com/search/%2E%2E")
    }

    @Test
    func titleIdentityKeepsContentKindAndRemovesTrackingParameters() throws {
        let source = try #require(URL(string: "https://www.tubitv.com:443/en-gb/movies/675222/night-of-the-living-dead/?track=2#share"))
        let page = try #require(TubiSite.titlePage(for: source))
        #expect(page.kind == .film)
        #expect(page.id == "movies/675222")
        #expect(page.url.absoluteString == "https://tubitv.com/en-gb/movies/675222/night-of-the-living-dead")
        #expect(page.displayTitle(pageTitle: "Watch Night of the Living Dead (1968) - Free Movies | Tubi") == "Night of the Living Dead (1968)")
        #expect(page.displayTitle(pageTitle: "Watch Free TV & Movies Online") == "Night Of The Living Dead")
    }

    @Test
    func seriesAndEpisodesHaveSeparateIdentities() throws {
        let seriesURL = try #require(URL(string: "https://tubitv.com/en-gb/series/0300020709/soul"))
        let series = try #require(TubiSite.titlePage(for: seriesURL))
        #expect(series.id == "series/0300020709")
        #expect(series.kind == .series)
        #expect(series.displayTitle(pageTitle: "Watch Soul Streaming Online | Tubi Free TV") == "Soul")

        let episodeURL = try #require(URL(string: "https://tubitv.com/tv-shows/200017086/s01-e01-part-1"))
        let episode = try #require(TubiSite.titlePage(for: episodeURL))
        #expect(episode.id == "tv-shows/200017086")
        #expect(episode.kind == .episode)
        #expect(episode.displayTitle(pageTitle: "Watch Cleopatra S01:E01 - Part 1 - Free TV Shows | Tubi") == "Cleopatra S01:E01 - Part 1")
    }

    @Test(arguments: [
        "https://tubitv.com/en-gb/movies",
        "https://tubitv.com/en-gb/movies/19/a%2Fb",
        "https://tubitv.com/en-gb/movies//19/wrong",
        "https://tubitv.com/en-gb/movies/19/../"
    ])
    func rejectsNonTitleRoutes(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(TubiSite.titlePage(for: url) == nil)
    }
}
