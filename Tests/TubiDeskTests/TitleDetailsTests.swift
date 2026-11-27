import Foundation
import SwiftData
import Testing
@testable import TubiDesk

struct TitleDetailsTests {
    private static let olderURL = URL(string: "https://tubitv.com/en-gb/movies/100005510/black-friday")!
    private static let newerURL = URL(string: "https://tubitv.com/en-gb/movies/100048003/black-friday")!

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
            try library.updateDetails(.init(name: nil, releaseYear: 2007, imdbID: "tt1048146"), for: older)
            try library.updateDetails(.init(name: nil, releaseYear: nil, imdbID: nil), for: older)
            try library.save(title: newer, name: "Black Friday", details: .init(name: nil, releaseYear: 2021, imdbID: "tt11649338"))
        }

        let reopened = try LibraryStore(configuration: configuration)
        let saved = try #require(reopened.savedTitle(id: older.id))
        #expect(reopened.titles.map(\.displayName) == ["Black Friday", "Black Friday"])
        #expect(reopened.titles.map(\.releaseYear) == [2021, 2007])
        #expect(reopened.titles.map(\.imdbID) == ["tt11649338", "tt1048146"])
        #expect(saved.name == "Black Friday (2007)")
        #expect(saved.isFavourite)
        #expect(reopened.collections.first?.titles.map(\.id) == [older.id])
    }

    private static func document(location: URL, canonical: URL, structuredData: String) throws -> String {
        let response: [String: Any] = [
            "url": location.absoluteString,
            "canonical": canonical.absoluteString,
            "videoReleaseDate": "2007-01-01T00:00:00Z",
            "structuredData": [structuredData]
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: response), as: UTF8.self)
    }
}
