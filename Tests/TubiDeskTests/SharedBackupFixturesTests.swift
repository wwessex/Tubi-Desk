import Foundation
import Testing
@testable import TubiDesk

struct SharedBackupFixturesTests {
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Shared/TestFixtures/Library")

    @Test func windowsAndMacBackupsUseTheSamePortableContract() throws {
        if let output = ProcessInfo.processInfo.environment["TUBI_DESK_BACKUP_FIXTURE_OUTPUT"] {
            try Self.writeMacFixtures(to: URL(fileURLWithPath: output, isDirectory: true))
            return
        }

        for fixture in ["macos-v1", "macos-v2", "macos-v3", "windows-v3"] {
            let backup = try LibraryBackup.read(from: Self.fixtures.appending(path: fixture + ".json"))
            #expect(backup.titles.map(\.id) == ["movies/12345", "series/23456", "tv-shows/34567"])
            #expect(backup.titles.first?.dateAdded.timeIntervalSinceReferenceDate == 812_345_678.125)
            #expect(backup.savedViews.first?.options.minimumIMDbScore == 7)
            #expect(backup.savedViews.first?.options.sort == .tmdbScore)
            #expect(backup.savedViews.first?.isPinned == true)
            #expect(backup.watchNextTitleIDs == (fixture.hasSuffix("v1") ? nil : ["tv-shows/34567", "movies/12345"]))
            #expect(backup.viewingDiary?.first?.titleID == (fixture.hasSuffix("v3") ? "movies/99999" : nil))
        }

        if let output = ProcessInfo.processInfo.environment["TUBI_DESK_WINDOWS_BACKUP_OUTPUT"] {
            let backup = try LibraryBackup.read(from: URL(fileURLWithPath: output))
            #expect(backup.viewingDiary?.first?.titleID == "movies/99999")
            let mac = try LibraryBackup.read(from: Self.fixtures.appending(path: "macos-v3.json"))
            #expect(try backup.planMerge(into: mac).summary.hasChanges == false)
        }
    }

    @Test func roundTripsUnicodeTitleRoutes() throws {
        let backup = try LibraryBackup.read(from: Self.fixtures.appending(path: "macos-unicode-v3.json"))
        #expect(backup.titles.map { $0.url.absoluteString } == [
            "https://tubitv.com/en-gb/movies/12345/cafe%CC%81",
            "https://tubitv.com/series/23456/%F0%90%90%80"
        ])
        #expect(backup.viewingDiary?.first?.name == "फिल्म")
        let roundTrip = try LibraryBackup.decode(backup.encoded())
        #expect(roundTrip.titles == backup.titles)
        #expect(roundTrip.viewingDiary == backup.viewingDiary)
    }

    private static func writeMacFixtures(to directory: URL) throws {
        let date = Date(timeIntervalSinceReferenceDate: 812_345_678.125)
        let title = LibraryBackup.Title(id: "movies/12345", url: URL(string: "https://tubitv.com/en-gb/movies/12345/fixture-film")!,
            name: "Fixture Film", dateAdded: date, isFavourite: true, isWatched: false, releaseYear: 1998,
            imdbID: "tt0123456", runtimeSeconds: 5_401)
        let series = LibraryBackup.Title(id: "series/23456", url: URL(string: "https://tubitv.com/series/23456/fixture-series")!,
            name: "Fixture Series", dateAdded: date, isFavourite: false, isWatched: true)
        let episode = LibraryBackup.Title(id: "tv-shows/34567", url: URL(string: "https://tubitv.com/tv-shows/34567/fixture-episode")!,
            name: "Fixture Episode", dateAdded: date, isFavourite: false, isWatched: false)
        let collectionID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let collections = [LibraryBackup.Collection(id: collectionID, name: "Fixtures", titleIDs: [title.id, series.id])]
        let views = [LibraryBackup.SavedView(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            name: "Film Night", search: "Fixture", options: .init(unwatchedOnly: true, kind: .film,
                sort: .tmdbScore, releaseDecade: 1990, minimumIMDbScore: 7, maximumRuntimeMinutes: 120,
                collectionID: collectionID), isPinned: true)]
        let viewing = ViewingDiaryRecord(id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            titleID: "movies/99999", name: "Removed Film", url: URL(string: "https://tubitv.com/movies/99999/removed-film")!,
            releaseYear: nil, watchedOn: date)
        let v2 = LibraryBackup(titles: [title, series, episode], collections: collections, savedViews: views,
            watchNextTitleIDs: [episode.id, title.id])
        let v3 = LibraryBackup(titles: v2.titles, collections: collections, savedViews: views,
            watchNextTitleIDs: [episode.id, title.id], viewingDiary: [viewing])
        let bytes = try v2.encoded()
        var v1 = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        v1["version"] = 1
        v1["watchNextTitleIDs"] = nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: v1, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: directory.appending(path: "macos-v1.json"), options: .atomic)
        try bytes.write(to: directory.appending(path: "macos-v2.json"), options: .atomic)
        try v3.encoded().write(to: directory.appending(path: "macos-v3.json"), options: .atomic)
    }
}
