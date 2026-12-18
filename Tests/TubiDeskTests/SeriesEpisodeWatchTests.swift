import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@MainActor
struct SeriesEpisodeWatchTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Shared/TestFixtures")

    @Test
    func sharedWatchedStateCasesPreserveEpisodeCheckpoints() throws {
        let fixture = try loadFixture()
        let page = try #require(TubiSite.titlePage(for: fixture.episode.url))
        let details = fixture.episode.details
        let episode = try identity(for: page, details: details)
        let olderFinish = fixture.episode.position(seconds: fixture.episode.duration, completion: .finished)
        let sibling = PlaybackPosition(url: fixture.sibling.url, name: "Other episode", releaseYear: nil,
                                       seconds: fixture.sibling.seconds, duration: fixture.episode.duration,
                                       episode: .init(seriesName: nil, seasonNumber: fixture.episode.season,
                                                      episodeNumber: fixture.sibling.number, title: nil,
                                                      seriesID: episode.seriesID))
        for scenario in fixture.cases {
            let directory = try makeDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let progressFile = directory.appending(component: "ContinueWatching.json")
            var library = try openLibrary(in: directory)
            var playback = try ContinueWatchingStore(fileURL: progressFile)
            try playback.record(sibling, paused: true)
            try playback.record(fixture.episode.position(seconds: fixture.episode.initialSeconds), paused: true)
            if scenario.start != .active { try playback.complete(olderFinish) }
            if scenario.start == .dismissed { try playback.dismiss(id: episode.episodeID) }

            for step in scenario.steps {
                let before = try Data(contentsOf: progressFile)
                switch step.action {
                case .adopt:
                    let entry = try #require(playback.entries.first { $0.id == episode.episodeID })
                    try library.registerVerifiedEpisodeWatch(episode, checkpoint: entry)
                case .adoptOlderFinish:
                    try library.registerVerifiedEpisodeWatch(episode, checkpoint: olderFinish)
                case .watch:
                    try library.setEpisodeWatched(true, for: episode)
                case .unwatch:
                    try library.setEpisodeWatched(false, for: episode)
                case .save:
                    try library.save(title: page)
                case .remove:
                    try library.remove(#require(library.savedTitle(id: page.id)))
                case .reopen:
                    library = try openLibrary(in: directory)
                    playback = try ContinueWatchingStore(fileURL: progressFile)
                case .rewatch:
                    let position = fixture.episode.position(seconds: fixture.episode.rewatchSeconds)
                    try playback.record(position, paused: true)
                    #expect(playback.positions.first == position)
                }

                #expect(library.episodeWatched(episode) == step.watched, "\(scenario.name) — \(step.action)")
                #expect(library.savedTitle(id: page.id)?.isWatched == (step.saved == true ? step.watched : nil))
                #expect(library.viewingDiary.isEmpty && library.watchNextTitles.isEmpty)
                #expect(playback.entries.first { $0.id == sibling.id } == sibling)
                if step.action != .rewatch {
                    #expect(try Data(contentsOf: progressFile) == before)
                }
            }
        }
    }

    @Test(arguments: [true, false])
    func verifiedWatchlistFlagSurvivesRemovalWithoutACompletion(watchedAtRemoval: Bool) throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let playback = try ContinueWatchingStore(fileURL: file)
        let library = try openLibrary(in: directory)
        let page = try #require(TubiSite.titlePage(for: fixture.episode.url))
        let episode = try identity(for: page, details: fixture.episode.details)

        try library.registerVerifiedEpisodeWatch(episode, checkpoint: playback.entry(for: episode))
        #expect(library.episodeWatched(episode) == nil)
        let saved = try library.save(title: page)
        try library.setWatched(true, for: saved)
        #expect(library.episodeWatchValue(episode).revision == nil)
        let diary = library.viewingDiary.map(\.id)

        try library.registerVerifiedEpisodeWatch(episode, checkpoint: playback.entry(for: episode))
        #expect(library.episodeWatchValue(episode).revision != nil)
        if !watchedAtRemoval { try library.setWatched(false, for: saved) }
        let current = library.episodeWatchValue(episode)
        try library.registerVerifiedEpisodeWatch(episode, checkpoint: playback.entry(for: episode))
        #expect(library.episodeWatchValue(episode) == current)

        try library.remove(saved)
        let reopened = try openLibrary(in: directory)
        #expect(reopened.savedTitle(id: page.id) == nil)
        #expect(reopened.episodeWatched(episode) == watchedAtRemoval)
        #expect(reopened.viewingDiary.map(\.id) == diary)
        #expect(try reopened.save(title: page).isWatched == watchedAtRemoval)
        #expect(playback.entries.isEmpty && !FileManager.default.fileExists(atPath: file.path))
    }

    @Test
    func finishAndUndoRestorePriorWatchedStateUnlessThereIsANewerEdit() throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(component: "ContinueWatching.json")
        let library = try openLibrary(in: directory)
        let playback = try ContinueWatchingStore(fileURL: file, library: library)
        let checkpoint = fixture.episode.position(seconds: fixture.episode.initialSeconds)
        let page = try #require(TubiSite.titlePage(for: checkpoint.url))
        let episode = try identity(for: page, details: fixture.episode.details)

        try playback.record(checkpoint, paused: true)
        for prior in [nil, false, true] as [Bool?] {
            if let prior { try library.setEpisodeWatched(prior, for: episode) }
            let before = library.episodeWatchValue(episode)
            try playback.markEpisodeFinished(id: episode.episodeID)
            #expect(library.episodeWatched(episode) == true)
            #expect(playback.entries.first?.completion == .finished)
            let undo = try #require(playback.pendingUndo)
            #expect(try playback.undo(undo))
            #expect(library.episodeWatchValue(episode) == before)
            #expect(playback.entries == [checkpoint])
        }

        try library.setEpisodeWatched(false, for: episode)
        try playback.markEpisodeFinished(id: episode.episodeID)
        let undo = try #require(playback.pendingUndo)
        try library.setEpisodeWatched(false, for: episode)
        try library.setEpisodeWatched(true, for: episode)
        let newer = library.episodeWatchValue(episode)
        #expect(try playback.undo(undo))
        #expect(library.episodeWatchValue(episode) == newer)
        #expect(playback.entries == [checkpoint])

        try library.setEpisodeWatched(false, for: episode)
        try playback.complete(fixture.episode.position(seconds: fixture.episode.duration))
        #expect(try openLibrary(in: directory).episodeWatched(episode) == true)
        let rewatch = fixture.episode.position(seconds: fixture.episode.rewatchSeconds)
        try playback.record(rewatch, paused: true)
        #expect(playback.entries == [rewatch])
        #expect(library.episodeWatched(episode) == true)
        try library.setEpisodeWatched(false, for: episode)
        #expect(playback.entries == [rewatch])
    }

    @Test(arguments: [false, true])
    func undoPreservesNewerWatchlistEdits(logRewatch: Bool) throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try openLibrary(in: directory)
        let file = directory.appending(component: "ContinueWatching.json")
        let playback = try ContinueWatchingStore(fileURL: file, library: library)
        let checkpoint = fixture.episode.position(seconds: fixture.episode.initialSeconds)
        let page = try #require(TubiSite.titlePage(for: checkpoint.url))
        let episode = try identity(for: page, details: fixture.episode.details)
        let title = try library.save(title: page)
        try playback.record(checkpoint, paused: true)
        try playback.markEpisodeFinished(id: page.id)
        let undo = try #require(playback.pendingUndo)
        let finished = library.episodeWatchValue(episode)

        if logRewatch {
            try library.logViewing(for: title)
        } else {
            try library.setWatched(false, for: title)
            try library.setWatched(true, for: title)
        }
        let newer = library.episodeWatchValue(episode)
        #expect(newer.revision != finished.revision)
        #expect(try playback.undo(undo))
        #expect(library.episodeWatchValue(episode) == newer)
        #expect(try ContinueWatchingStore(fileURL: file).entries == [checkpoint])
        let reopened = try openLibrary(in: directory)
        #expect(reopened.episodeWatched(episode) == true)
        #expect(reopened.viewingDiary.count == 1)
        #expect(reopened.makeBackup().titles.first?.isWatched == true)
    }

    @Test
    func portableBackupsKeepTheExistingWatchedFlagsAndProgressShape() throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let progressFile = directory.appending(component: "ContinueWatching.json")
        let library = try openLibrary(in: directory)
        let playback = try ContinueWatchingStore(fileURL: progressFile)
        let page = try #require(TubiSite.titlePage(for: fixture.episode.url))
        let episode = try identity(for: page, details: fixture.episode.details)
        let checkpoint = fixture.episode.position(seconds: fixture.episode.initialSeconds)
        try playback.record(checkpoint, paused: true)
        let bytes = try Data(contentsOf: progressFile)
        let emptyBackup = try library.makeBackup().encoded()

        try library.setEpisodeWatched(true, for: episode)
        #expect(try library.makeBackup().encoded() == emptyBackup)
        for file in fixture.libraryBackups {
            let backup = try readBackup(file)
            let plan = try library.previewMerge(backup)
            _ = try library.merge(backup, expecting: plan)
            #expect(library.savedTitle(id: episode.episodeID)?.isWatched == true)
            #expect(try Data(contentsOf: progressFile) == bytes)
        }

        let backup = try readBackup(fixture.progressBackup)
        let plan = try backup.planContinueWatching(into: playback.entries)
        let incoming = try #require(plan.result.first { $0.id == fixture.restoredEpisode })
        let incomingPage = try #require(TubiSite.titlePage(for: incoming.url))
        let restoredEpisode = try identity(for: incomingPage, details: fixture.episode.details)
        try library.setEpisodeWatched(false, for: restoredEpisode)
        let libraryBytes = try library.makeBackup().encoded()
        #expect(try playback.applyRestore(plan) == .applied)
        let reopened = try openLibrary(in: directory)
        #expect(reopened.episodeWatched(restoredEpisode) == false)
        #expect(reopened.episodeWatched(episode) == true)
        #expect(try reopened.makeBackup().encoded() == libraryBytes)
        #expect(playback.entries.first { $0.id == checkpoint.id } == checkpoint)
        #expect(playback.entries.first { $0.id == restoredEpisode.episodeID }?.completion == .dismissed)

        let exported = try LibraryBackup.decode(reopened.makeBackup().includingContinueWatching(playback.entries).encoded())
        #expect(exported.titles == reopened.makeBackup().titles)
        #expect(exported.continueWatching?.count == playback.entries.count)
        #expect(!exported.titles.contains { $0.id == restoredEpisode.episodeID })
        #expect(try exported.planContinueWatching(into: playback.entries).hasChanges == false)
    }

    @Test
    func rejectsAConflictingParentAndRetainsTheExistingFlag() throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try openLibrary(in: directory)
        let page = try #require(TubiSite.titlePage(for: fixture.episode.url))
        let verified = try identity(for: page, details: fixture.episode.details)
        let incorrect = try identity(for: page, details: .init(seriesName: nil, seasonNumber: nil, episodeNumber: nil,
                                                              title: nil, seriesID: "337"))
        let filmURL = try #require(URL(string: "https://tubitv.com/movies/34567/film"))
        let film = try #require(TubiSite.titlePage(for: filmURL))
        let wrongKind = TubiSite.TitlePage(id: film.id, url: film.url, kind: .episode, defaultName: film.defaultName)
        #expect(SeriesEpisodeIdentity(.verified(wrongKind, .init(name: wrongKind.defaultName, releaseYear: nil,
                                                               imdbID: nil, trailer: nil, episode: fixture.episode.details))) == nil)
        try library.setEpisodeWatched(true, for: verified)
        #expect(library.episodeWatched(incorrect) == nil)
        #expect(throws: LibraryError.episodeSeriesMismatch) {
            try library.setEpisodeWatched(false, for: incorrect)
        }
        #expect(try openLibrary(in: directory).episodeWatched(verified) == true)
    }

    @Test
    func failedSavedEpisodeWriteKeepsTheExistingFlagAvailableForRetry() throws {
        let fixture = try loadFixture()
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = try #require(TubiSite.titlePage(for: fixture.episode.url))
        let episode = try identity(for: page, details: fixture.episode.details)
        let library = try openLibrary(in: directory)
        try library.save(title: page)

        let readOnly = try LibraryStore(configuration: ModelConfiguration("Library",
            url: directory.appending(component: "Library.store"), allowsSave: false, cloudKitDatabase: .none))
        let file = directory.appending(component: "ContinueWatching.json")
        let playback = try ContinueWatchingStore(fileURL: file, library: readOnly)
        let checkpoint = fixture.episode.position(seconds: fixture.episode.initialSeconds)
        try playback.record(checkpoint, paused: true)
        let before = try Data(contentsOf: file)
        #expect(throws: (any Error).self) {
            try playback.markEpisodeFinished(id: episode.episodeID)
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(playback.entries == [checkpoint] && playback.pendingUndo == nil)
        #expect(readOnly.episodeWatched(episode) == false)
        let reopened = try openLibrary(in: directory)
        #expect(reopened.episodeWatched(episode) == false)
        let retry = try ContinueWatchingStore(fileURL: file, library: reopened)
        try retry.markEpisodeFinished(id: episode.episodeID)
        #expect(try openLibrary(in: directory).episodeWatched(episode) == true)
        #expect(retry.entries.first?.completion == .finished)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(component: "tubi-watched-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func openLibrary(in directory: URL) throws -> LibraryStore {
        try LibraryStore(configuration: ModelConfiguration("Library",
            url: directory.appending(component: "Library.store"), cloudKitDatabase: .none))
    }

    private func loadFixture() throws -> Fixture {
        let path = Self.fixtures.appending(path: "Series/episode-watched-cases.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: path))
    }

    private func readBackup(_ name: String) throws -> LibraryBackup {
        try LibraryBackup.read(from: Self.fixtures.appending(path: "Library/\(name).json"))
    }

    private func identity(for page: TubiSite.TitlePage, details: EpisodeDetails) throws -> SeriesEpisodeIdentity {
        try #require(SeriesEpisodeIdentity(.verified(page, .init(name: page.defaultName, releaseYear: nil,
                                                               imdbID: nil, trailer: nil, episode: details))))
    }

    private struct Fixture: Decodable {
        struct Episode: Decodable {
            let url: URL
            let seriesID: String
            let season: Int
            let number: Int
            let duration: Int
            let initialSeconds: Int
            let rewatchSeconds: Int

            var details: EpisodeDetails {
                .init(seriesName: "Fixture series", seasonNumber: season, episodeNumber: number, title: nil, seriesID: seriesID)
            }

            func position(seconds: Int, completion: PlaybackPosition.Completion? = nil) -> PlaybackPosition {
                .init(url: url, name: "Fixture episode", releaseYear: nil, seconds: seconds, duration: duration,
                      episode: details, completion: completion)
            }
        }

        struct Sibling: Decodable {
            let url: URL
            let number: Int
            let seconds: Int
        }

        struct Scenario: Decodable {
            enum Start: String, Decodable { case active, finished, dismissed }

            struct Step: Decodable {
                enum Action: String, Decodable { case adopt, adoptOlderFinish, watch, unwatch, save, remove, reopen, rewatch }
                let action: Action
                let watched: Bool?
                let saved: Bool?
            }

            let name: String
            let start: Start
            let steps: [Step]
        }

        let episode: Episode
        let sibling: Sibling
        let libraryBackups: [String]
        let progressBackup: String
        let restoredEpisode: String
        let cases: [Scenario]
    }
}
