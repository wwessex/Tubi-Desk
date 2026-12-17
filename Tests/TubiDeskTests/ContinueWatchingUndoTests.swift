import Foundation
import Testing
@testable import TubiDesk

@MainActor
struct ContinueWatchingUndoTests {
    @Test
    func restoresAnExactCheckpointAndKeepsTheSeriesGrouped() throws {
        let film = checkpoint(42, seconds: 150)
        let first = checkpoint(42, seconds: 120, episode: 1)
        let later = checkpoint(43, seconds: 165, episode: 2)
        try withStore([film, first, later]) { store, file in
            try store.removeFromContinueWatching(id: film.id)
            let filmUndo = try #require(store.pendingUndo)
            #expect(filmUndo.kind == .removal)
            #expect(filmUndo.titleID == film.id)
            #expect(try store.undo(filmUndo))

            try store.removeFromContinueWatching(id: later.id)
            let episodeUndo = try #require(store.pendingUndo)
            #expect(store.rows.first { $0.id == "series/300001492" }?.checkpoints == [first])
            #expect(try store.undo(episodeUndo))
            #expect(store.rows.first { $0.id == "series/300001492" }?.checkpoints == [first, later])
            #expect(try !store.undo(episodeUndo))
            let reopened = try ContinueWatchingStore(fileURL: file)
            #expect(reopened.entries == [film, first, later])
            #expect(reopened.pendingUndo == nil)
        }
    }

    @Test
    func restoresFinishedAndDismissedStatesWithoutChangingTheSibling() throws {
        let film = checkpoint(42, seconds: 150)
        let first = checkpoint(42, seconds: 120, episode: 1)
        let later = checkpoint(43, seconds: 165, episode: 2)
        try withStore([film, first, later]) { store, file in
            try store.markEpisodeFinished(id: first.id)
            let finishUndo = try #require(store.pendingUndo)
            let finished = try #require(store.rows.first?.anchor)
            #expect(finishUndo.kind == .episodeFinished)
            #expect(finished.seconds == first.duration)
            #expect(try store.undo(finishUndo))
            #expect(store.entries == [film, first, later])

            try store.markEpisodeFinished(id: first.id)
            let replaced = try #require(store.pendingUndo)
            try store.dismissSuggestion(id: first.id)
            let dismissalUndo = try #require(store.pendingUndo)
            #expect(dismissalUndo.kind == .suggestionDismissed)
            #expect(store.entries.first?.completion == .dismissed)
            #expect(store.rows.first?.checkpoints == [later])
            #expect(try !store.undo(replaced))
            #expect(try store.undo(dismissalUndo))
            #expect(store.rows.first?.anchor == finished)
            #expect(try ContinueWatchingStore(fileURL: file).entries == [finished, film, later])
        }
    }

    @Test
    func preservesNewerActivityAndRejectsAnObservationFromBeforeTheEdit() throws {
        let newer = checkpoint(41, seconds: 150)
        let target = checkpoint(42, seconds: 120, episode: 1)
        let sibling = checkpoint(43, seconds: 165, episode: 2)
        let older = checkpoint(44, seconds: 70)
        let advanced = checkpoint(43, seconds: 190, episode: 2)
        let replayed = checkpoint(42, seconds: 220, episode: 1)
        try withStore([newer, target, sibling, older]) { store, file in
            let oldSample = store.playbackObservation(for: target.id)
            let siblingSample = store.playbackObservation(for: sibling.id)
            try store.removeFromContinueWatching(id: target.id)
            let action = try #require(store.pendingUndo)
            try store.record(replayed, paused: true, observation: oldSample)
            try store.complete(target, observation: oldSample)
            #expect(store.entries == [newer, sibling, older])
            try store.record(advanced, paused: true, observation: siblingSample)
            #expect(try store.undo(action))
            try store.remove(id: target.id, observation: oldSample)
            #expect(store.entries == [advanced, newer, target, older])

            try store.removeFromContinueWatching(id: target.id)
            let staleUndo = try #require(store.pendingUndo)
            try store.record(replayed, paused: true, observation: store.playbackObservation(for: target.id))
            #expect(store.pendingUndo == nil)
            #expect(try !store.undo(staleUndo))
            #expect(try ContinueWatchingStore(fileURL: file).entries == [replayed, advanced, newer, older])

            try store.removeFromContinueWatching(id: target.id)
            let beforeCompletion = try #require(store.pendingUndo)
            try store.complete(replayed, observation: store.playbackObservation(for: target.id))
            #expect(store.pendingUndo == nil)
            #expect(try !store.undo(beforeCompletion))
            #expect(store.entries.first?.completion == .finished)
        }
    }

    @Test
    func retainsSeriesEnrichmentWhenUndoingCompletion() throws {
        let episode = checkpoint(42, seconds: 120, episode: 1, parent: nil)
        let sibling = checkpoint(43, seconds: 165, episode: 2)
        try withStore([episode, sibling]) { store, _ in
            try store.markEpisodeFinished(id: episode.id)
            let action = try #require(store.pendingUndo)
            let enriched = checkpoint(42, seconds: 120, episode: 1)
            try store.enrichEpisode(id: episode.id, episode: try #require(enriched.episode))
            #expect(store.pendingUndo == action)
            #expect(try store.undo(action))
            #expect(store.entries == [enriched, sibling])
            #expect(store.rows.map(\.id) == ["series/300001492"])
        }
    }

    @Test
    func failedWritesLeaveSavedProgressAndUndoAvailableForRetry() throws {
        let first = checkpoint(42, seconds: 120, episode: 1)
        let later = checkpoint(43, seconds: 165, episode: 2)
        try withStore([first, later]) { store, file in
            try store.removeFromContinueWatching(id: first.id)
            let action = try #require(store.pendingUndo)
            let saved = try Data(contentsOf: file)
            let parent = file.deletingLastPathComponent()
            let parked = parent.appending(component: "parked.json")
            try FileManager.default.moveItem(at: file, to: parked)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            let marker = file.appending(component: "keep")
            try Data([1]).write(to: marker)

            #expect(throws: CocoaError.self) { try store.markEpisodeFinished(id: later.id) }
            #expect(throws: CocoaError.self) { _ = try store.undo(action) }
            #expect(store.entries == [later])
            #expect(store.pendingUndo == action)
            #expect(try Data(contentsOf: parked) == saved)
            #expect(try Data(contentsOf: marker) == Data([1]))
            #expect(try Set(FileManager.default.contentsOfDirectory(atPath: parent.path)) == [file.lastPathComponent, parked.lastPathComponent])

            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: parked, to: file)
            #expect(try store.undo(action))
            #expect(try ContinueWatchingStore(fileURL: file).entries == [first, later])
        }
    }

    @Test
    func aChangedRestoreClearsUndoAndMakesOlderSamplesStale() throws {
        let film = checkpoint(42, seconds: 150)
        let first = checkpoint(42, seconds: 120, episode: 1)
        try withStore([film, first]) { store, _ in
            try store.removeFromContinueWatching(id: film.id)
            let action = try #require(store.pendingUndo)
            let unchanged = try ContinueWatchingMergePlan(local: store.entries, incoming: [], useBackupPositions: [])
            #expect(try store.applyRestore(unchanged) == .noChanges)
            try store.markEpisodeFinished(id: film.id)
            #expect(store.pendingUndo == action)
            let observation = store.playbackObservation(for: first.id)
            let changed = try ContinueWatchingMergePlan(local: store.entries, incoming: [film], useBackupPositions: [])
            #expect(try store.applyRestore(changed) == .applied)
            #expect(store.pendingUndo == nil)
            try store.complete(first, observation: observation)
            #expect(store.entries == [first, film])
            #expect(try !store.undo(action))
            try store.complete(first)
            try store.dismiss(id: first.id)
            try store.remove(id: film.id)
            #expect(store.pendingUndo == nil)
        }
    }

    private func withStore(_ entries: [PlaybackPosition], test: (ContinueWatchingStore, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "active/ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: file)
        for entry in entries.reversed() { try store.record(entry, paused: true) }
        try test(store, file)
    }

    private func checkpoint(_ id: Int, seconds: Int, episode: Int? = nil, parent: String? = "300001492") -> PlaybackPosition {
        let route = episode == nil ? "movies" : "tv-shows"
        let details = episode.map {
            EpisodeDetails(seriesName: "Fixture Series", seasonNumber: 1, episodeNumber: $0,
                           title: nil, seriesID: parent)
        }
        return PlaybackPosition(url: URL(string: "https://tubitv.com/en-gb/\(route)/\(id)/fixture")!,
                                name: "Fixture \(id)", releaseYear: 2001, seconds: seconds, duration: 1800, episode: details)
    }
}
