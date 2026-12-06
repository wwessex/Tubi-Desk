import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct LibraryBackupTests {
    @Test
    func portableFileRestoresMetadataMembershipsAndPinnedFiltersAfterRelaunch() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let source = try memoryLibrary()
        let film = try source.save(
            title: page("movies/15/a-film"), name: "A film",
            details: TubiTitleDetails(name: nil, releaseYear: 1993, imdbID: "tt1234567", runtimeSeconds: 5_219)
        )
        let episode = try source.save(title: page("tv-shows/123/an-episode"))
        let series = try source.save(title: page("series/124/a-series"))
        let unqueued = try source.save(title: page("movies/125/unqueued"))
        for title in [episode, unqueued, film, series] {
            try source.addToWatchNext(title)
        }
        try source.moveInWatchNext(series, .up)
        try source.removeFromWatchNext(unqueued)
        let orderedIDs = [episode.id, series.id, film.id]
        #expect(source.watchNextTitles.map(\.id) == orderedIDs)
        let collection = try source.createCollection(named: "Weekend")
        _ = try source.createCollection(named: "Empty Collection")
        try source.setMembership(true, for: film, in: collection)
        try source.setFavourite(true, for: film)
        try source.setWatched(true, for: episode)
        let view = try source.saveWatchlistView(
            named: "Short 90s films", search: "film",
            options: WatchlistOptions(
                unwatchedOnly: true, kind: .film, sort: .shortestFirst, releaseDecade: 1990,
                minimumIMDbScore: 6, maximumRuntimeMinutes: 90, collectionID: collection.id
            )
        )
        try source.setPinned(true, for: view)

        let backupFile = folder.appending(path: "backup.json")
        let sourceData = try source.makeBackup().encoded()
        let json = try #require(JSONSerialization.jsonObject(with: sourceData) as? [String: Any])
        #expect(json["version"] as? Int == 3)
        #expect(json["watchNextTitleIDs"] as? [String] == orderedIDs)
        #expect(!String(decoding: sourceData, as: UTF8.self).contains("watchNextPosition"))
        try sourceData.write(to: backupFile)
        let backup = try LibraryBackup.read(from: backupFile)
        let configuration = configuration(in: folder)
        do {
            let restored = try LibraryStore(configuration: configuration)
            let preview = try restored.previewMerge(backup)
            #expect(preview.summary.titles == .init(added: 4))
            #expect(preview.summary.collections == .init(added: 2))
            #expect(preview.summary.savedViews == .init(added: 1))
            #expect(preview.summary.watchNext == .init(added: 3))
            #expect(preview.summary.viewingDiary == .init(added: 1))
            #expect(restored.titles.isEmpty)
            #expect(restored.collections.isEmpty)
            #expect(restored.watchlistViews.isEmpty)
            #expect(restored.watchNextTitles.isEmpty)
            #expect(try restored.merge(backup, expecting: preview) == .applied)
            #expect(restored.watchNextTitles.map(\.id) == orderedIDs)
            #expect(restored.watchNextKnownFilmRuntimeSeconds == 5_219)
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(try reopened.makeBackup().encoded() == sourceData)
        #expect(reopened.savedTitle(id: film.id)?.kind == .film)
        #expect(reopened.savedTitle(id: episode.id)?.kind == .episode)
        #expect(reopened.savedTitle(id: series.id)?.kind == .series)
        #expect(reopened.savedTitle(id: unqueued.id)?.isInWatchNext == false)
        #expect(reopened.savedTitle(id: episode.id)?.isWatched == true)
        #expect(reopened.viewingDiary.map(\.record.titleID) == [episode.id])
        #expect(reopened.savedTitle(id: film.id)?.isFavourite == true)
        #expect(reopened.watchNextTitles.map(\.id) == orderedIDs)
        #expect(reopened.watchNextKnownFilmRuntimeSeconds == 5_219)
        #expect(reopened.savedTitle(id: film.id)?.collections.map(\.id) == [collection.id])
        #expect(reopened.pinnedWatchlistViews.map(\.id) == [view.id])
        #expect(try !reopened.previewMerge(backup).summary.hasChanges)
    }

    @Test
    func populatedMergeAddsDetailsAndRemapsCollectionsWithoutOverwritingLocalData() throws {
        let source = try memoryLibrary()
        let original = try source.save(
            title: page("movies/15/old-slug"), name: "Source name",
            details: TubiTitleDetails(name: nil, releaseYear: 1998, imdbID: "tt1234567", runtimeSeconds: 5_400)
        )
        let newFilm = try source.save(title: page("movies/16/a-film"), name: "Local name")
        let sourceCollection = try source.createCollection(named: "Horror")
        try source.setMembership(true, for: original, in: sourceCollection)
        try source.setMembership(true, for: newFilm, in: sourceCollection)
        try source.setWatched(true, for: original)
        try source.addToWatchNext(newFilm)
        try source.addToWatchNext(original)
        let sourceView = try source.saveWatchlistView(
            named: "Night", search: "film",
            options: WatchlistOptions(kind: .film, sort: .shortestFirst, collectionID: sourceCollection.id)
        )
        try source.setPinned(true, for: sourceView)

        let local = try memoryLibrary()
        let existing = try local.save(
            title: page("movies/15/new-slug"), name: "Local name",
            details: TubiTitleDetails(name: nil, releaseYear: 1999, imdbID: nil)
        )
        let localURL = existing.url
        let localDate = existing.dateAdded
        try local.setFavourite(true, for: existing)
        let other = try local.save(title: page("series/17/other"))
        try local.addToWatchNext(existing)
        try local.addToWatchNext(other)
        let localCollection = try local.createCollection(named: "horror")
        try local.setMembership(true, for: other, in: localCollection)
        let localView = try local.saveWatchlistView(named: "NIGHT", search: "", options: WatchlistOptions())

        let backup = try LibraryBackup.decode(source.makeBackup().encoded())
        let preview = try local.previewMerge(backup)
        #expect(preview.summary.titles == .init(added: 1, updated: 1))
        #expect(preview.summary.collections == .init(updated: 1))
        #expect(preview.summary.savedViews == .init(added: 1))
        #expect(preview.summary.watchNext == .init(added: 1))
        #expect(preview.watchNext?.alreadyQueued == 1)
        #expect(preview.watchNext?.projectedTitleIDs == [existing.id, other.id, newFilm.id])
        #expect(try local.merge(backup, expecting: preview) == .applied)
        #expect(local.watchNextTitles.map(\.id) == [existing.id, other.id, newFilm.id])
        #expect(Set(local.titles.map(\.id)) == [existing.id, newFilm.id, other.id])
        #expect(existing.name == "Local name")
        #expect(existing.url == localURL)
        #expect(existing.dateAdded == localDate)
        #expect(existing.releaseYear == 1999)
        #expect(existing.imdbID == "tt1234567")
        #expect(existing.runtimeMinutes == 90)
        #expect(existing.isWatched && existing.isFavourite)
        #expect(local.collections.map(\.id) == [localCollection.id])
        #expect(Set(localCollection.titles.map(\.id)) == [existing.id, newFilm.id, other.id])
        #expect(local.watchlistViews.count == 2)
        #expect(localView.name == "NIGHT")
        let importedView = try #require(local.pinnedWatchlistViews.first)
        #expect(importedView.id == sourceView.id)
        #expect(importedView.name == "Night (2)")
        #expect(importedView.options.collectionID == localCollection.id)
        #expect(importedView.options.sort == .shortestFirst)
        let repeated = try local.previewMerge(backup)
        #expect(!repeated.summary.hasChanges)
        #expect(try local.merge(backup, expecting: repeated) == .noChanges)
    }

    @Test
    func sameIDsKeepLocalRenamesAndViewSettingsAndRestorePin() throws {
        let source = try memoryLibrary()
        let collection = try source.createCollection(named: "Short Films")
        let view = try source.saveWatchlistView(
            named: "Tonight", search: "drama", options: WatchlistOptions(collectionID: collection.id)
        )

        let local = try memoryLibrary()
        let original = source.makeBackup()
        _ = try local.merge(original, expecting: local.previewMerge(original))
        let renamedCollection = try #require(local.collections.first)
        let renamedView = try #require(local.watchlistViews.first)
        try local.rename(renamedCollection, to: "Weekend")
        try local.rename(renamedView, to: "Weekend Picks")
        let currentOptions = WatchlistOptions(kind: .film, sort: .imdbScore, collectionID: collection.id)
        try local.update(renamedView, search: "mystery", options: currentOptions)
        try source.setPinned(true, for: view)

        let backup = source.makeBackup()
        let preview = try local.previewMerge(backup)
        #expect(preview.summary.savedViews == .init(updated: 1))
        #expect(preview.summary.collections == .init())
        _ = try local.merge(backup, expecting: preview)
        #expect(local.collections.map(\.name) == ["Weekend"])
        #expect(local.pinnedWatchlistViews.map(\.id) == [view.id])
        #expect(renamedView.name == "Weekend Picks")
        #expect(renamedView.search == "mystery")
        #expect(renamedView.options == currentOptions)
    }

    @Test
    func aChangedPreviewRequiresASecondConfirmation() throws {
        let source = try memoryLibrary()
        let film = try page("movies/15/a-film")
        try source.save(title: film)
        let collection = try source.createCollection(named: "Weekend")
        let backup = source.makeBackup()
        let local = try memoryLibrary()
        let preview = try local.previewMerge(backup)
        try local.save(title: film)

        let refreshed = try local.previewMerge(backup)
        #expect(try local.merge(backup, expecting: preview) == .previewChanged(refreshed))
        #expect(local.collections.isEmpty)
        #expect(try local.merge(backup, expecting: refreshed) == .applied)
        #expect(local.collections.map(\.id) == [collection.id])
    }

    @Test
    func queueOnlyPreviewShowsOrderedAdditionsAndKeepsLocalTitlesAndOrder() throws {
        let local = try memoryLibrary()
        let first = try local.save(title: page("movies/15/first"))
        let localOnly = try local.save(title: page("series/17/local-only"))
        let last = try local.save(title: page("movies/18/last"))
        let second = try local.save(title: page("movies/42/second"), name: "Same Film (1987)", details: .init(
            name: nil, releaseYear: 1987, imdbID: nil, runtimeSeconds: 3_600
        ))
        let third = try local.save(title: page("movies/19/third"), name: "Same Film (1987)", details: .init(
            name: nil, releaseYear: 1987, imdbID: nil, runtimeSeconds: 5_400
        ))
        for title in [first, localOnly, last] { try local.addToWatchNext(title) }
        try local.setWatched(true, for: second)
        try local.setFavourite(true, for: third)

        let source = try memoryLibrary()
        for path in ["movies/18/different-slug", "movies/42/second", "movies/15/first", "movies/19/third"] {
            let title = try source.save(title: page(path))
            try source.addToWatchNext(title)
        }
        let backup = source.makeBackup()
        let before = try local.makeBackup().encoded()
        // Leaving the preview without merging must have no side effects.
        _ = try local.previewMerge(backup)
        #expect(try local.makeBackup().encoded() == before)

        let preview = try local.previewMerge(backup)
        let queue = try #require(preview.watchNext)
        #expect(preview.summary.hasChanges)
        #expect(preview.summary.titles == .init())
        #expect(preview.summary.watchNext == .init(added: 2))
        #expect(queue.currentCount == 3)
        #expect(queue.alreadyQueued == 2)
        #expect(queue.appended.map(\.id) == [second.id, third.id])
        #expect(queue.appended.map(\.displayName) == ["Same Film (1987)", "Same Film (1987)"])
        #expect(queue.projectedTitleIDs == [first.id, localOnly.id, last.id, second.id, third.id])
        #expect(try local.merge(backup, expecting: preview) == .applied)
        #expect(local.watchNextTitles.map(\.id) == queue.projectedTitleIDs)
        #expect(local.watchNextKnownFilmRuntimeSeconds == 9_000)
        #expect(second.isWatched && third.isFavourite)
        let repeated = try local.previewMerge(backup)
        #expect(try local.merge(backup, expecting: repeated) == .noChanges)

        try local.removeFromWatchNext(second)
        #expect(try local.merge(backup, expecting: local.previewMerge(backup)) == .applied)
        let reappendedOrder = [first.id, localOnly.id, last.id, third.id, second.id]
        #expect(local.watchNextTitles.map(\.id) == reappendedOrder)
    }

    @Test(arguments: [true, false])
    func identicalCountsStillRequireConfirmationWhenTheQueuePlanChanges(reorder: Bool) throws {
        let local = try memoryLibrary()
        let anchor = try local.save(title: page("series/17/anchor"))
        let first = try local.save(title: page("movies/15/first"))
        let second = try local.save(title: page("movies/16/second"))
        try local.addToWatchNext(anchor)
        try local.addToWatchNext(first)

        let original = local.makeBackup()
        let backup = LibraryBackup(titles: original.titles, collections: [], savedViews: [], watchNextTitleIDs: [first.id, second.id])
        let preview = try local.previewMerge(backup)
        if reorder {
            try local.moveInWatchNext(first, .up)
        } else {
            try local.removeFromWatchNext(first)
            try local.addToWatchNext(second)
        }
        let beforeConfirmation = try local.makeBackup().encoded()
        let refreshed = try local.previewMerge(backup)
        #expect(refreshed.summary == preview.summary)
        #expect(refreshed.watchNext?.projectedTitleIDs != preview.watchNext?.projectedTitleIDs)
        #expect(refreshed.watchNext?.appended.map(\.id) == [reorder ? second.id : first.id])
        #expect(try local.merge(backup, expecting: preview) == .previewChanged(refreshed))
        #expect(try local.makeBackup().encoded() == beforeConfirmation)
        #expect(try local.merge(backup, expecting: refreshed) == .applied)
        #expect(local.watchNextTitles.map(\.id) == refreshed.watchNext?.projectedTitleIDs)
    }

    @Test
    func legacyBackupRestoresOriginalFieldsAndLeavesDestinationQueueInPlace() throws {
        let data = Data(#"""
        {
          "format": "tubi-desk-library", "version": 1,
          "titles": [{
            "id": "movies/15", "url": "https://tubitv.com/movies/15/a-film", "name": "A Film",
            "dateAdded": 1000, "isFavourite": true, "isWatched": true,
            "releaseYear": 1993, "imdbID": "tt1234567", "runtimeSeconds": 5400
          }],
          "collections": [{"id": "00000000-0000-0000-0000-000000000001", "name": "Weekend", "titleIDs": ["movies/15"]}],
          "savedViews": [{
            "id": "00000000-0000-0000-0000-000000000002", "name": "Short picks", "search": "Film", "isPinned": true,
            "options": {"unwatchedOnly": true, "kind": "film", "sort": "shortestFirst", "releaseDecade": 1990,
              "minimumIMDbScore": 6, "maximumRuntimeMinutes": 90, "collectionID": "00000000-0000-0000-0000-000000000001"}
          }]
        }
        """#.utf8)
        let backup = try LibraryBackup.decode(data)
        #expect(backup.watchNextTitleIDs == nil)
        let json = try #require(JSONSerialization.jsonObject(with: backup.encoded()) as? [String: Any])
        #expect(json["version"] as? Int == 1)
        #expect(json["watchNextTitleIDs"] == nil)

        let local = try memoryLibrary()
        let series = try local.save(title: page("series/17/local-series"))
        let episode = try local.save(title: page("tv-shows/18/local-episode"))
        try local.addToWatchNext(series)
        try local.addToWatchNext(episode)
        let preview = try local.previewMerge(backup)
        #expect(preview.watchNext == nil)
        #expect(preview.summary.watchNext == .init())
        #expect(try local.merge(backup, expecting: preview) == .applied)
        #expect(local.watchNextTitles.map(\.id) == [series.id, episode.id])
        #expect(local.viewingDiary.isEmpty)
        let exported = local.makeBackup()
        #expect(exported.titles.first { $0.id == "movies/15" } == backup.titles.first)
        #expect(exported.collections == backup.collections)
        #expect(exported.savedViews == backup.savedViews)
    }

    @Test
    func explicitEmptyV2QueueLeavesExistingQueueUntouchedAndNoOpNeedsNoWrite() throws {
        let source = try memoryLibrary()
        let title = try page("movies/15/a-film")
        try source.save(title: title)
        let data = try source.makeBackup().encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["version"] as? Int == 2)
        #expect(json["watchNextTitleIDs"] as? [String] == [])
        let backup = try LibraryBackup.decode(data)
        #expect(backup.watchNextTitleIDs == [])

        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = configuration(in: folder)
        do {
            let writable = try LibraryStore(configuration: configuration)
            let saved = try writable.save(title: title)
            try writable.addToWatchNext(saved)
        }
        let local = try LibraryStore(configuration: ModelConfiguration(
            url: configuration.url, allowsSave: false, cloudKitDatabase: .none
        ))
        let preview = try local.previewMerge(backup)
        #expect(preview.watchNext?.projectedTitleIDs == [title.id])
        #expect(preview.summary.watchNext == .init())
        #expect(try local.merge(backup, expecting: preview) == .noChanges)
        #expect(local.watchNextTitles.map(\.id) == [title.id])
    }

    @Test
    func rejectsMalformedV2QueuesBeforeMakingAnyChanges() throws {
        let source = try memoryLibrary()
        let exported = try source.save(title: page("movies/15/a-film"))
        try source.addToWatchNext(exported)
        let data = try source.makeBackup().encoded()
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let local = try memoryLibrary()
        let existing = try local.save(title: page("movies/16/another"))
        try local.addToWatchNext(existing)
        let before = try local.makeBackup().encoded()

        let invalidQueues: [Any?] = [nil, NSNull(), exported.id, [15], [exported.id, exported.id], [existing.id], ["movies/15/a-film"]]
        for invalid in invalidQueues {
            var malformed = json
            malformed["watchNextTitleIDs"] = invalid
            let input = try JSONSerialization.data(withJSONObject: malformed)
            #expect(throws: LibraryBackupError.invalidBackup) {
                try local.previewMerge(LibraryBackup.decode(input))
            }
        }
        #expect(try local.makeBackup().encoded() == before)
    }

    @Test
    func failedWriteRollsBackAllChangesAndKeepsOriginalLibrary() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let original = try page("movies/15/a-film")
        let storeConfiguration = configuration(in: folder)
        let before: Data
        do {
            let local = try LibraryStore(configuration: storeConfiguration)
            let film = try local.save(title: original)
            let other = try local.save(title: page("series/17/another-series"))
            try local.addToWatchNext(other)
            let collection = try local.createCollection(named: "Weekend")
            try local.setMembership(true, for: film, in: collection)
            before = try local.makeBackup().encoded()
        }

        let local = try LibraryStore(configuration: ModelConfiguration(
            url: storeConfiguration.url, allowsSave: false, cloudKitDatabase: .none
        ))
        let source = try memoryLibrary()
        let saved = try source.save(title: original)
        try source.setWatched(true, for: saved)
        try source.setFavourite(true, for: saved)
        let added = try source.save(title: page("movies/16/another"))
        try source.addToWatchNext(added)
        try source.addToWatchNext(saved)
        let collection = try source.createCollection(named: "Weekend")
        try source.setMembership(true, for: added, in: collection)
        let view = try source.saveWatchlistView(named: "Weekend", search: "", options: .init(collectionID: collection.id))
        try source.setPinned(true, for: view)

        let backup = source.makeBackup()
        let preview = try local.previewMerge(backup)
        #expect(preview.summary.watchNext == .init(added: 2))
        #expect(throws: (any Error).self) { try local.merge(backup, expecting: preview) }
        #expect(try local.makeBackup().encoded() == before)
        let reopened = try LibraryStore(configuration: storeConfiguration)
        #expect(try reopened.makeBackup().encoded() == before)
    }

    @Test
    func rejectsInvalidUnsupportedAndOversizedBackups() throws {
        #expect(throws: LibraryBackupError.invalidBackup) { try LibraryBackup.decode(Data("{}".utf8)) }
        let unknownVersion = Data(#"{"format":"tubi-desk-library","version":4,"savedViews":[{}]}"#.utf8)
        #expect(throws: LibraryBackupError.unsupportedVersion) { try LibraryBackup.decode(unknownVersion) }
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let oversized = folder.appending(path: "backup.json")
        try Data(count: 16_000_001).write(to: oversized)
        #expect(throws: LibraryBackupError.fileTooLarge) { try LibraryBackup.read(from: oversized) }
    }

    @Test
    func rejectsNonTubiURLsMismatchedIDsAndBrokenReferencesBeforeAnyWrite() throws {
        let source = try memoryLibrary()
        let film = try source.save(title: page("movies/15/a-film"))
        let collection = try source.createCollection(named: "Weekend")
        try source.setMembership(true, for: film, in: collection)
        _ = try source.saveWatchlistView(named: "Weekend", search: "", options: .init(collectionID: collection.id))
        let local = try memoryLibrary()
        let encoded = try source.makeBackup().encoded()
        let text = try #require(String(data: encoded, encoding: .utf8))
        for invalid in [
            text.replacingOccurrences(of: "https://tubitv.com/", with: "https://tubitv.com.example.org/"),
            text.replacingOccurrences(of: "tubitv.com/movies/15/", with: "tubitv.com/movies/16/"),
            text.replacingOccurrences(of: #""movies/15""#, with: #""movies/16""#, options: [], range: text.range(of: #""movies/15""#)),
            text.replacingOccurrences(of: #""collectionID" : "#, with: #""collectionID" : "00000000-0000-0000-0000-000000000000", "other" : "#)
        ] {
            #expect(throws: LibraryBackupError.invalidBackup) { try LibraryBackup.decode(Data(invalid.utf8)) }
        }
        let backup = source.makeBackup()
        let duplicate = LibraryBackup(titles: backup.titles + backup.titles, collections: [], savedViews: [], watchNextTitleIDs: [])
        #expect(throws: LibraryBackupError.invalidBackup) { try local.previewMerge(duplicate) }
        let dangling = LibraryBackup(titles: [], collections: backup.collections, savedViews: [], watchNextTitleIDs: [])
        #expect(throws: LibraryBackupError.invalidBackup) { try local.previewMerge(dangling) }
        #expect(local.titles.isEmpty)
        #expect(local.collections.isEmpty)
        #expect(local.watchlistViews.isEmpty)
    }

    private func page(_ path: String) throws -> TubiSite.TitlePage {
        try #require(TubiSite.titlePage(for: TubiSite.home.appending(path: path)))
    }

    private func memoryLibrary() throws -> LibraryStore {
        try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func configuration(in folder: URL) -> ModelConfiguration {
        ModelConfiguration(url: folder.appending(path: "Library.store"), cloudKitDatabase: .none)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
