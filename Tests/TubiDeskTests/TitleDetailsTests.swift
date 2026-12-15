import JavaScriptCore
import Foundation
import SwiftData
import Testing
@testable import TubiDesk

struct TitleDetailsTests {
    private static let olderURL = URL(string: "https://tubitv.com/en-gb/movies/100005510/black-friday")!
    private static let newerURL = URL(string: "https://tubitv.com/en-gb/movies/100048003/black-friday")!

    @Test @MainActor
    func distinguishesFilmsFromTrailersThatUseTheMovieRoute() throws {
        let context = try #require(JSContext())
        context.evaluateScript(TubiTitleDetails.publicCatalogueParser)
        let lookup = try #require(context.evaluateScript(
            "((scripts, id) => fieldsFromPublicScripts(scripts, id, 'v').isFeatureFilm)"
        ))
        let catalogue = #"""
            window.__data = {"video":{"byId":{
                "100048003":{"id":"100048003","type":"v","detailed_type":"movie"},
                "600028160":{"id":"600028160","type":"v","detailed_type":"trailer","parent_id":"100048003"},
                "710":{"id":"710","type":"v"},
                "711":{"id":"711","type":"v","detailed_type":"movie","parent_id":"100048003"}
            }}};
            """#
        #expect(lookup.call(withArguments: [[catalogue], "100048003"])?.toBool() == true)
        let trailer = try #require(lookup.call(withArguments: [[catalogue], "600028160"]))
        #expect(trailer.isBoolean && !trailer.toBool())
        #expect(lookup.call(withArguments: [[catalogue], "710"])?.isNull == true)
        let child = try #require(lookup.call(withArguments: [[catalogue], "711"]))
        #expect(child.isBoolean && !child.toBool())
        #expect(context.exception == nil)
    }

    @Test @MainActor
    func usesOnlyAnExactPublicFilmOrSeriesRecordForAnIMDbID() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
            const window = { __data: { video: { byId: {
                '585218': { id: '585218', type: 'v', imdb_id: 'tt2023587' },
                '0300021761': { id: '300021761', type: 's', imdb_id: 'tt0096708' },
                '0300021762': { id: '300021762', type: 'v', imdb_id: 'tt0096709' },
            } } } };
            """)
        context.evaluateScript("function lookupFields(titleID, recordType) {\n" + TubiTitleDetails.catalogueLookup + "\n}")
        context.evaluateScript("const lookup = (titleID, type) => JSON.parse(lookupFields(titleID, type)).imdbID;")
        #expect(context.evaluateScript("lookup('585218', 'v')")?.toString() == "tt2023587")
        #expect(context.evaluateScript("lookup('585218', 's')")?.isNull == true)
        #expect(context.evaluateScript("lookup('300021761', 's')")?.toString() == "tt0096708")
        #expect(context.evaluateScript("lookup('300021762', 's')")?.isNull == true)
        context.evaluateScript("""
            window.__REACT_QUERY_STATE__ = { queries: [
                { state: { data: { pages: [
                    { id: '300021761', type: 's', imdb_id: 'tt0096701' },
                    { id: '585219', type: 'v', imdb_id: 'tt1234567' },
                ] } } }
            ] };
            """)
        #expect(context.evaluateScript("lookup('300021761', 's')")?.isNull == true)
        #expect(context.evaluateScript("lookup('585219', 'v')")?.toString() == "tt1234567")
        #expect(context.evaluateScript("lookup('585218', 'v')")?.toString() == "tt2023587")
        #expect(context.exception == nil)
    }

    @Test @MainActor
    func readsTheExactIMDbIDFromPublicPageDataWithoutExecutingScripts() throws {
        let context = try #require(JSContext())
        context.evaluateScript(TubiTitleDetails.publicCatalogueParser)
        let scripts = [
            #"window.__data = {"video":{"byId":undefined},"title":"A title with undefined in it"};"#,
            #"window.__REACT_QUERY_STATE__={"queries":[{"state":{"data":{"pages":[{"id":"585218","type":"v","imdb_id":"tt2023587"},undefined,{"id":"585219","type":"v","imdb_id":"tt1234567"}]}}}]};"#,
            #"window.__data = {"video":{"byId":{"585218":{"id":"585218","type":"v","imdb_id":"tt9999999"}}}}; throw Error("Never run a fetched script");"#,
        ]
        context.evaluateScript("const lookup = (scripts, id, type) => fieldsFromPublicScripts(scripts, id, type).imdbID;")
        let lookup = try #require(context.evaluateScript("lookup"))
        #expect(lookup.call(withArguments: [scripts, "585218", "v"])?.toString() == "tt2023587")
        #expect(lookup.call(withArguments: [scripts, "585218", "s"])?.isNull == true)
        #expect(lookup.call(withArguments: [scripts, "585220", "v"])?.isNull == true)
        #expect(context.exception == nil)
    }

    @Test(arguments: [(olderURL, 2007, "tt1048146"), (newerURL, 2021, "tt11649338")])
    func usesReleaseDateAndExternalIDFromTheMatchingTitle(url: URL, year: Int, imdbID: String) throws {
        let page = try #require(TubiSite.titlePage(for: url))
        let item = """
            {"@graph":[{"@type":"WebPage","url":"\(url.absoluteString)"},
            {"@type":"Movie","url":"https://tubitv.com/\(page.id)/black-friday","name":"Black Friday",
            "releasedEvent":{"startDate":"\(year)-01-01T00:00:00Z"},"datePublished":"2026-11-01",
            "sameAs":["https://www.imdb.com/title/\(imdbID)/"]}]}
            """
        let document = try Self.document(location: url, canonical: url, structuredData: item)
        #expect(TubiTitleDetails.read(document: document, for: page) == .init(
            name: "Black Friday", releaseYear: year, imdbID: imdbID
        ))
    }

    @Test
    func ignoresAnotherTitlesMetadataDuringNavigation() throws {
        let page = try #require(TubiSite.titlePage(for: Self.newerURL))
        let olderItem = """
            {"@type":"Movie","url":"\(Self.olderURL.absoluteString)","dateCreated":"2007-01-01",
            "sameAs":"https://www.imdb.com/title/tt1048146/"}
            """
        let document = try Self.document(location: Self.newerURL, canonical: Self.olderURL, structuredData: olderItem)
        #expect(TubiTitleDetails.read(document: document, for: page) == nil)
        #expect(TubiTitleDetails.read(document: try Self.document(
            location: Self.olderURL, canonical: Self.newerURL, structuredData: olderItem
        ), for: page) == nil)
    }

    @Test @MainActor
    func readsTrailerIDsOnlyFromTheMatchingPublicTitleAndBuildsATubiPageURL() throws {
        let context = try #require(JSContext())
        context.evaluateScript(TubiTitleDetails.publicCatalogueParser)
        let getTrailerIDs = try #require(context.evaluateScript(
            "((scripts, id, type) => JSON.stringify(fieldsFromPublicScripts(scripts, id, type).trailerIDs))"
        ))
        let otherTitle = #"window.__data = {"video":{"byId":{"100005510":{"id":"100005510","type":"v","trailers":[{"id":"999"}]}}}};"#
        let matchingTitle = #"window.__REACT_QUERY_STATE__ = {"queries":[{"state":{"data":{"pages":[{"id":"100048003","type":"v","trailers":[{"id":"600028160","url":"https://example.com/ignored"},{"id":"100048003"},{"id":"../123"}]}]}}}]};"#
        let emptyTrailers = #"window.__data = {"video":{"byId":{"100048003":{"id":"100048003","type":"v","trailers":[]}}}};"#
        let conflicting = #"window.__data = {"video":{"byId":{"100048003":{"id":"100048003","type":"v","trailers":[{"id":"42"}]}}}};"#
        let page = try #require(TubiSite.titlePage(for: Self.newerURL))
        let nativeDocument = try Self.document(location: page.url, canonical: page.url, structuredData: "{}")
        let result = try #require(getTrailerIDs.call(withArguments: [[otherTitle, matchingTitle], "100048003", "v"])?.toString())
        let ids = try JSONDecoder().decode([String].self, from: Data(result.utf8))
        #expect(ids == ["600028160"])
        #expect(getTrailerIDs.call(withArguments: [[otherTitle], "100048003", "v"])?.toString() == "null")
        #expect(getTrailerIDs.call(withArguments: [[matchingTitle], "100048003", "s"])?.toString() == "null")
        #expect(getTrailerIDs.call(withArguments: [[emptyTrailers, matchingTitle], "100048003", "v"])?.toString() == result)
        #expect(getTrailerIDs.call(withArguments: [[conflicting, matchingTitle], "100048003", "v"])?.toString() == "[]")
        #expect(TubiTitleDetails.read(document: nativeDocument, for: page, catalogue: .init(imdbID: nil, trailerIDs: ids))?.trailer
            == .available("600028160"))
        #expect(TubiTitleDetails.read(document: nativeDocument, for: page, catalogue: .init(imdbID: nil, trailerIDs: []))?.trailer
            == .unavailable)
        #expect(page.trailerURL(id: "600028160")?.absoluteString == "https://tubitv.com/en-gb/movies/600028160")
        #expect(page.trailerURL(id: "100048003") == nil)
        #expect(page.trailerURL(id: "600028160?redirect=other") == nil)
        #expect(context.exception == nil)
    }

    @Test
    func usesTheExactFilmsRuntimeAndIgnoresOtherTitlesAndTrailers() throws {
        let page = try #require(TubiSite.titlePage(for: Self.newerURL))
        let item = """
            {"@graph":[{"@type":"Movie","url":"\(Self.olderURL.absoluteString)","duration":"PT1H30M"},
            {"@type":"VideoObject","url":"\(page.url.absoluteString)","duration":"PT1M"},
            {"@type":"Movie","url":"https://tubitv.com/\(page.id)/black-friday","duration":"PT1H29M58S"},
            {"@type":"Movie","url":"\(page.url.absoluteString)","duration":"PT1H29M58S"}]}
            """
        let document = try Self.document(location: page.url, canonical: page.url, structuredData: item, videoDuration: "5398")
        #expect(TubiTitleDetails.read(document: document, for: page)?.runtimeSeconds == 5398)

        let conflicting = try Self.document(location: page.url, canonical: page.url, structuredData: item, videoDuration: "5300")
        #expect(TubiTitleDetails.read(document: conflicting, for: page)?.runtimeSeconds == nil)
    }

    @Test
    func openGraphRuntimeRequiresTheCanonicalTitleAndValidWholeSeconds() throws {
        let page = try #require(TubiSite.titlePage(for: Self.newerURL))
        let metadata = try Self.document(location: page.url, canonical: page.url, structuredData: "{}", videoDuration: "5400")
        #expect(TubiTitleDetails.read(document: metadata, for: page)?.runtimeSeconds == 5400)
        let stale = try Self.document(location: page.url, canonical: Self.olderURL, structuredData: "{}", videoDuration: "5400")
        #expect(TubiTitleDetails.read(document: stale, for: page) == nil)
        let previousFilm = """
            {"@type":"Movie","url":"\(Self.olderURL.absoluteString)","duration":"PT90M"}
            """
        let partiallyUpdated = try Self.document(
            location: page.url, canonical: page.url, structuredData: previousFilm, videoDuration: "5400"
        )
        #expect(TubiTitleDetails.read(document: partiallyUpdated, for: page)?.runtimeSeconds == nil)
        let specialValues = ["0", "-120", "5400.5", "86401", "92 minutes"]
        for value in specialValues {
            let invalid = try Self.document(location: page.url, canonical: page.url, structuredData: "{}", videoDuration: value)
            #expect(TubiTitleDetails.read(document: invalid, for: page)?.runtimeSeconds == nil)
        }

        let episodeURL = URL(string: "https://tubitv.com/tv-shows/380852/s01-e01-yesterday-s-jam")!
        let episode = try #require(TubiSite.titlePage(for: episodeURL))
        let data = """
            {"@type":"TVEpisode","url":"\(episodeURL.absoluteString)","duration":"PT24M"}
            """
        let episodeDocument = try Self.document(
            location: episodeURL, canonical: episodeURL, structuredData: data, videoDuration: "1440"
        )
        let episodeDetails = TubiTitleDetails.read(document: episodeDocument, for: episode)
        #expect(episodeDetails?.playbackDuration(for: .episode) == 1440)
        #expect(episodeDetails?.playbackDuration(for: .film) == nil)
    }

    @Test(arguments: [("PT90M", 5400), ("PT5400S", 5400), ("PT1H", 3600), ("PT", nil), ("P1D", nil), ("PT90M-1S", nil)])
    func acceptsTubiWholeSecondDurations(value: String, expected: Int?) throws {
        let page = try #require(TubiSite.titlePage(for: Self.newerURL))
        let item = """
            {"@type":"Movie","url":"\(page.url.absoluteString)","duration":"\(value)"}
            """
        let document = try Self.document(location: page.url, canonical: page.url, structuredData: item)
        #expect(TubiTitleDetails.read(document: document, for: page)?.runtimeSeconds == expected)
    }

    @Test
    func usesVerifiedOpenGraphMetadataAndRejectsAmbiguousExternalIDs() throws {
        let page = try #require(TubiSite.titlePage(for: Self.olderURL))
        let item = """
            {"@type":"Movie","url":"\(page.url.absoluteString)","sameAs":[
            "https://www.imdb.com/title/tt1048146/","https://www.imdb.com/title/tt11649338/",
            "https://www.imdb.com.example.org/title/tt1234567/"]}
            """
        let document = try Self.document(location: page.url, canonical: page.url, structuredData: item)
        let details = TubiTitleDetails.read(document: document, for: page)
        #expect(details?.releaseYear == 2007)
        #expect(details?.imdbID == nil)
    }

    @Test @MainActor
    func enrichingAnExistingSaveAndSavingANewTitleKeepYearsAndMembershipsByID() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let older = try #require(TubiSite.titlePage(for: Self.olderURL))
        let newer = try #require(TubiSite.titlePage(for: Self.newerURL))

        do {
            let library = try LibraryStore(configuration: configuration)
            let saved = try library.save(title: older, name: "Black Friday (2007)")
            try library.setFavourite(true, for: saved)
            try library.setMembership(true, for: saved, in: library.createCollection(named: "Friday"))
            #expect(saved.releaseYear == nil)
        }

        do {
            let library = try LibraryStore(configuration: configuration)
            try library.updateDetails(.init(name: nil, releaseYear: 2007, imdbID: "tt1048146", runtimeSeconds: 5375), for: older)
            try library.updateDetails(.init(name: nil, releaseYear: nil, imdbID: nil), for: older)
            try library.save(title: newer, name: "Black Friday",
                             details: .init(name: nil, releaseYear: 2021, imdbID: "tt11649338", runtimeSeconds: 5114))
        }

        let reopened = try LibraryStore(configuration: configuration)
        let saved = try #require(reopened.savedTitle(id: older.id))
        #expect(reopened.titles.map(\.displayName) == ["Black Friday", "Black Friday"])
        #expect(reopened.titles.map(\.releaseYear) == [2021, 2007])
        #expect(reopened.titles.map(\.imdbID) == ["tt11649338", "tt1048146"])
        #expect(reopened.titles.map(\.runtimeSeconds) == [5114, 5375])
        #expect(saved.name == "Black Friday (2007)")
        #expect(saved.isFavourite)
        #expect(reopened.collections.first?.titles.map(\.id) == [older.id])
    }

    private static func document(
        location: URL, canonical: URL, structuredData: String, videoDuration: String? = nil
    ) throws -> String {
        var response: [String: Any] = [
            "url": location.absoluteString,
            "canonical": canonical.absoluteString,
            "videoReleaseDate": "2007-01-01T00:00:00Z",
            "structuredData": [structuredData]
        ]
        if let videoDuration { response["videoDuration"] = videoDuration }
        return String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
    }

    @Test
    func onlyTheCanonicalEpisodeProvidesAPlaybackTimeline() throws {
        let address = "https://tubitv.com/en-gb/tv-shows/7/s03-e05-second"
        let title = try #require(TubiSite.titlePage(for: URL(string: address)!))
        let entry = #"{"@type":"TVEpisode","url":"https://tubitv.com/tv-shows/7/s03-e05-second","name":"S03:E05 - Second","duration":"PT20M"}"#
        func details(canonical: String, entry: String) throws -> TubiTitleDetails? {
            let metadata: [String: Any] = [
                "url": address, "canonical": canonical, "videoDuration": "1200",
                "structuredData": [entry], "catalogue": ["seriesName": "A Series"]
            ]
            return TubiTitleDetails.read(document: String(decoding: try JSONSerialization.data(withJSONObject: metadata),
                                                         as: UTF8.self), for: title)
        }
        let verified = try #require(try details(canonical: address, entry: entry))
        #expect(verified.playbackDuration(for: .episode) == 1200)
        #expect(verified.episode?.displayName(for: "S03:E05 - Second") == "A Series · S03:E05 · Second")
        #expect(try details(canonical: address.replacingOccurrences(of: "/7/", with: "/8/"), entry: entry)?
                    .playbackDuration(for: .episode) == nil)
        #expect(try details(canonical: address, entry: entry.replacingOccurrences(of: "/7/", with: "/8/"))?
                    .playbackDuration(for: .episode) == nil)
    }

}
