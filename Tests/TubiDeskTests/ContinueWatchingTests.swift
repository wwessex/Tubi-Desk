import Foundation
import SwiftData
import Testing
@testable import TubiDesk

struct ContinueWatchingTests {
    @Test @MainActor
    func savedFilmLookupUsesTheExactCatalogueIDAndReportsRemainingTime() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let filmPage = try #require(TubiSite.titlePage(for: URL(string: "https://tubitv.com/en-gb/movies/100048003/black-friday")!))
        let otherFilmPage = try #require(TubiSite.titlePage(for: URL(string: "https://tubitv.com/movies/100005510/black-friday")!))
        let episodePage = try #require(TubiSite.titlePage(for: URL(string: "https://tubitv.com/tv-shows/100048003/episode")!))

        let film = try library.saveAndAddToWatchNext(title: filmPage, name: "Black Friday")
        let otherFilm = try library.saveAndAddToWatchNext(title: otherFilmPage, name: "Black Friday")
        let episode = try library.save(title: episodePage)
        let progress = position(id: "100048003", year: 2021, seconds: 77)
        try store.record(progress, paused: true)

        let reopened = try ContinueWatchingStore(fileURL: file)
        #expect(reopened.position(for: film) == progress)
        #expect(reopened.position(for: film)?.remainingSeconds == 5000)
        #expect(reopened.position(for: otherFilm) == nil)
        #expect(reopened.position(for: episode) == nil)
        #expect(library.watchNextTitles.first.flatMap { reopened.position(for: $0) } == progress)

        try library.moveInWatchNext(otherFilm, .up)
        #expect(library.watchNextTitles.first?.id == otherFilm.id)
        #expect(library.watchNextTitles.first.flatMap { reopened.position(for: $0) } == nil)

        try reopened.remove(id: film.id)
        #expect(reopened.position(for: film) == nil)
    }

    @Test @MainActor
    func keepsOnePositionPerFilmAcrossRelaunchAndRemoval() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        let older = position(id: "100005510", year: 2007, seconds: 37)
        let current = position(id: "100048003", year: 2021, seconds: 48)
        let paused = position(id: "100048003", year: 2021, seconds: 50)

        #expect(store.positions.isEmpty)
        try store.record(position(id: "100048003", year: 2021, seconds: 2), paused: false)
        #expect(store.positions.isEmpty)
        try store.record(older, paused: true)
        try store.record(current, paused: false)
        try store.record(paused, paused: false)
        #expect(store.positions == [current, older])
        try store.record(paused, paused: true)

        let reopened = try ContinueWatchingStore(fileURL: file)
        #expect(reopened.positions == [paused, older])
        #expect(reopened.positions.map(\.displayName) == ["Black Friday (2021)", "Black Friday (2007)"])

        try reopened.remove(id: paused.id)
        let afterRemoval = try ContinueWatchingStore(fileURL: file)
        #expect(afterRemoval.positions == [older])
    }

    @Test @MainActor
    func episodesAndLegacyFilmPositionsSurviveRelaunchIndependently() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacy = #"[{"url":"https://tubitv.com/movies/7/film","name":"Film","seconds":20,"duration":5000}]"#
        try Data(legacy.utf8).write(to: file)
        let store = try ContinueWatchingStore(fileURL: file)
        let episodeURL = URL(string: "https://tubitv.com/en-gb/tv-shows/7/s01-e02-second")!
        let episode = PlaybackPosition(url: episodeURL, name: "S01:E02 - Second", releaseYear: nil,
                                       seconds: 48, duration: 1200, episode: EpisodeDetails(
                                           seriesName: "A Series", seasonNumber: nil, episodeNumber: nil,
                                           title: "S01:E02 - Second"))
        try store.record(episode, paused: true)
        let reopened = try ContinueWatchingStore(fileURL: file)
        #expect(reopened.positions.map(\.id) == ["tv-shows/7", "movies/7"])
        #expect(reopened.positions.first?.displayName == "A Series · S01:E02 · Second")
        #expect(reopened.positions.first?.seconds == 48)
        #expect(reopened.positions.last?.episode == nil)
        #expect(reopened.positions.last?.seconds == 20)
    }

    private func position(id: String, year: Int, seconds: Int) -> PlaybackPosition {
        PlaybackPosition(
            url: URL(string: "https://tubitv.com/movies/\(id)/black-friday")!,
            name: "Black Friday", releaseYear: year, seconds: seconds, duration: 5077
        )
    }

    @Test @MainActor
    func groupsVerifiedParentsAndKeepsEachEpisodesOwnPosition() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        let first = episode("200028793", parent: "300001492", number: 1, seconds: 43)
        let later = episode("200028792", parent: "300001492", number: 2, seconds: 85)
        let otherSeries = episode("200028777", parent: "7", number: 1, seconds: 90)
        let legacy = episode("200028791", parent: nil, number: 3, seconds: 125)
        let film = position(id: "45", year: 2021, seconds: 177)
        for item in [later, film, otherSeries, legacy, first] { try store.record(item, paused: true) }
        #expect(store.rows.map(\.id) == ["series/300001492", legacy.id, "series/7", film.id])
        #expect(store.rows[0].checkpoints == [first, later])
        try store.enrichEpisode(id: legacy.id, episode: try #require(first.episode))
        #expect(store.rows.map(\.id) == ["series/300001492", "series/7", film.id])
        #expect(store.rows[0].checkpoints.map(\.seconds) == [43, 125, 85])
        #expect(try ContinueWatchingStore(fileURL: file).entries.map(\.seconds) == [43, 125, 90, 177, 85])
    }

    @Test @MainActor
    func completionOffersVerifiedNextOrTheTargetsOwnProgressAndKeepsOtherCheckpoints() throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        let first = episode("200028793", parent: "300001492", number: 1, seconds: 43)
        let later = episode("200028792", parent: "300001492", number: 2, seconds: 85)
        let other = episode("200028777", parent: "300001492", number: 17, seconds: 120)
        let target = try #require(TubiSite.titlePage(for: later.url))
        try store.record(other, paused: true)
        try store.record(first, paused: true)
        try store.complete(first)
        try store.complete(first)
        #expect(store.entries.count == 2)
        #expect(store.positions == [other])
        if case .next(let next) = store.rows[0].action(successor: target, entries: store.entries) {
            #expect(next == target)
        } else { Issue.record("A verified successor without progress should open without a seek.") }
        if case .resume(let checkpoint) = store.rows[0].action(successor: nil, entries: store.entries) {
            #expect(checkpoint == other)
        } else { Issue.record("An unverified successor should leave the other checkpoint usable.") }
        let finished = try #require(store.rows[0].anchor)
        let saved = [finished, other, later]
        if case .resume(let checkpoint) = store.rows[0].action(successor: target, entries: saved) {
            #expect(checkpoint == later)
        } else { Issue.record("The successor should resume at its own offset.") }
        let reopened = try ContinueWatchingStore(fileURL: file)
        #expect(reopened.entries.first?.seconds == first.duration)
        #expect(reopened.entries.first?.completion == .finished)
        try reopened.dismiss(id: first.id)
        #expect(reopened.rows[0].anchor == nil)
        #expect(reopened.positions == [other])
        try reopened.record(first, paused: true)
        #expect(reopened.positions == [first, other])
    }

    private func episode(_ id: String, parent: String?, number: Int, seconds: Int) -> PlaybackPosition {
        PlaybackPosition(url: URL(string: "https://tubitv.com/en-gb/tv-shows/\(id)/episode")!,
                         name: "Episode \(number)", releaseYear: nil, seconds: seconds, duration: 1400,
                         episode: EpisodeDetails(seriesName: "Same Series Name", seasonNumber: 1,
                                                 episodeNumber: number, title: nil, seriesID: parent))
    }
}
