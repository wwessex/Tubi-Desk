import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct ViewingDiaryTests {
    @Test
    func markingWatchedAndLoggingRewatchesPersistEvenAfterRemovingTheSavedTitle() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let first = try page("movies/101/first")
        let before = Date.now
        let recorded: [ViewingDiaryRecord]
        do {
            let library = try LibraryStore(configuration: configuration)
            let saved = try library.save(
                title: first, name: "First",
                details: .init(name: nil, releaseYear: 1998, imdbID: nil)
            )
            try library.setWatched(true, for: saved)
            try library.setWatched(true, for: saved)
            #expect(library.viewingDiary.count == 1)
            try library.logViewing(for: saved)
            #expect(library.viewingDiary.count == 2)
            #expect(saved.isWatched)
            try library.setWatched(false, for: saved)
            #expect(!saved.isWatched)
            try library.remove(saved)
            recorded = library.viewingDiary.map(\.record)
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.titles.isEmpty)
        #expect(reopened.viewingDiary.map(\.record) == recorded)
        #expect(Set(recorded.map(\.id)).count == 2)
        #expect(recorded.allSatisfy { $0.watchedOn >= before && $0.titleID == first.id && $0.url == first.url })
        #expect(recorded.map(\.watchedOn) == recorded.map(\.watchedOn).sorted(by: >))
        #expect(reopened.viewingDiary.map(\.displayName) == ["First (1998)", "First (1998)"])
    }

    @Test(arguments: [false, true])
    func undoingWatchNextCompletionRemovesOnlyItsDiaryEntry(previouslyWatched: Bool) throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let title = try library.save(title: page("movies/101/first"))
        let another = try library.save(title: page("movies/102/another"))
        try library.setWatched(true, for: another)
        try library.setWatched(previouslyWatched, for: title)
        let original = library.viewingDiary.map(\.record)

        try library.addToWatchNext(title)
        try library.markWatchedAndRemoveFromWatchNext(title)
        #expect(library.viewingDiary.count == original.count + 1)
        #expect(title.isWatched && !title.isInWatchNext)

        try library.undoWatchNextCompletion()
        #expect(library.viewingDiary.map(\.record) == original)
        #expect(title.isWatched == previouslyWatched)
        #expect(library.watchNextTitles.map(\.id) == [title.id])
    }

    @Test
    func backupMergesDiaryByViewingIDAndRetainsHistoryOfRemovedTitles() throws {
        let source = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let removed = try source.save(title: page("movies/101/removed"))
        try source.setWatched(true, for: removed)
        try source.logViewing(for: removed)
        try source.remove(removed)
        let data = try source.makeBackup().encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["version"] as? Int == 3)
        let backup = try LibraryBackup.decode(data)
        let local = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let localTitle = try local.save(title: page("movies/102/local"))
        try local.setWatched(true, for: localTitle)
        let preview = try local.previewMerge(backup)
        #expect(preview.summary.viewingDiary == .init(added: 2))
        #expect(try local.merge(backup, expecting: preview) == .applied)
        #expect(local.titles.map(\.id) == [localTitle.id])
        #expect(Set(local.viewingDiary.map(\.record.titleID)) == [removed.id, localTitle.id])
        #expect(local.viewingDiary.count == 3)
        let repeated = try local.previewMerge(backup)
        #expect(try local.merge(backup, expecting: repeated) == .noChanges)
        #expect(local.viewingDiary.count == 3)
    }

    @Test
    func versionThreeBackupRejectsDuplicateEntriesAndNonTitleLinks() throws {
        let source = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let saved = try source.save(title: page("movies/101/first"))
        try source.setWatched(true, for: saved)
        let data = try source.makeBackup().encoded()
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try #require(json["viewingDiary"] as? [[String: Any]])
        json["viewingDiary"] = entries + entries
        let duplicate = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: LibraryBackupError.invalidBackup) { try LibraryBackup.decode(duplicate) }

        var invalidEntry = try #require(entries.first)
        invalidEntry["url"] = "https://example.com/movies/101/first"
        json["viewingDiary"] = [invalidEntry]
        let invalid = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: LibraryBackupError.invalidBackup) { try LibraryBackup.decode(invalid) }
    }

    private func page(_ path: String) throws -> TubiSite.TitlePage {
        let url = try #require(URL(string: "https://tubitv.com/\(path)"))
        return try #require(TubiSite.titlePage(for: url))
    }
}
