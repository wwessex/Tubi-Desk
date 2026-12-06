import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct DoubleFeatureTests {
    @Test
    func picksTwoDistinctUnwatchedFilmsWithKnownRuntimeAtTheExactLimit() throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let first = try save("movies/101/first", seconds: 3_599, in: library)
        let second = try save("movies/102/second", seconds: 3_601, in: library)
        let watched = try save("movies/103/watched", seconds: 60, in: library)
        try library.setWatched(true, for: watched)
        _ = try save("movies/104/unknown", seconds: nil, in: library)
        _ = try save("movies/105/later", seconds: 8_400, in: library)
        _ = try save("tv-shows/106/episode", seconds: 60, in: library)

        let pair = try #require(DoubleFeature.pick(from: library.titles, budgetMinutes: 120))
        #expect(Set([pair.first.id, pair.second.id]) == [first.id, second.id])
        #expect(pair.totalSeconds == 7_200)
        #expect(DoubleFeature.pick(from: library.titles, budgetMinutes: 119) == nil)
        #expect(DoubleFeature.pick(from: library.titles, budgetMinutes: Int.max) == nil)
        #expect(DoubleFeature.pick(from: [first], budgetMinutes: 120) == nil)
        #expect(DoubleFeature.pick(from: [], budgetMinutes: 120) == nil)
        #expect(library.watchNextTitles.isEmpty)
    }

    @Test
    func usesTheWatchlistResultsAfterCollectionRuntimeSearchAndScoreFilters() throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let collection = try library.createCollection(named: "Weekend")
        let first = try save("movies/111/night-one", seconds: 3_600, in: library)
        let second = try save("movies/112/night-two", seconds: 3_600, in: library)
        let lowScore = try save("movies/113/night-low-score", seconds: 1_800, in: library)
        let tooLong = try save("movies/114/night-long", seconds: 4_200, in: library)
        let otherName = try save("movies/115/other-name", seconds: 1_800, in: library)
        let outsideCollection = try save("movies/116/night-uncollected", seconds: 1_800, in: library)
        for title in [first, second, lowScore, tooLong, otherName] {
            try library.setMembership(true, for: title, in: collection)
        }
        let options = WatchlistOptions(
            kind: .film, minimumIMDbScore: 7, maximumRuntimeMinutes: 60, collectionID: collection.id
        )
        let scores = Dictionary(uniqueKeysWithValues: [first, second, lowScore, tooLong, otherName, outsideCollection].map {
            ($0.id, FilmRatings.Scores(imdb: $0.id == lowScore.id ? 6 : 8, imdbID: nil, tmdb: nil))
        })
        let runtimeMatches = options.matchingRuntime(options.matchingMetadata(library.titles, search: "Night")).titles
        let results = options.matchingIMDb(runtimeMatches, scores: scores).titles
        let pair = try #require(DoubleFeature.pick(from: results, budgetMinutes: 120))
        #expect(Set([pair.first.id, pair.second.id]) == [first.id, second.id])
    }

    @Test
    func addsThePairInOrderWithoutMovingOrDuplicatingQueuedTitles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let expected = ["movies/121", "movies/122", "movies/123"]
        do {
            let library = try LibraryStore(configuration: configuration)
            let queued = try save("movies/121/queued", seconds: 5_400, in: library)
            let first = try save("movies/122/first", seconds: 4_200, in: library)
            let second = try save("movies/123/second", seconds: 3_600, in: library)
            let otherLibrary = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
            let missing = try save("movies/124/missing", seconds: 60, in: otherLibrary)
            try library.addToWatchNext(queued)
            #expect(throws: LibraryError.missingTitle) { try library.addToWatchNext([first, missing]) }
            #expect(library.watchNextTitles.map(\.id) == [queued.id])
            try library.addToWatchNext([queued, first])
            try library.addToWatchNext([first, second])
            try library.addToWatchNext([second, queued, first])
            #expect(library.watchNextTitles.map(\.id) == expected)
        }
        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.watchNextTitles.map(\.id) == expected)
        #expect(reopened.watchNextKnownFilmRuntimeSeconds == 13_200)
    }

    private func save(_ path: String, seconds: Int?, in library: LibraryStore) throws -> SavedTitle {
        let url = try #require(URL(string: "https://tubitv.com/\(path)"))
        let page = try #require(TubiSite.titlePage(for: url))
        return try library.save(
            title: page, details: .init(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: seconds)
        )
    }
}
