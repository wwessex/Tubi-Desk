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

    @Test
    func editedDatesChangeMonthAndSurviveRelaunchAndRestoreIntoAnEmptyLibrary() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let october = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 20, hour: 19, minute: 34)))
        let november = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 2, hour: 20, minute: 5)))
        let december = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 21, minute: 47)))

        let editedID: UUID
        let secondID: UUID
        let removedID: UUID
        let original: LibraryBackup
        do {
            let library = try LibraryStore(configuration: configuration)
            let anchor = try library.save(title: page("movies/100/unwatched"))
            let first = try library.save(title: page("movies/101/first"))
            let second = try library.save(title: page("movies/102/second"))
            let removed = try library.save(title: page("movies/103/removed"))
            try library.addToWatchNext([anchor, first])
            try library.setWatched(true, for: first)
            try library.setWatched(true, for: second)
            try library.setWatched(true, for: removed)
            original = library.makeBackup()
            editedID = try #require(original.viewingDiary?.first { $0.titleID == first.id }?.id)
            secondID = try #require(original.viewingDiary?.first { $0.titleID == second.id }?.id)
            removedID = try #require(original.viewingDiary?.first { $0.titleID == removed.id }?.id)

            try library.updateViewingDate(october, for: editedID)
            try library.updateViewingDate(november, for: secondID)
            try library.removeViewing(id: removedID)
            #expect(library.diaryMonths(in: calendar).map { calendar.component(.month, from: $0.month) } == [11, 10])

            try library.updateViewingDate(december, for: editedID)
            let sections = library.diaryMonths(in: calendar)
            #expect(sections.map { calendar.component(.month, from: $0.month) } == [12, 11])
            #expect(sections.map { $0.entries.map(\.id) } == [[editedID], [secondID]])
            #expect(sections.first?.entries.first?.watchedOn == december)
            #expect(library.makeBackup().titles == original.titles)
            #expect(library.watchNextTitles.map(\.id) == original.watchNextTitleIDs)
        }

        let reopened = try LibraryStore(configuration: configuration)
        let edited = try #require(reopened.viewingDiary.first)
        #expect(edited.id == editedID)
        #expect(edited.watchedOn == december)
        #expect(reopened.viewingDiary.map(\.id) == [editedID, secondID])
        #expect(!reopened.viewingDiary.contains { $0.id == removedID })
        #expect(reopened.lastRemovedViewing == nil)

        let backup = try LibraryBackup.decode(reopened.makeBackup().encoded())
        let restored = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let preview = try restored.previewMerge(backup)
        #expect(preview.summary.viewingDiary.added == 2)
        #expect(try restored.merge(backup, expecting: preview) == .applied)
        #expect(restored.viewingDiary.map(\.record) == reopened.viewingDiary.map(\.record))
        #expect(restored.diaryMonths(in: calendar).map { calendar.component(.month, from: $0.month) } == [12, 11])
        #expect(restored.makeBackup().titles == original.titles)
        #expect(restored.watchNextTitles.map(\.id) == original.watchNextTitleIDs)
    }

    @Test
    func removingAndUndoingTheLastEntryKeepsItsIdentityAndLeavesTheLibraryAlone() throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let title = try library.save(title: page("movies/101/first"))
        try library.setWatched(true, for: title)
        try library.addToWatchNext(title)
        let record = try #require(library.viewingDiary.first?.record)

        try library.removeViewing(id: record.id)
        #expect(library.viewingDiary.isEmpty)
        #expect(library.lastRemovedViewing == record)
        #expect(title.isWatched && title.isInWatchNext)

        try library.undoViewingRemoval()
        try library.undoViewingRemoval()
        #expect(library.viewingDiary.map(\.record) == [record])
        #expect(library.lastRemovedViewing == nil)
        #expect(title.isWatched && title.isInWatchNext)
    }

    @Test(arguments: [false, true])
    func watchNextUndoHandlesACompletionEntryRemovedInTheDiary(restoredFirst: Bool) throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let title = try library.save(title: page("movies/101/first"))
        try library.addToWatchNext(title)
        try library.markWatchedAndRemoveFromWatchNext(title)
        let entryID = try #require(library.viewingDiary.first?.id)
        try library.removeViewing(id: entryID)
        if restoredFirst {
            try library.undoViewingRemoval()
        }
        #expect(title.isWatched && !title.isInWatchNext)

        try library.undoWatchNextCompletion()
        try library.undoViewingRemoval()
        #expect(library.viewingDiary.isEmpty)
        #expect(library.lastRemovedViewing == nil)
        #expect(!title.isWatched && title.isInWatchNext)
    }

    @Test
    func restoringABackupWithTheRemovedEntryClearsRemovalUndo() throws {
        let library = try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true))
        let title = try library.save(title: page("movies/101/first"))
        try library.setWatched(true, for: title)
        let backup = library.makeBackup()
        let entryID = try #require(library.viewingDiary.first?.id)
        try library.removeViewing(id: entryID)
        #expect(library.lastRemovedViewing?.id == entryID)

        #expect(try library.merge(backup, expecting: library.previewMerge(backup)) == .applied)
        #expect(library.lastRemovedViewing == nil)
        try library.undoViewingRemoval()
        #expect(library.viewingDiary.map(\.id) == [entryID])
    }

    private func page(_ path: String) throws -> TubiSite.TitlePage {
        let url = try #require(URL(string: "https://tubitv.com/\(path)"))
        return try #require(TubiSite.titlePage(for: url))
    }
}
