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
        try sourceData.write(to: backupFile)
        let backup = try LibraryBackup.read(from: backupFile)
        let configuration = configuration(in: folder)
        do {
            let restored = try LibraryStore(configuration: configuration)
            let preview = try restored.previewMerge(backup)
            #expect(preview.titles == .init(added: 2))
            #expect(preview.collections == .init(added: 2))
            #expect(preview.savedViews == .init(added: 1))
            #expect(restored.titles.isEmpty)
            #expect(restored.collections.isEmpty)
            #expect(restored.watchlistViews.isEmpty)
            #expect(try restored.merge(backup, expecting: preview) == preview)
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(try reopened.makeBackup().encoded() == sourceData)
        #expect(reopened.savedTitle(id: film.id)?.kind == .film)
        #expect(reopened.savedTitle(id: episode.id)?.kind == .episode)
        #expect(reopened.savedTitle(id: film.id)?.collections.map(\.id) == [collection.id])
        #expect(reopened.pinnedWatchlistViews.map(\.id) == [view.id])
        #expect(try !reopened.previewMerge(backup).hasChanges)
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
        let localCollection = try local.createCollection(named: "horror")
        try local.setMembership(true, for: other, in: localCollection)
        let localView = try local.saveWatchlistView(named: "NIGHT", search: "", options: WatchlistOptions())

        let backup = try LibraryBackup.decode(source.makeBackup().encoded())
        let preview = try local.previewMerge(backup)
        #expect(preview.titles == .init(added: 1, updated: 1))
        #expect(preview.collections == .init(updated: 1))
        #expect(preview.savedViews == .init(added: 1))
        #expect(try local.merge(backup, expecting: preview) == preview)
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
        #expect(try !local.previewMerge(backup).hasChanges)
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
        let summary = try local.previewMerge(backup)
        #expect(summary.savedViews == .init(updated: 1))
        #expect(summary.collections == .init())
        _ = try local.merge(backup, expecting: summary)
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

        let refreshed = try local.merge(backup, expecting: preview)
        #expect(refreshed != preview)
        #expect(local.collections.isEmpty)
        _ = try local.merge(backup, expecting: refreshed)
        #expect(local.collections.map(\.id) == [collection.id])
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
        let collection = try source.createCollection(named: "Weekend")
        try source.setMembership(true, for: added, in: collection)
        let view = try source.saveWatchlistView(named: "Weekend", search: "", options: .init(collectionID: collection.id))
        try source.setPinned(true, for: view)

        let backup = source.makeBackup()
        let preview = try local.previewMerge(backup)
        #expect(throws: (any Error).self) { try local.merge(backup, expecting: preview) }
        #expect(try local.makeBackup().encoded() == before)
        let reopened = try LibraryStore(configuration: storeConfiguration)
        #expect(try reopened.makeBackup().encoded() == before)
    }

    @Test
    func rejectsInvalidUnsupportedAndOversizedBackups() throws {
        #expect(throws: LibraryBackupError.invalidBackup) { try LibraryBackup.decode(Data("{}".utf8)) }
        let unknownVersion = Data(#"{"format":"tubi-desk-library","version":2,"savedViews":[{}]}"#.utf8)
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
        let duplicate = LibraryBackup(titles: backup.titles + backup.titles, collections: [], savedViews: [])
        #expect(throws: LibraryBackupError.invalidBackup) { try local.previewMerge(duplicate) }
        let dangling = LibraryBackup(titles: [], collections: backup.collections, savedViews: [])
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
