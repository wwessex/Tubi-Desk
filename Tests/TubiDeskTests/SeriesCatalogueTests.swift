import Foundation
import JavaScriptCore
import Testing
@testable import TubiDesk

struct SeriesCatalogueTests {
    private static let fixtureDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Shared/TestFixtures/Series")
    private static let origin = URL(string: "https://tubitv.com")!

    @Test @MainActor
    func restoredEpisodesJoinTheirSeriesAfterTwelveFailedLookups() async throws {
        let observation = try #require(Self.fixture("normal-successor").first)
        let successorRecord = try #require(observation.successor)
        let anchor = try Self.page(observation.anchor)
        let successor = try Self.page(successorRecord)
        let anchorDetails = try #require(Self.details(observation.anchor, for: anchor)?.episode)
        let successorDetails = try #require(Self.details(successorRecord, for: successor)?.episode)
        let seriesID = try #require(anchorDetails.seriesID)
        let unavailable = (1...12).map { id in
            PlaybackPosition(url: Self.url("/en-gb/tv-shows/\(id)/unavailable-episode"), name: "Episode \(id)",
                             releaseYear: nil, seconds: 20 + id, duration: 1200,
                             episode: EpisodeDetails(seriesName: nil, seasonNumber: nil, episodeNumber: nil, title: nil))
        }
        let positions = unavailable + [
            PlaybackPosition(url: anchor.url, name: anchor.defaultName, releaseYear: nil,
                             seconds: 1200, duration: 1200, episode: anchorDetails, completion: .finished),
            PlaybackPosition(url: successor.url, name: successor.defaultName, releaseYear: nil,
                             seconds: 77, duration: 1200, episode: successorDetails)
        ]
        let source = LibraryBackup(titles: [], collections: [], savedViews: [], watchNextTitleIDs: [])
        let backup = try LibraryBackup.decode(source.includingContinueWatching(positions).encoded())
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        #expect(try store.applyRestore(backup.planContinueWatching(into: store.entries)) == .applied)
        #expect(store.entries.allSatisfy { $0.episode?.seriesID == nil })
        #expect(!store.rows.contains { $0.id == "series/\(seriesID)" })

        var requested: [String] = []
        try await store.enrichMissingSeriesIDs { page in
            requested.append(page.id)
            if page == anchor { return anchorDetails }
            return page == successor ? successorDetails : nil
        }

        #expect(requested == positions.map(\.id))
        let reopened = try ContinueWatchingStore(fileURL: file)
        let row = try #require(reopened.rows.first { $0.id == "series/\(seriesID)" })
        #expect(row.entries.map(\.id) == [anchor.id, successor.id])
        #expect(row.anchor?.id == anchor.id)
        #expect(row.checkpoints.map(\.seconds) == [77])
        #expect(reopened.entries == positions)
    }

    @Test(arguments: ["normal-successor", "season-rollover", "missing-successor"])
    @MainActor
    func resolvesCapturedCatalogueCases(_ fixtureName: String) async throws {
        for observation in try Self.fixture(fixtureName) {
            let anchor = try Self.page(observation.anchor)
            let listing = try #require(TubiSeriesCatalogue.Listing(Self.url(observation.seriesPath)))
            let anchorDetails = try Self.details(observation.anchor, for: anchor)
            #expect(anchorDetails?.episode?.seriesID == listing.seriesID)

            let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appending(component: "ContinueWatching.json")
            let store = try ContinueWatchingStore(fileURL: file)
            let position = PlaybackPosition(url: anchor.url, name: anchor.defaultName, releaseYear: nil,
                                            seconds: 48, duration: 1200, episode: anchorDetails?.episode)
            try store.record(position, paused: true)
            let before = try Data(contentsOf: file)

            let target = try observation.successor.map(Self.page)
            let targetDetails: TubiTitleDetails? = if let episode = observation.successor, let target {
                try Self.details(episode, for: target)
            } else { nil }
            let catalogue = try observation.catalogue(for: listing)
            let alternate: TubiSeriesCatalogue.Listing? = if let link = observation.links.first,
                link.source_path != observation.seriesPath {
                try Self.requiredListing(link.source_path)
            } else { nil }
            let seasonCatalogue = try alternate.flatMap { try observation.catalogue(for: $0) }
            var requestedListings: [String] = []
            var requestedEpisodes: [URL] = []
            let result = await TubiSeriesCatalogue.resolve(after: anchor, in: listing, readEpisode: { page in
                requestedEpisodes.append(page.url)
                if page.url == anchor.url { return anchorDetails }
                return page.url == target?.url ? targetDetails : nil
            }, readCatalogue: { page in
                requestedListings.append(page.url.path)
                if page.url == listing.url { return catalogue }
                return page.url == alternate?.url ? seasonCatalogue : nil
            })

            #expect(result?.url == target?.url)
            #expect(requestedEpisodes == [anchor.url] + (target.map { [$0.url] } ?? []))
            if target != nil {
                #expect(requestedListings == [listing.url.path] + (alternate.map { [$0.url.path] } ?? []))
            } else {
                #expect(catalogue == nil)
                // Also cover a still-available anchor whose parent listing is unavailable.
                let availableAnchor = try Self.details(observation.anchor, for: anchor, unavailable: false)
                let missing = await TubiSeriesCatalogue.resolve(after: anchor, in: listing, readEpisode: { _ in
                    availableAnchor
                }, readCatalogue: { _ in catalogue })
                #expect(missing == nil)
            }
            #expect(try Data(contentsOf: file) == before)
            #expect(try ContinueWatchingStore(fileURL: file).positions == [position])
        }
    }

    @Test @MainActor
    func requiresAUniqueCatalogueLinkAndAMatchingAvailableEpisodeRecord() async throws {
        let observation = try #require(Self.fixture("normal-successor").first)
        let anchor = try Self.page(observation.anchor)
        let episode = try #require(observation.successor)
        let target = try Self.page(episode)
        let listing = try #require(TubiSeriesCatalogue.Listing(Self.url(observation.seriesPath)))
        let catalogue = try #require(try observation.catalogue(for: listing))
        let anchorDetails = try Self.details(observation.anchor, for: anchor)
        let targetDetails = try Self.details(episode, for: target)

        let wrongID = try Self.details(episode, for: target, recordID: observation.anchor.id)
        let wrongParent = try Self.details(episode, for: target, seriesID: "337")
        let unavailable = try Self.details(episode, for: target, unavailable: true)
        let wrongCanonical = try Self.details(episode, for: target, canonical: anchor.url)
        let conflictingParent = try Self.details(episode, for: target, otherSeriesID: "337")
        #expect(wrongID?.episode?.seriesID == nil)
        #expect(conflictingParent?.episode?.seriesID == nil)
        for details in [wrongID, wrongParent, unavailable, wrongCanonical, conflictingParent] {
            let result = await TubiSeriesCatalogue.resolve(after: anchor, in: listing, readEpisode: { page in
                page == anchor ? anchorDetails : details
            }, readCatalogue: { $0.url == listing.url ? catalogue : nil })
            #expect(result == nil)
        }

        for links in [[], ["https://example.org\(target.url.path)"], [target.url.absoluteString,
            Self.url("/en-gb/tv-shows/\(episode.id)/conflicting-link").absoluteString]] {
            let unverified = try observation.catalogue(for: listing, links: links)
            let result = await TubiSeriesCatalogue.resolve(after: anchor, in: listing, readEpisode: { page in
                page == anchor ? anchorDetails : targetDetails
            }, readCatalogue: { $0.url == listing.url ? unverified : nil })
            #expect(result == nil)
        }
    }

    private static func fixture(_ name: String) throws -> [Observation] {
        let file = fixtureDirectory.appending(component: "\(name).json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file)).observations.map(\.observation)
    }

    @Test(arguments: ["normal-successor", "season-rollover", "missing-successor"])
    @MainActor
    func readsTheCapturedOrderFromInertCatalogueHTML(_ fixtureName: String) async throws {
        let observation = try #require(Self.fixture(fixtureName).first)
        let anchor = try Self.page(observation.anchor)
        let address = Self.url(observation.seriesPath)
        let listing = try #require(TubiSeriesCatalogue.Listing(address))
        let order = (observation.seasons ?? [observation.season].compactMap { $0 }).map {
            ["number": $0.number, "episodes": $0.episodeIDs.map { ["id": $0] }]
        }
        let data: [String: Any] = ["seasons": order, "isSequential": observation.sequential]
        let state = try Self.json(["queries": [["queryKey": observation.queryKeyPrefix, "state": ["data": data]]]])
        let badge = observation.seriesContentUnavailable == true
            ? "<div class=\"web-attributes__badges\"><span>Content Unavailable</span></div>" : ""
        let links = observation.links.map { "<a href=\"\($0.episode_path)\">Episode</a>" }.joined()
        // Parsing the public document must keep its scripts inert and use the canonical series route.
        let html = """
            <link rel="canonical" href="\(address.absoluteString)">
            <script>window.__REACT_QUERY_STATE__ = \(state);</script>
            \(badge)
            \(links)
            """
        let catalogue = await TubiPublicSeriesLookup().catalogue(for: listing, html: html, address: address)
        #expect(catalogue?.successor(after: anchor)?.episodeID == observation.successor?.id)
        if observation.seriesContentUnavailable == true { #expect(catalogue == nil) }
    }

    private static func url(_ path: String) -> URL { URL(string: path, relativeTo: origin)!.absoluteURL }

    private static func page(_ record: Episode) throws -> TubiSite.TitlePage {
        try #require(TubiSite.titlePage(for: url(record.canonical_path)))
    }

    private static func requiredListing(_ path: String) throws -> TubiSeriesCatalogue.Listing {
        try #require(TubiSeriesCatalogue.Listing(url(path)))
    }

    @MainActor
    private static func details(_ record: Episode, for page: TubiSite.TitlePage, recordID: String? = nil,
                                seriesID: String? = nil, unavailable: Bool? = nil, canonical: URL? = nil,
                                otherSeriesID: String? = nil) throws -> TubiTitleDetails? {
        let context = try #require(JSContext())
        context.evaluateScript(TubiTitleDetails.publicCatalogueParser)
        let fields = try #require(context.evaluateScript(
            "((scripts, id) => JSON.stringify(fieldsFromPublicScripts(scripts, id, 'v')))"
        ))
        var raw = ["id": recordID ?? record.id, "type": record.type,
                   "detailed_type": record.detailed_type, "series_id": seriesID ?? record.series_id]
        var scripts = ["window.__data = " + (try json(["video": ["byId": [record.id: raw]]]))]
        if let otherSeriesID {
            raw["series_id"] = otherSeriesID
            scripts.append("window.__REACT_QUERY_STATE__ = " + (try json(
                ["queries": [["state": ["data": ["pages": [raw]]]]]]
            )))
        }
        let catalogue = try #require(fields.call(withArguments: [scripts, record.id])?.toString())
        #expect(context.exception == nil)
        let parsed = try JSONDecoder().decode(TubiTitleDetails.CatalogueFields.self, from: Data(catalogue.utf8))
        let structuredData = try json(["@type": "TVEpisode", "url": page.url.absoluteString, "name": "Fixture episode"])
        let document = try json(["url": page.url.absoluteString, "canonical": (canonical ?? page.url).absoluteString,
                                 "structuredData": [structuredData], "unavailable": unavailable ?? record.content_unavailable])
        return TubiTitleDetails.read(document: document, for: page, catalogue: parsed)
    }

    private static func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    private struct Fixture: Decodable {
        struct Capture: Decodable { let observation: Observation }
        let observations: [Capture]
    }

    private struct Observation: Decodable {
        let seriesPath: String
        let queryKeyPrefix: [String]
        let sequential: Bool
        let season: Season?
        let seasons: [Season]?
        let anchor: Episode
        let successor: Episode?
        let catalogueLinkEvidence: [Link]?
        let seriesContentUnavailable: Bool?

        var links: [Link] { catalogueLinkEvidence ?? [] }

        func catalogue(for listing: TubiSeriesCatalogue.Listing, links override: [String]? = nil) throws -> TubiSeriesCatalogue? {
            let route = listing.url.absoluteString
            let paths = override ?? links.filter { $0.source_path == listing.url.path }
                .map { SeriesCatalogueTests.url($0.episode_path).absoluteString }
            let order = (seasons ?? [season].compactMap { $0 }).map { ["number": $0.number, "episodeIDs": $0.episodeIDs] }
            let snapshot: [String: Any] = ["seriesID": queryKeyPrefix[1], "isSequential": sequential, "seasons": order]
            let document = try SeriesCatalogueTests.json(["url": route, "canonical": route, "snapshots": [snapshot],
                                                          "links": paths, "unavailable": seriesContentUnavailable ?? false])
            return TubiSeriesCatalogue(document: document, listing: listing)
        }
    }

    private struct Season: Decodable {
        let number: String
        let episodeIDs: [String]
    }

    private struct Episode: Decodable {
        let id: String
        let type: String
        let detailed_type: String
        let series_id: String
        let canonical_path: String
        let content_unavailable: Bool
    }

    private struct Link: Decodable {
        let source_path: String
        let episode_path: String
    }
}
