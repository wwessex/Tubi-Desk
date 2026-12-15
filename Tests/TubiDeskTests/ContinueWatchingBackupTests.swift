import Foundation
import Testing
@testable import TubiDesk

struct ContinueWatchingBackupTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Shared/TestFixtures/Library")

    @Test(arguments: ["macos-v1", "macos-v2", "macos-v3", "windows-v3", "macos-unicode-v3", "continue-watching-legacy-v3"])
    func olderBackupsProduceNoProgressChanges(_ name: String) throws {
        let backup = try fixture(name)
        let local = try destination()
        let plan = try backup.planContinueWatching(into: local)
        #expect(backup.continueWatching == nil)
        #expect(plan.entries.isEmpty)
        #expect(plan.result == local)
        #expect(!plan.hasChanges)
    }

    @Test func v4RoundTripsProgressAndKeepsTheExistingLibraryExportVersions() throws {
        let backup = try fixture("continue-watching-v4")
        let positions = try backup.planContinueWatching(into: []).result
        #expect(positions.count == 15)
        #expect(positions.first?.name == "Épisode 新")
        #expect(positions.first?.url.absoluteString == "https://tubitv.com/en-us/tv-shows/5210/cafe%CC%81")
        #expect(positions.contains { $0.id == "movies/5210" })
        #expect(positions.first { $0.id == "tv-shows/5212" }?.completion == .dismissed)

        let library = try fixture("macos-v3")
        let file = try library.includingContinueWatching(positions)
        let encoded = try file.encoded()
        let roundTrip = try LibraryBackup.decode(encoded)
        #expect(roundTrip.titles == library.titles)
        #expect(roundTrip.viewingDiary == library.viewingDiary)
        #expect(roundTrip.watchNextTitleIDs == library.watchNextTitleIDs)
        #expect(try roundTrip.planContinueWatching(into: []).result == positions)

        for (name, version) in [("macos-v2", 2), ("macos-v3", 3)] {
            let data = try fixture(name).encoded()
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["version"] as? Int == version)
            #expect(json["continueWatching"] == nil)
        }

        let empty = try fixture("macos-v2").includingContinueWatching([])
        let decodedEmpty = try LibraryBackup.decode(empty.encoded())
        #expect(decodedEmpty.continueWatching == [])
        #expect(decodedEmpty.viewingDiary == [])
        #expect(try !decodedEmpty.planContinueWatching(into: positions).hasChanges)

        if let output = ProcessInfo.processInfo.environment["TUBI_DESK_V4_MAC_EXPORT"] {
            try encoded.write(to: URL(fileURLWithPath: output))
        }
        if let input = ProcessInfo.processInfo.environment["TUBI_DESK_V4_WINDOWS_INPUT"] {
            let windows = try LibraryBackup.read(from: URL(fileURLWithPath: input))
            #expect(windows.titles == library.titles)
            #expect(windows.viewingDiary == library.viewingDiary)
            #expect(try windows.planContinueWatching(into: []).result == positions)
        }
    }

    @Test func mergeKeepsOrderAndTerminalStatesAndUsesOnlySelectedTimingPairs() throws {
        let backup = try fixture("continue-watching-v4")
        var local = try destination()
        local[10].episode = EpisodeDetails(seriesName: "Trusted parent", seasonNumber: 2, episodeNumber: 10,
                                           title: nil, seriesID: "300001492")

        let plan = try backup.planContinueWatching(into: local)
        #expect(plan.entries.map(\.outcome) == [
            .added, .appliedDismissal, .keptLocal, .keptLocal, .keptLocal, .keptLocal, .keptLocal, .alreadyPresent,
            .alreadyPresent, .alreadyPresent, .keptLocal, .keptLocal, .added, .added, .added
        ])
        #expect(plan.entries.filter(\.canUseBackupPosition).map(\.backup.id) == ["movies/5100", "tv-shows/5109"])
        #expect(plan.result.map(\.id) == local.map(\.id) + ["tv-shows/5210", "tv-shows/5211", "tv-shows/5212", "movies/5210"])
        #expect(plan.result[0] == local[0])
        #expect(plan.result[2].completion == .dismissed)
        #expect(plan.result[2].duration == local[2].duration)

        let chosen: Set = ["tv-shows/5109", "tv-shows/5103", "tv-shows/5108"]
        let replacement = try backup.planContinueWatching(into: local, useBackupPositions: chosen)
        #expect(replacement.result[0] == local[0])
        #expect(replacement.result[4] == local[4])
        #expect(replacement.result[9] == local[9])
        let replaced = replacement.result[10]
        #expect(replaced.seconds == 180)
        #expect(replaced.duration == 1889)
        #expect(replaced.url == local[10].url)
        #expect(replaced.name == local[10].name)
        #expect(replaced.episode == local[10].episode)
        #expect(try !backup.planContinueWatching(into: replacement.result, useBackupPositions: chosen).hasChanges)
    }

    @Test func validatesUntrustedMetadataAndCanonicalisesThePortableURL() throws {
        let backup = try decode("""
            {"titleID":"tv-shows/5","url":"https://www.tubitv.com/en-gb/tv-shows/5/caf%C3%A9?tracking=1#anchor",
             "name":"Épisode {name: value}", "positionSeconds":5,"durationSeconds":8,"state":"inProgress",
             "episode":{"seasonNumber":0,"episodeNumber":9999,"seriesID":"300001492"}}
            """)
        let position = try #require(backup.planContinueWatching(into: []).result.first)
        #expect(position.url.absoluteString == "https://tubitv.com/en-gb/tv-shows/5/caf%C3%A9")
        #expect(position.episode?.seriesID == nil)
        let withTrustedParent = PlaybackPosition(url: position.url, name: position.name, releaseYear: 9999,
            seconds: 5, duration: 8, episode: EpisodeDetails(seriesName: "Fixture", seasonNumber: 0,
                                                             episodeNumber: 9999, title: nil, seriesID: "300001492"))
        let data = try backup.includingContinueWatching([withTrustedParent]).encoded()
        #expect(!String(decoding: data, as: UTF8.self).contains("300001492"))
        #expect(try LibraryBackup.decode(data).planContinueWatching(into: []).result.first?.episode?.seriesID == nil)
    }

    @Test(arguments: [
        "null", "{\"titleID\":\"movies/1\",\"titleID\":\"movies/1\"}",
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","\u006Eame":"Duplicate","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":6,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5.5,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5.0,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5e0,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress",}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":8,"durationSeconds":8,"state":"finished"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com/movies/2","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"movies/1","url":"https://tubitv.com.example/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}"#,
        #"{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress","episode":{"seasonNumber":1000}}"#,
        #"{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress","episode":{"episodeNumber":0}}"#,
        #"{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":8,"durationSeconds":8,"state":"other","episode":{}}"#
    ])
    func rejectsInvalidProgress(_ entry: String) {
        #expect(throws: LibraryBackupError.invalidBackup) { try decode(entry) }
    }

    @Test func rejectsMissingNullAndDuplicateProgress() throws {
        let base = #"{"format":"tubi-desk-library","version":4,"titles":[],"collections":[],"savedViews":[],"watchNextTitleIDs":[],"viewingDiary":[]"#
        for ending in ["}", #","continueWatching":null}"#, #","continueWatching":[],"continueWatching":[]}"#] {
            #expect(throws: LibraryBackupError.invalidBackup) {
                try LibraryBackup.decode(Data((base + ending).utf8))
            }
        }
        let film = #"{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}"#
        #expect(throws: LibraryBackupError.invalidBackup) { try decode(film + "," + film) }
    }

    @Test @MainActor func storeRejectsStalePreviewAndPersistsDismissals() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appending(path: "ContinueWatching.json")
        let store = try ContinueWatchingStore(fileURL: path)
        let initial = try fixture("continue-watching-destination-v4")
        #expect(try store.applyRestore(initial.planContinueWatching(into: store.entries)) == .applied)
        try store.enrichEpisode(id: "tv-shows/5101",
                                episode: EpisodeDetails(seriesName: "Fixture Séries", seasonNumber: 2, episodeNumber: 2,
                                                        title: nil, seriesID: "300001492"))
        #expect(store.rows.contains { $0.id == "series/300001492" })
        let backup = try fixture("continue-watching-v4")
        let stale = try backup.planContinueWatching(into: store.entries, useBackupPositions: ["movies/5100"])
        let localFilm = store.entries[0]
        try store.record(PlaybackPosition(url: localFilm.url, name: localFilm.name, releaseYear: nil, seconds: 91,
                                          duration: localFilm.duration), paused: true)
        let changed = try Data(contentsOf: path)
        #expect(try store.applyRestore(stale) == .previewChanged)
        #expect(try Data(contentsOf: path) == changed)

        let beforeDismissal = try backup.planContinueWatching(into: store.entries)
        try store.dismiss(id: "tv-shows/5106")
        let afterDismissal = try Data(contentsOf: path)
        #expect(try store.applyRestore(beforeDismissal) == .previewChanged)
        #expect(try Data(contentsOf: path) == afterDismissal)

        let plan = try backup.planContinueWatching(into: store.entries)
        #expect(try store.applyRestore(plan) == .applied)
        let reopened = try ContinueWatchingStore(fileURL: path)
        #expect(reopened.entries == plan.result)
        #expect(reopened.entries.first?.seconds == 91)
        #expect(reopened.entries.first { $0.id == "tv-shows/5101" }?.completion == .dismissed)
        #expect(reopened.entries.first { $0.id == "tv-shows/5102" }?.completion == .dismissed)
        #expect(reopened.entries.first { $0.id == "tv-shows/5106" }?.completion == .dismissed)
        #expect(!reopened.rows.contains { $0.id == "series/300001492" })
        #expect(reopened.positions.allSatisfy { $0.completion == nil })
        #expect(try reopened.applyRestore(backup.planContinueWatching(into: reopened.entries)) == .noChanges)
        #expect(try !initial.planContinueWatching(into: reopened.entries).hasChanges)

        let emptyPath = root.appending(path: "unwritable")
        let otherStore = try ContinueWatchingStore(fileURL: emptyPath)
        let pending = try backup.planContinueWatching(into: otherStore.entries)
        try FileManager.default.createDirectory(at: emptyPath, withIntermediateDirectories: false)
        #expect(throws: (any Error).self) { try otherStore.applyRestore(pending) }
        #expect(otherStore.entries.isEmpty)
    }

    private func fixture(_ name: String) throws -> LibraryBackup {
        try LibraryBackup.read(from: Self.fixtures.appending(path: name + ".json"))
    }

    private func destination() throws -> [PlaybackPosition] {
        try fixture("continue-watching-destination-v4").planContinueWatching(into: []).result
    }

    private func decode(_ entries: String) throws -> LibraryBackup {
        try LibraryBackup.decode(Data("""
            {"format":"tubi-desk-library","version":4,"titles":[],"collections":[],"savedViews":[],
             "watchNextTitleIDs":[],"viewingDiary":[],"continueWatching":[\(entries)]}
            """.utf8))
    }
}
