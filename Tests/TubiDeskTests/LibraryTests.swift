import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct LibraryTests {
    @Test
    func watchNextKeepsUniqueTitlesInQueueOrder() throws {
        let store = try makeStore()
        let first = try store.save(title: film())
        let second = try store.save(title: film(path: "movies/763654/the-general"))
        let third = try store.save(title: film(path: "movies/585218/mama"))

        try store.addToWatchNext(first)
        try store.addToWatchNext(second)
        try store.addToWatchNext(third)
        try store.addToWatchNext(first)
        try store.moveInWatchNext(first, .up)
        try store.moveInWatchNext(third, .down)
        #expect(store.watchNextTitles.map(\.id) == [first.id, second.id, third.id])

        try store.moveInWatchNext(second, .up)
        #expect(store.watchNextTitles.first?.url == second.url)
        try store.moveInWatchNext(first, .down)
        #expect(store.watchNextTitles.map(\.id) == [second.id, third.id, first.id])

        try store.removeFromWatchNext(third)
        #expect(store.savedTitle(id: third.id) === third)
        try store.addToWatchNext(third)
        #expect(store.watchNextTitles.map(\.id) == [second.id, first.id, third.id])
    }

    @Test
    func watchNextFromTitlePageSavesAndAppendsUniqueTitlesAcrossReopenings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let first = try film(path: "movies/585218/mama")
        let unsaved = try film()
        let renamedSlug = try film(path: "movies/675222/night-of-the-living-dead-restored")
        let alreadySaved = try film(path: "movies/763654/the-general")
        let expectedOrder = [first.id, unsaved.id, alreadySaved.id]

        do {
            let store = try LibraryStore(configuration: configuration)
            try store.addToWatchNext(store.save(title: first))
            let saved = try store.save(title: alreadySaved, name: "My saved film")
            try store.setFavourite(true, for: saved)

            let queued = try store.saveAndAddToWatchNext(
                title: unsaved,
                name: "  Night of the Living Dead  ",
                details: .init(name: nil, releaseYear: 1968, imdbID: "tt0063350", runtimeSeconds: 5_760)
            )
            #expect(store.savedTitle(id: unsaved.id) === queued)
            #expect(queued.isInWatchNext)
            #expect(queued.name == "Night of the Living Dead")

            let queuedSaved = try store.saveAndAddToWatchNext(title: alreadySaved, name: "Title page name")
            #expect(queuedSaved === saved)
            #expect(saved.isInWatchNext)
            #expect(saved.name == "My saved film")
            #expect(saved.isFavourite)

            let repeated = try store.saveAndAddToWatchNext(title: renamedSlug)
            #expect(repeated === queued)
            try store.saveAndAddToWatchNext(title: alreadySaved)
            #expect(store.titles.count == expectedOrder.count)
            #expect(store.watchNextTitles.map(\.id) == expectedOrder)
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.watchNextTitles.map(\.id) == expectedOrder)
        #expect(reopened.titles.count == expectedOrder.count)
        #expect(reopened.watchNextKnownFilmRuntimeSeconds == 5_760)
        let title = try #require(reopened.savedTitle(id: unsaved.id))
        #expect(title.releaseYear == 1968)
        #expect(title.imdbID == "tt0063350")
        #expect(reopened.savedTitle(id: alreadySaved.id)?.isFavourite == true)
    }

    @Test
    func watchNextTotalsOnlyKnownQueuedFilmRuntimes() throws {
        let store = try makeStore()
        let unknownPage = try film(path: "movies/585218/mama")
        let unknown = try store.save(title: unknownPage)
        let episode = try store.save(
            title: film(path: "tv-shows/380852/s01-e01-yesterday-s-jam"),
            details: TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 1_800)
        )
        let unqueued = try store.save(
            title: film(path: "movies/100048003/black-friday"),
            details: TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 5_040)
        )
        let known = try store.save(
            title: film(),
            details: TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 3_601)
        )

        try store.addToWatchNext(unknown)
        try store.addToWatchNext(episode)
        #expect(store.watchNextKnownFilmRuntimeSeconds == nil)

        try store.addToWatchNext(known)
        #expect(store.watchNextKnownFilmRuntimeSeconds == 3_601)
        try store.updateDetails(
            TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 61), for: unknownPage
        )
        #expect(store.watchNextKnownFilmRuntimeSeconds == 3_662)
        #expect(!unqueued.isInWatchNext)
    }

    @Test
    func watchNextOrderAndWatchlistRemovalPersistWhenTheStoreReopens() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let first = try film()
        let second = try film(path: "movies/763654/the-general")

        do {
            let store = try LibraryStore(configuration: configuration)
            let savedFirst = try store.save(title: first)
            let savedSecond = try store.save(title: second)
            try store.addToWatchNext(savedFirst)
            try store.addToWatchNext(savedSecond)
            try store.moveInWatchNext(savedSecond, .up)
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            #expect(store.watchNextTitles.map(\.id) == [second.id, first.id])
            try store.remove(try #require(store.savedTitle(id: second.id)))
            #expect(store.watchNextTitles.map(\.id) == [first.id])
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.watchNextTitles.map(\.id) == [first.id])
        #expect(reopened.savedTitle(id: second.id) == nil)
        let savedAgain = try reopened.save(title: second)
        #expect(!savedAgain.isInWatchNext)
    }

    @Test(arguments: [false, true])
    func watchNextCompletionAndUndoPersistWithLibraryMemberships(previouslyWatched: Bool) throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let first = try film()
        let completed = try film(path: "movies/763654/the-general")
        let last = try film(path: "movies/585218/mama")
        let originalQueue = [first.id, completed.id, last.id]
        let remainingQueue = [first.id, last.id]

        func checkLibrary(
            _ store: LibraryStore, watched: Bool, queue: [String], runtime: Int
        ) throws {
            let title = try #require(store.savedTitle(id: completed.id))
            #expect(title.isWatched == watched)
            #expect(title.isFavourite)
            #expect(store.titles.count == originalQueue.count)
            #expect(title.collections.map(\.name).sorted() == ["Comedy", "Silent films"])
            #expect(store.collections.allSatisfy { $0.titles.map(\.id) == [completed.id] })
            #expect(store.watchNextTitles.map(\.id) == queue)
            #expect(store.watchNextKnownFilmRuntimeSeconds == runtime)
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            let savedFirst = try store.save(
                title: first, details: TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 3_600)
            )
            let savedCompleted = try store.save(
                title: completed, details: TubiTitleDetails(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 5_400)
            )
            let savedLast = try store.save(title: last)
            try store.setWatched(previouslyWatched, for: savedCompleted)
            try store.setFavourite(true, for: savedCompleted)
            for name in ["Comedy", "Silent films"] {
                let collection = try store.createCollection(named: name)
                try store.setMembership(true, for: savedCompleted, in: collection)
            }
            for title in [savedFirst, savedCompleted, savedLast] {
                try store.addToWatchNext(title)
            }

            try store.markWatchedAndRemoveFromWatchNext(savedCompleted)
            #expect(store.lastCompletedWatchNextTitle === savedCompleted)
            try checkLibrary(store, watched: true, queue: remainingQueue, runtime: 3_600)

            let reopenedAfterCompletion = try LibraryStore(configuration: configuration)
            try checkLibrary(reopenedAfterCompletion, watched: true, queue: remainingQueue, runtime: 3_600)
            #expect(reopenedAfterCompletion.lastCompletedWatchNextTitle == nil)

            try store.undoWatchNextCompletion()
            #expect(store.lastCompletedWatchNextTitle == nil)
            try checkLibrary(store, watched: previouslyWatched, queue: originalQueue, runtime: 9_000)
        }

        let reopenedAfterUndo = try LibraryStore(configuration: configuration)
        try checkLibrary(reopenedAfterUndo, watched: previouslyWatched, queue: originalQueue, runtime: 9_000)
    }

    @Test
    func watchNextUndoPreservesOtherQueueEditsAndClearsAfterRequeue() throws {
        let store = try makeStore()
        let first = try store.save(title: film())
        let completed = try store.save(title: film(path: "movies/763654/the-general"))
        let last = try store.save(title: film(path: "movies/585218/mama"))
        for title in [first, completed, last] {
            try store.addToWatchNext(title)
        }

        try store.markWatchedAndRemoveFromWatchNext(completed)
        try store.moveInWatchNext(last, .up)
        try store.undoWatchNextCompletion()
        let reorderedQueue = [last.id, completed.id, first.id]
        #expect(store.watchNextTitles.map(\.id) == reorderedQueue)
        #expect(!completed.isWatched)

        try store.markWatchedAndRemoveFromWatchNext(completed)
        try store.addToWatchNext(completed)
        try store.undoWatchNextCompletion()
        let requeued = [last.id, first.id, completed.id]
        #expect(store.watchNextTitles.map(\.id) == requeued)
        #expect(completed.isWatched)
        #expect(store.lastCompletedWatchNextTitle == nil)
    }

    @Test
    func failedWatchNextWritesRollBackTheQueue() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storeURL = folder.appending(component: "Library.store")
        let first = try film()
        let second = try film(path: "movies/763654/the-general")
        let third = try film(path: "movies/585218/mama")
        let unsaved = try film(path: "movies/100048003/black-friday")

        do {
            let store = try LibraryStore(configuration: ModelConfiguration(url: storeURL, cloudKitDatabase: .none))
            try store.addToWatchNext(store.save(title: first))
            try store.addToWatchNext(store.save(title: second))
            try store.save(title: third)
        }

        let readOnly = try LibraryStore(configuration: ModelConfiguration(url: storeURL, allowsSave: false, cloudKitDatabase: .none))
        let queued = try #require(readOnly.savedTitle(id: first.id))
        let unqueued = try #require(readOnly.savedTitle(id: third.id))
        #expect(throws: (any Error).self) { try readOnly.moveInWatchNext(queued, .down) }
        #expect(readOnly.watchNextTitles.map(\.id) == [first.id, second.id])
        #expect(throws: (any Error).self) { try readOnly.removeFromWatchNext(queued) }
        #expect(readOnly.watchNextTitles.map(\.id) == [first.id, second.id])
        #expect(throws: (any Error).self) { try readOnly.markWatchedAndRemoveFromWatchNext(queued) }
        #expect(readOnly.watchNextTitles.map(\.id) == [first.id, second.id])
        #expect(!queued.isWatched)
        #expect(readOnly.viewingDiary.isEmpty)
        #expect(readOnly.lastCompletedWatchNextTitle == nil)
        #expect(throws: (any Error).self) { try readOnly.addToWatchNext(unqueued) }
        #expect(readOnly.watchNextTitles.map(\.id) == [first.id, second.id])
        #expect(throws: (any Error).self) { try readOnly.saveAndAddToWatchNext(title: unsaved) }
        #expect(readOnly.savedTitle(id: unsaved.id) == nil)
        #expect(readOnly.watchNextTitles.map(\.id) == [first.id, second.id])
    }

    @Test
    func savingTheSameTitleKeepsOneWatchlistEntry() throws {
        let store = try makeStore()
        let title = try film()
        let renamedSlug = try film(path: "movies/675222/night-of-the-living-dead-restored")
        let saved = try store.save(title: title, name: "  Night of the Living Dead  ")
        try store.setFavourite(true, for: saved)
        let duplicate = try store.save(title: renamedSlug, name: "Different page title")

        #expect(store.titles.count == 1)
        #expect(store.savedTitle(id: title.id) === saved)
        #expect(duplicate === saved)
        #expect(saved.name == "Night of the Living Dead")
        #expect(saved.url == title.url)
        #expect(saved.kind == .film)
        #expect(saved.isFavourite)

        try store.setFavourite(false, for: saved)
        #expect(!saved.isFavourite)
        #expect(store.titles.count == 1)
    }

    @Test
    func collectionNamesTrimSpacesAndRejectDuplicates() throws {
        let store = try makeStore()
        let collection = try store.createCollection(named: "  Folk horror ")
        let other = try store.createCollection(named: "Gothic")

        #expect(collection.name == "Folk horror")
        #expect(throws: LibraryError.emptyCollectionName) {
            try store.createCollection(named: "\n   ")
        }
        #expect(throws: LibraryError.duplicateCollectionName) {
            try store.createCollection(named: "FOLK HORROR")
        }
        #expect(throws: LibraryError.duplicateCollectionName) {
            try store.rename(other, to: " folk horror ")
        }
        #expect(other.name == "Gothic")

        try store.rename(collection, to: "  Folk Horror ")
        #expect(collection.name == "Folk Horror")
        try store.rename(other, to: "Creature features")
        #expect(store.collections.map(\.name) == ["Creature features", "Folk Horror"])
    }

    @Test
    func removingACollectionAndRemovingATitleKeepUnrelatedRecords() throws {
        let store = try makeStore()
        let saved = try store.save(title: film())
        let classic = try store.createCollection(named: "Classic horror")
        let midnight = try store.createCollection(named: "Midnight films")
        let other = try store.save(title: film(path: "movies/763654/the-general"), name: "The General")

        try store.setMembership(true, for: saved, in: classic)
        try store.setMembership(true, for: saved, in: classic)
        try store.setMembership(true, for: saved, in: midnight)
        try store.setMembership(true, for: other, in: midnight)
        #expect(classic.titles.count == 1)
        #expect(Set(saved.collections.map(\.id)) == [classic.id, midnight.id])

        try store.setMembership(false, for: saved, in: classic)
        try store.setMembership(false, for: saved, in: classic)
        #expect(classic.titles.isEmpty)
        #expect(saved.collections.map(\.id) == [midnight.id])

        try store.setMembership(true, for: saved, in: classic)
        try store.delete(classic)
        #expect(store.titles.count == 2)
        #expect(saved.collections.map(\.id) == [midnight.id])
        #expect(throws: LibraryError.missingCollection) {
            try store.setMembership(true, for: saved, in: classic)
        }

        try store.remove(saved)
        #expect(store.titles.map(\.id) == [other.id])
        #expect(midnight.titles.map(\.id) == [other.id])
        #expect(throws: LibraryError.missingTitle) {
            try store.setFavourite(true, for: saved)
        }
    }

    @Test
    func reopeningTheStoreRestoresWatchlistFavouritesAndCollections() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration(url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let title = try film()
        let collectionID: UUID

        do {
            let store = try LibraryStore(configuration: configuration)
            let saved = try store.save(title: title, name: "  ")
            try store.setFavourite(true, for: saved)
            let collection = try store.createCollection(named: "Horror")
            collectionID = collection.id
            try store.setMembership(true, for: saved, in: collection)
        }

        let reopened = try LibraryStore(configuration: configuration)
        let saved = try #require(reopened.savedTitle(id: title.id))
        let collection = try #require(reopened.collections.first)
        #expect(saved.name == title.defaultName)
        #expect(saved.url == title.url)
        #expect(saved.isFavourite)
        #expect(collection.id == collectionID)
        #expect(collection.titles.map(\.id) == [saved.id])
        #expect(saved.collections.map(\.id) == [collectionID])
    }

    @Test
    func failedWritesRestorePreviouslySavedValuesAndMemberships() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storeURL = folder.appending(component: "Library.store")
        let title = try film()

        do {
            let writable = try LibraryStore(configuration: ModelConfiguration(url: storeURL, cloudKitDatabase: .none))
            let saved = try writable.save(title: title)
            let collection = try writable.createCollection(named: "Horror")
            try writable.setMembership(true, for: saved, in: collection)
            try writable.saveWatchlistView(
                named: "Horror", search: "", options: WatchlistOptions(collectionID: collection.id)
            )
        }

        let readOnly = try LibraryStore(configuration: ModelConfiguration(
            url: storeURL,
            allowsSave: false,
            cloudKitDatabase: .none
        ))
        let saved = try #require(readOnly.savedTitle(id: title.id))
        let collection = try #require(readOnly.collections.first)

        #expect(throws: (any Error).self) { try readOnly.setFavourite(true, for: saved) }
        #expect(!saved.isFavourite)
        #expect(throws: (any Error).self) { try readOnly.setWatched(true, for: saved) }
        #expect(!saved.isWatched)
        #expect(throws: (any Error).self) { try readOnly.delete(collection) }
        #expect(readOnly.collections.map(\.id) == [collection.id])
        #expect(saved.collections.map(\.id) == [collection.id])
        #expect(collection.titles.map(\.id) == [saved.id])
        #expect(readOnly.watchlistViews.first?.options.collectionID == collection.id)
        #expect(throws: (any Error).self) {
            try readOnly.saveWatchlistView(named: "Unwatched Films", search: "", options: WatchlistOptions())
        }
        #expect(readOnly.watchlistViews.map(\.name) == ["Horror"])

        let view = try #require(readOnly.watchlistViews.first)
        #expect(throws: (any Error).self) { try readOnly.rename(view, to: "Renamed") }
        #expect(view.name == "Horror")
        let options = WatchlistOptions(unwatchedOnly: true, kind: .film, sort: .releaseYear)
        #expect(throws: (any Error).self) {
            try readOnly.update(view, search: "night", options: options)
        }
        #expect(view.search.isEmpty)
        #expect(view.options == WatchlistOptions(collectionID: collection.id))
        #expect(throws: (any Error).self) { try readOnly.setPinned(true, for: view) }
        #expect(!view.isPinned)
        #expect(readOnly.pinnedWatchlistViews.isEmpty)
        #expect(throws: (any Error).self) { try readOnly.delete(view) }
        #expect(readOnly.watchlistViews.map(\.id) == [view.id])
        #expect(view.name == "Horror")
    }

    @Test
    func olderLibraryKeepsItsTitlesAndCollectionsWhenWatchedStatusIsAdded() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let page = try film()
        let dateAdded = Date(timeIntervalSince1970: 1_725_000_000)
        let collectionID = UUID()

        do {
            let schema = Schema([PreWatchedLibrary.SavedTitle.self, PreWatchedLibrary.TitleCollection.self])
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            let title = PreWatchedLibrary.SavedTitle(page, dateAdded: dateAdded)
            let collection = PreWatchedLibrary.TitleCollection(id: collectionID, name: "Classic horror")
            context.insert(title)
            context.insert(collection)
            collection.titles.append(title)
            try context.save()
        }

        do {
            let upgraded = try LibraryStore(configuration: configuration)
            let title = try #require(upgraded.savedTitle(id: page.id))
            let collection = try #require(upgraded.collections.first)
            #expect(upgraded.watchlistViews.isEmpty)
            #expect(!title.isWatched)
            #expect(title.name == page.defaultName)
            #expect(title.url == page.url)
            #expect(title.kind == .film)
            #expect(title.dateAdded == dateAdded)
            #expect(title.releaseYear == 1968)
            #expect(title.imdbID == "tt0063350")
            #expect(title.isFavourite)
            #expect(collection.id == collectionID)
            #expect(collection.name == "Classic horror")
            #expect(collection.titles.map(\.id) == [title.id])
            #expect(title.collections.map(\.id) == [collectionID])

            try upgraded.setWatched(true, for: title)
            try upgraded.setWatched(true, for: title)
            #expect(try upgraded.save(title: page).isWatched)
            try upgraded.saveWatchlistView(named: "Films", search: "", options: WatchlistOptions(kind: .film))
        }

        do {
            let reopened = try LibraryStore(configuration: configuration)
            let title = try #require(reopened.savedTitle(id: page.id))
            #expect(title.isWatched)
            try reopened.setWatched(false, for: title)
            #expect(title.collections.map(\.id) == [collectionID])
        }
        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.savedTitle(id: page.id)?.isWatched == false)
        #expect(reopened.collections.first?.titles.map(\.id) == [page.id])
        #expect(reopened.watchlistViews.first?.name == "Films")
        #expect(reopened.watchlistViews.first?.options.kind == .film)
    }

    @Test
    func savedViewsFromBeforeDecadeAndScoreFiltersKeepTheirSettings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let id = UUID()

        do {
            let schema = Schema([SavedTitle.self, TitleCollection.self, PreFilterWatchlist.SavedWatchlistView.self])
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(PreFilterWatchlist.SavedWatchlistView(id: id))
            try context.save()
        }

        let upgraded = try LibraryStore(configuration: configuration)
        let view = try #require(upgraded.pinnedWatchlistViews.first)
        #expect(view.id == id)
        #expect(view.name == "Unwatched Films")
        #expect(view.search == "night")
        #expect(view.options == WatchlistOptions(unwatchedOnly: true, kind: .film, sort: .imdbScore))
    }

    @Test
    func releasedLibraryKeepsTitlesCollectionsAndPinnedViewsWhenRuntimeIsAdded() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let page = try film()
        let viewID = UUID()

        do {
            let schema = Schema([PreRuntimeLibrary.SavedTitle.self, PreRuntimeLibrary.TitleCollection.self,
                                 PreRuntimeLibrary.SavedWatchlistView.self])
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            let title = PreRuntimeLibrary.SavedTitle(page)
            let collection = PreRuntimeLibrary.TitleCollection(name: "Film night")
            context.insert(title)
            context.insert(collection)
            collection.titles.append(title)
            context.insert(PreRuntimeLibrary.SavedWatchlistView(id: viewID))
            try context.save()
        }

        let upgraded = try LibraryStore(configuration: configuration)
        let title = try #require(upgraded.savedTitle(id: page.id))
        #expect(title.releaseYear == 1968)
        #expect(title.isFavourite && title.isWatched)
        #expect(title.runtimeSeconds == nil)
        #expect(upgraded.collections.first?.titles.map(\.id) == [title.id])
        let view = try #require(upgraded.pinnedWatchlistViews.first)
        #expect(view.id == viewID)
        #expect(view.name == "Classic horror")
        #expect(view.search == "night")
        #expect(view.options == WatchlistOptions(kind: .film, sort: .imdbScore, releaseDecade: 1960, minimumIMDbScore: 7))
    }

    @Test
    func savedViewsFromVersion170KeepTheirFiltersAndDefaultToAllTitles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let id = UUID()

        do {
            let schema = Schema([SavedTitle.self, TitleCollection.self, PreCollectionWatchlist.SavedWatchlistView.self])
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(PreCollectionWatchlist.SavedWatchlistView(id: id))
            try context.save()
        }

        let upgraded = try LibraryStore(configuration: configuration)
        let view = try #require(upgraded.pinnedWatchlistViews.first)
        #expect(view.id == id)
        #expect(view.name == "Short films")
        #expect(view.search == "night")
        #expect(view.options == WatchlistOptions(
            unwatchedOnly: true, kind: .film, sort: .imdbScore, releaseDecade: 1990,
            minimumIMDbScore: 7, maximumRuntimeMinutes: 90
        ))
        #expect(view.options.collectionID == nil)
    }

    @Test
    func savedWatchlistViewsRestoreTheirNamesAndApplySearchFiltersAndSortOrder() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let newer = try film(path: "movies/1000/newer-night")
        let older = try film(path: "movies/1001/older-night")
        let savedID: UUID

        do {
            let store = try LibraryStore(configuration: configuration)
            _ = try store.save(title: newer, name: "Newer Night", details: .init(name: nil, releaseYear: 2018, imdbID: nil))
            _ = try store.save(title: older, name: "Older Night", details: .init(name: nil, releaseYear: 1968, imdbID: nil))
            let watched = try store.save(title: film(), name: "Watched Night")
            _ = try store.save(title: film(path: "tv-shows/380852/s01-e01-yesterday-s-jam"), name: "Night Shift")
            _ = try store.save(title: film(path: "movies/585218/mama"), name: "Mama")
            try store.setWatched(true, for: watched)

            let options = WatchlistOptions(unwatchedOnly: true, kind: .film, sort: .releaseYear)
            savedID = try store.saveWatchlistView(named: " Unwatched Films ", search: "night", options: options).id
            try store.saveWatchlistView(named: "All Titles", search: "", options: WatchlistOptions(sort: .tmdbScore))
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.watchlistViews.map(\.name) == ["All Titles", "Unwatched Films"])
        let allTitles = try #require(reopened.watchlistViews.first)
        #expect(allTitles.search.isEmpty)
        #expect(!allTitles.options.unwatchedOnly)
        #expect(allTitles.options.kind == nil)
        #expect(allTitles.options.sort == .tmdbScore)

        let view = try #require(reopened.watchlistViews.first { $0.id == savedID })
        #expect(view.search == "night")
        #expect(view.options.unwatchedOnly)
        #expect(view.options.kind == .film)
        #expect(view.options.sort == .releaseYear)
        let matches = view.options.matchingMetadata(reopened.titles, search: view.search)
        #expect(view.options.ordered(matches).map(\.id) == [newer.id, older.id])
    }

    @Test
    func savedWatchlistViewNamesRejectBlanksAndCaseInsensitiveDuplicates() throws {
        let store = try makeStore()
        let options = WatchlistOptions(kind: .film)
        let view = try store.saveWatchlistView(named: " Unwatched Films ", search: "night", options: options)
        let other = try store.saveWatchlistView(named: "All Titles", search: "", options: WatchlistOptions())

        #expect(throws: LibraryError.emptyWatchlistViewName) {
            try store.saveWatchlistView(named: " \n ", search: "", options: WatchlistOptions())
        }
        #expect(throws: LibraryError.duplicateWatchlistViewName) {
            try store.saveWatchlistView(named: "unwatched films", search: "", options: WatchlistOptions())
        }
        #expect(throws: LibraryError.emptyWatchlistViewName) { try store.rename(view, to: "  \n ") }
        #expect(throws: LibraryError.duplicateWatchlistViewName) { try store.rename(other, to: " unwatched films ") }
        #expect(store.watchlistViews.map(\.name) == ["All Titles", "Unwatched Films"])

        try store.rename(view, to: " Unwatched films ")
        #expect(view.name == "Unwatched films")
        #expect(view.search == "night")
        #expect(view.options.kind == .film)
    }

    @Test
    func savedWatchlistViewPinsEditsAndDeletionPersistAcrossReopenings() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let page = try film()
        let originalOptions = WatchlistOptions(kind: .film, releaseDecade: 1990, minimumIMDbScore: 7, maximumRuntimeMinutes: 90)
        let updatedOptions = WatchlistOptions(unwatchedOnly: true, kind: .episode, sort: .releaseYear, releaseDecade: 2000)
        let editedID: UUID
        let otherID: UUID

        do {
            let store = try LibraryStore(configuration: configuration)
            let saved = try store.save(title: page)
            try store.setFavourite(true, for: saved)
            try store.setWatched(true, for: saved)
            let collection = try store.createCollection(named: "Night films")
            try store.setMembership(true, for: saved, in: collection)
            let view = try store.saveWatchlistView(named: "Night films", search: "night", options: originalOptions)
            editedID = view.id
            let other = try store.saveWatchlistView(named: "Everything", search: "", options: WatchlistOptions())
            otherID = other.id
            #expect(store.pinnedWatchlistViews.isEmpty)
            try store.setPinned(true, for: view)
            try store.setPinned(true, for: other)
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            #expect(store.pinnedWatchlistViews.map(\.id) == [otherID, editedID])
            let view = try #require(store.pinnedWatchlistViews.first { $0.id == editedID })
            let other = try #require(store.pinnedWatchlistViews.first { $0.id == otherID })
            try store.rename(view, to: " After dark ")
            #expect(store.pinnedWatchlistViews.map(\.name) == ["After dark", "Everything"])
            try store.setPinned(false, for: other)
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            #expect(store.watchlistViews.map(\.name) == ["After dark", "Everything"])
            #expect(store.pinnedWatchlistViews.map(\.id) == [editedID])
            let view = try #require(store.pinnedWatchlistViews.first)
            #expect(view.search == "night")
            #expect(view.options == originalOptions)
            try store.update(view, search: "pilot", options: updatedOptions)
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            let view = try #require(store.watchlistViews.first { $0.id == editedID })
            #expect(view.name == "After dark")
            #expect(view.search == "pilot")
            #expect(view.options == updatedOptions)
            #expect(view.isPinned)
            try store.delete(view)
            #expect(store.pinnedWatchlistViews.isEmpty)
            #expect(throws: LibraryError.missingWatchlistView) { try store.rename(view, to: "Stale") }
            #expect(throws: LibraryError.missingWatchlistView) {
                try store.update(view, search: "", options: originalOptions)
            }
            #expect(throws: LibraryError.missingWatchlistView) { try store.delete(view) }
            #expect(throws: LibraryError.missingWatchlistView) { try store.setPinned(true, for: view) }
        }

        let reopened = try LibraryStore(configuration: configuration)
        #expect(reopened.watchlistViews.map(\.id) == [otherID])
        #expect(reopened.pinnedWatchlistViews.isEmpty)
        let other = try #require(reopened.watchlistViews.first)
        #expect(other.name == "Everything")
        #expect(other.search.isEmpty)
        #expect(other.options == WatchlistOptions())
        let saved = try #require(reopened.savedTitle(id: page.id))
        #expect(saved.isFavourite)
        #expect(saved.isWatched)
        #expect(reopened.collections.first?.titles.map(\.id) == [page.id])
    }

    @Test
    func savedViewCollectionSurvivesRenameAndClearsOnDeletionAcrossReopenings() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let page = try film()
        let unscopedOptions = WatchlistOptions(unwatchedOnly: true, kind: .film, sort: .releaseYear)
        let collectionID: UUID
        let viewID: UUID

        do {
            let store = try LibraryStore(configuration: configuration)
            let title = try store.save(title: page, name: "Night Film")
            let collection = try store.createCollection(named: "Horror")
            collectionID = collection.id
            let other = try store.createCollection(named: "Other")
            try store.setMembership(true, for: title, in: collection)
            try store.setMembership(true, for: title, in: other)
            let view = try store.saveWatchlistView(named: "Film night", search: "night", options: unscopedOptions)
            var scopedOptions = unscopedOptions
            scopedOptions.collectionID = collectionID
            try store.update(view, search: "night", options: scopedOptions)
            try store.setPinned(true, for: view)
            viewID = view.id
            try store.saveWatchlistView(named: "Other Films", search: "", options: WatchlistOptions(collectionID: other.id))
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            let view = try #require(store.pinnedWatchlistViews.first)
            let collection = try #require(store.collections.first { $0.id == collectionID })
            #expect(view.id == viewID)
            #expect(view.options.collectionID == collectionID)
            #expect(view.options.matchingMetadata(store.titles, search: view.search).map(\.id) == [page.id])
            try store.rename(collection, to: "Horror films")
        }

        do {
            let store = try LibraryStore(configuration: configuration)
            let view = try #require(store.pinnedWatchlistViews.first)
            let collection = try #require(store.collections.first { $0.id == collectionID })
            #expect(collection.name == "Horror films")
            #expect(view.options.collectionID == collectionID)
            let activeOptions = view.options
            try store.delete(collection)
            #expect(view.options == unscopedOptions)
            #expect(store.availableWatchlistOptions(activeOptions) == unscopedOptions)
        }

        let store = try LibraryStore(configuration: configuration)
        let view = try #require(store.pinnedWatchlistViews.first)
        let other = try #require(store.collections.first)
        #expect(view.id == viewID)
        #expect(view.name == "Film night")
        #expect(view.search == "night")
        #expect(view.options == unscopedOptions)
        #expect(view.options.matchingMetadata(store.titles, search: view.search).map(\.id) == [page.id])
        #expect(other.name == "Other")
        #expect(other.titles.map(\.id) == [page.id])
        #expect(store.watchlistViews.first { $0.name == "Other Films" }?.options.collectionID == other.id)
    }

    @Test
    func watchlistFiltersCombineWatchedStatusAndTitleType() throws {
        let store = try makeStore()
        let watched = try store.save(title: film())
        let unwatched = try store.save(title: film(path: "movies/763654/the-general"))
        let episode = try store.save(title: film(path: "tv-shows/380852/s01-e01-yesterday-s-jam"))
        try store.setWatched(true, for: watched)
        var options = WatchlistOptions(unwatchedOnly: true, kind: .film)

        #expect(store.titles.filter(options.includes).map(\.id) == [unwatched.id])
        options.kind = .episode
        #expect(store.titles.filter(options.includes).map(\.id) == [episode.id])
        options.kind = nil
        #expect(store.titles.filter(options.includes).map(\.id) == [episode.id, unwatched.id])
        options.unwatchedOnly = false
        #expect(store.titles.filter(options.includes).map(\.id) == store.titles.map(\.id))
    }

    @Test
    func pickForMeReturnsNothingForEmptyResults() {
        #expect(WatchlistOptions.pick(from: []) == nil)
        #expect(WatchlistOptions.pick(from: [], excluding: "movies/675222") == nil)
    }

    @Test
    func pickForMeCanChooseTheOnlyMatchingTitle() throws {
        let store = try makeStore()
        let title = try store.save(title: film(), details: .init(name: nil, releaseYear: 1968, imdbID: nil))
        let matches = WatchlistOptions().matchingMetadata(store.titles, search: "1968")

        #expect(WatchlistOptions.pick(from: matches)?.id == title.id)
        #expect(WatchlistOptions.pick(from: matches, excluding: title.id)?.id == title.id)
    }

    @Test
    func pickForMeUsesAllWatchlistFiltersAndAvoidsAnImmediateRepeat() throws {
        let store = try makeStore()
        let first = try store.save(title: film(), name: "Night of the Living Dead")
        let second = try store.save(title: film(path: "movies/1000/night-moves"), name: "Night Moves")
        let watched = try store.save(title: film(path: "movies/1001/night-at-the-museum"), name: "Night at the Museum")
        _ = try store.save(title: film(path: "movies/585218/mama"), name: "Mama")
        _ = try store.save(title: film(path: "tv-shows/380852/s01-e01-yesterday-s-jam"), name: "Night Shift")
        try store.setWatched(true, for: watched)
        let options = WatchlistOptions(unwatchedOnly: true, kind: .film)
        let matches = options.matchingMetadata(store.titles, search: " night ")

        #expect(Set(matches.map(\.id)) == [first.id, second.id])
        let pick = try #require(WatchlistOptions.pick(from: matches))
        let next = try #require(WatchlistOptions.pick(from: matches, excluding: pick.id))
        #expect(Set([pick.id, next.id]) == [first.id, second.id])
        #expect(WatchlistOptions.pick(from: options.matchingMetadata(store.titles, search: "Mama (2013)")) == nil)
    }

    @Test
    func releaseDecadesUseKnownYearsAndKeepASelectedDecadeInThePicker() throws {
        let store = try makeStore()
        let years: [Int?] = [1989, 1990, 1999, 2000, nil]
        let titles = try years.enumerated().map { index, year in
            try store.save(
                title: film(path: "movies/\(1000 + index)/film"),
                details: .init(name: nil, releaseYear: year, imdbID: nil)
            )
        }
        var options = WatchlistOptions(releaseDecade: 1990)

        #expect(options.availableDecades(in: titles) == [2000, 1990, 1980])
        #expect(options.matchingMetadata(titles, search: "").map(\.releaseYear) == [1990, 1999])
        options.releaseDecade = 1970
        #expect(options.availableDecades(in: titles) == [2000, 1990, 1980, 1970])
        #expect(options.matchingMetadata(titles, search: "").isEmpty)
        options.releaseDecade = nil
        #expect(options.matchingMetadata(titles, search: "").map(\.releaseYear) == years)
    }

    @Test
    func pickForMeAndPickAgainUseTheDecadeAndIMDbThreshold() throws {
        let store = try makeStore()
        let years = [1990, 1999, 1995, 1996, 1997, 2000]
        let titles = try years.enumerated().map { index, year in
            try store.save(
                title: film(path: "movies/\(1000 + index)/film"),
                details: .init(name: nil, releaseYear: year, imdbID: nil)
            )
        }
        let tmdbURL = try #require(URL(string: "https://www.themoviedb.org/movie/123"))
        let scores: [String: FilmRatings.Scores] = [
            titles[0].id: .init(imdb: 7, imdbID: nil, tmdb: nil),
            titles[1].id: .init(imdb: 7.1, imdbID: nil, tmdb: nil),
            titles[2].id: .init(imdb: 6.9, imdbID: nil, tmdb: nil),
            titles[3].id: .init(imdb: nil, imdbID: nil, tmdb: .init(value: 9, url: tmdbURL)),
            titles[5].id: .init(imdb: 9, imdbID: nil, tmdb: nil)
        ]
        var options = WatchlistOptions(sort: .imdbScore, releaseDecade: 1990, minimumIMDbScore: 7)
        let candidates = options.matchingMetadata(titles, search: "")
        let eligible = options.matchingIMDb(candidates, scores: scores)
        let results = options.ordered(eligible.titles, scores: scores)
        #expect(eligible.hasUnavailableScores)
        #expect(results.map(\.id) == [titles[1].id, titles[0].id])
        let pick = try #require(WatchlistOptions.pick(from: results))
        let next = try #require(WatchlistOptions.pick(from: results, excluding: pick.id))
        #expect(Set([pick.id, next.id]) == Set(results.map(\.id)))

        let belowMinimum = options.matchingIMDb([titles[2]], scores: scores)
        #expect(belowMinimum.titles.isEmpty)
        #expect(!belowMinimum.hasUnavailableScores)
        #expect(WatchlistOptions.pick(from: belowMinimum.titles) == nil)

        options.minimumIMDbScore = nil
        let unfiltered = options.matchingIMDb(candidates, scores: scores)
        #expect(unfiltered.titles.map(\.id) == Array(titles.prefix(5)).map(\.id))
        #expect(!unfiltered.hasUnavailableScores)
    }

    @Test
    func maximumRuntimeIncludesTheExactBoundaryAndExcludesUnknownFilmsAndOtherTypes() throws {
        let store = try makeStore()
        let exact = try store.save(title: film(), details: .init(name: nil, releaseYear: 1968, imdbID: nil, runtimeSeconds: 5400))
        let over = try store.save(title: film(path: "movies/1000/long-film"),
                                  details: .init(name: nil, releaseYear: 1968, imdbID: nil, runtimeSeconds: 5401))
        let unknown = try store.save(title: film(path: "movies/585218/mama"))
        let episode = try store.save(title: film(path: "tv-shows/380852/s01-e01-yesterday-s-jam"),
                                     details: .init(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: 1200))
        var options = WatchlistOptions(maximumRuntimeMinutes: 90)
        let eligible = options.matchingRuntime(options.matchingMetadata(store.titles, search: ""))
        #expect(eligible.titles.map(\.id) == [exact.id])
        #expect(eligible.hasUnknownRuntimes)
        #expect(WatchlistOptions.pick(from: eligible.titles)?.id == exact.id)
        #expect(over.runtimeMinutes == 91)
        #expect(episode.runtimeSeconds == nil)
        #expect(!options.matchingRuntime([episode, over]).hasUnknownRuntimes)

        options.maximumRuntimeMinutes = nil
        let unfiltered = options.matchingRuntime(store.titles)
        let actualIDs = unfiltered.titles.map(\.id)
        let expectedIDs = [episode.id, unknown.id, over.id, exact.id]
        #expect(actualIDs == expectedIDs)
        #expect(!unfiltered.hasUnknownRuntimes)
    }

    @Test
    func pickForMeUsesCollectionMembershipTogetherWithOtherFilters() throws {
        let store = try makeStore()
        let collection = try store.createCollection(named: "Horror")
        let facts: [(name: String, year: Int, runtime: Int)] = [
            ("First Night", 1990, 5400), ("Second Night", 1999, 5100), ("Outside Night", 1999, 5400),
            ("Watched Night", 1994, 5400), ("Long Night", 1995, 5500), ("Unrated Night", 1996, 5400),
            ("Older Night", 1989, 5400), ("Morning Film", 1993, 5400),
        ]
        let titles = try facts.enumerated().map { index, fact in
            try store.save(
                title: film(path: "movies/\(1000 + index)/film"),
                name: fact.name,
                details: .init(name: nil, releaseYear: fact.year, imdbID: nil, runtimeSeconds: fact.runtime)
            )
        }
        for (index, title) in titles.enumerated() where index != 2 {
            try store.setMembership(true, for: title, in: collection)
        }
        try store.setWatched(true, for: titles[3])
        let scores = Dictionary(uniqueKeysWithValues: titles.enumerated().compactMap { index, title in
            index == 5 ? nil : (title.id, FilmRatings.Scores(imdb: 7, imdbID: nil, tmdb: nil))
        })
        let options = WatchlistOptions(
            unwatchedOnly: true, kind: .film, sort: .releaseYear, releaseDecade: 1990,
            minimumIMDbScore: 7, maximumRuntimeMinutes: 90, collectionID: collection.id
        )
        let metadata = options.matchingMetadata(store.titles, search: "night")
        let runtime = options.matchingRuntime(metadata)
        let results = options.ordered(options.matchingIMDb(runtime.titles, scores: scores).titles)
        #expect(results.map(\.id) == [titles[1].id, titles[0].id])
        let pick = try #require(WatchlistOptions.pick(from: results))
        let next = try #require(WatchlistOptions.pick(from: results, excluding: pick.id))
        #expect(Set([pick.id, next.id]) == Set(results.map(\.id)))

        try store.setMembership(false, for: titles[0], in: collection)
        #expect(!options.includes(titles[0]))
        let empty = try store.createCollection(named: "Empty")
        let emptyOptions = WatchlistOptions(collectionID: empty.id)
        #expect(WatchlistOptions.pick(from: emptyOptions.matchingMetadata(store.titles, search: "")) == nil)
    }

    @Test
    func shortestFirstPersistsAndKeepsUnknownRuntimesLastWithinACollection() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let configuration = ModelConfiguration("Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none)
        let collectionID: UUID
        let titleIDs: [String]

        do {
            let store = try LibraryStore(configuration: configuration)
            let collection = try store.createCollection(named: "Film night")
            collectionID = collection.id
            let runtimes: [Int?] = [5_401, 5_399, 5_400, nil, 4_800]
            titleIDs = try runtimes.enumerated().map { index, runtime in
                let title = try store.save(
                    title: film(path: "movies/\(1000 + index)/film"),
                    details: .init(name: nil, releaseYear: nil, imdbID: nil, runtimeSeconds: runtime)
                )
                if index != 4 { try store.setMembership(true, for: title, in: collection) }
                return title.id
            }
            let view = try store.saveWatchlistView(
                named: "Shortest films under 90 minutes", search: "",
                options: WatchlistOptions(kind: .film, sort: .shortestFirst, maximumRuntimeMinutes: 90, collectionID: collectionID)
            )
            try store.setPinned(true, for: view)
        }

        let store = try LibraryStore(configuration: configuration)
        let view = try #require(store.pinnedWatchlistViews.first)
        var options = view.options
        #expect(options.sort == .shortestFirst)
        #expect(options.collectionID == collectionID)
        #expect(options.maximumRuntimeMinutes == 90)
        let members = options.matchingMetadata(store.titles, search: view.search)
        let limited = options.matchingRuntime(members)
        #expect(limited.hasUnknownRuntimes)
        #expect(options.ordered(limited.titles).map(\.id) == [titleIDs[1], titleIDs[2]])

        options.maximumRuntimeMinutes = nil
        let unlimited = options.matchingRuntime(members)
        #expect(options.ordered(unlimited.titles).map(\.id) == [titleIDs[1], titleIDs[2], titleIDs[0], titleIDs[3]])
    }

    @Test
    func watchlistSortsByTheSelectedProviderWithUnratedTitlesLast() throws {
        let store = try makeStore()
        let first = try store.save(title: film(), details: .init(name: nil, releaseYear: 1968, imdbID: nil))
        let second = try store.save(
            title: film(path: "movies/763654/the-general"), details: .init(name: nil, releaseYear: 1926, imdbID: nil)
        )
        let unrated = try store.save(title: film(path: "movies/585218/mama"))
        let tmdbURL = try #require(URL(string: "https://www.themoviedb.org/movie/123"))
        let secondScore = FilmRatings.Scores(imdb: 7, imdbID: nil, tmdb: .init(value: 8, url: tmdbURL))
        let scores: [String: FilmRatings.Scores] = [
            first.id: .init(imdb: 9, imdbID: nil, tmdb: .init(value: 6, url: tmdbURL)),
            second.id: secondScore
        ]
        var options = WatchlistOptions()

        #expect(options.ordered(store.titles).map(\.id) == [unrated.id, second.id, first.id])
        options.sort = .releaseYear
        #expect(options.ordered(store.titles).map(\.id) == [first.id, second.id, unrated.id])
        options.sort = .imdbScore
        #expect(options.ordered(store.titles, scores: scores).map(\.id) == [first.id, second.id, unrated.id])
        options.sort = .tmdbScore
        #expect(options.ordered(store.titles, scores: scores).map(\.id) == [second.id, first.id, unrated.id])

        let tied = scores.merging([first.id: secondScore]) { _, new in new }
        #expect(options.ordered(store.titles, scores: tied).map(\.id) == [second.id, first.id, unrated.id])
    }

    private func makeStore() throws -> LibraryStore {
        try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func film(path: String = "movies/675222/night-of-the-living-dead") throws -> TubiSite.TitlePage {
        let url = try #require(URL(string: "https://tubitv.com/\(path)"))
        return try #require(TubiSite.titlePage(for: url))
    }
}

// The Saved View model shipped in Tubi Desk 1.7.0.
private enum PreCollectionWatchlist {
    @Model
    final class SavedWatchlistView {
        @Attribute(.unique) private(set) var id: UUID
        fileprivate(set) var name: String
        fileprivate(set) var search: String
        fileprivate var pinned: Bool?
        private var unwatchedOnly: Bool
        private var kindValue: String?
        private var sortValue: String
        private var releaseDecade: Int?
        private var minimumIMDbScore: Int?
        private var maximumRuntimeMinutes: Int?

        init(id: UUID) {
            self.id = id
            name = "Short films"
            search = "night"
            pinned = true
            unwatchedOnly = true
            kindValue = "film"
            sortValue = "imdbScore"
            releaseDecade = 1990
            minimumIMDbScore = 7
            maximumRuntimeMinutes = 90
        }
    }
}

// The on-disk models shipped in Tubi Desk 1.6.0.
private enum PreRuntimeLibrary {
    @Model
    final class SavedTitle {
        @Attribute(.unique) var id: String
        var name: String
        var url: URL
        var isFavourite: Bool = false
        private var watched: Bool?
        var releaseYear: Int?
        var imdbID: String?
        var dateAdded: Date
        var collections: [TitleCollection] = []
        private var kindValue: String

        init(_ page: TubiSite.TitlePage) {
            id = page.id
            name = page.defaultName
            url = page.url
            isFavourite = true
            watched = true
            releaseYear = 1968
            imdbID = "tt0063350"
            dateAdded = Date()
            kindValue = page.kind.rawValue
        }
    }

    @Model
    final class TitleCollection {
        @Attribute(.unique) var id: UUID
        var name: String
        @Relationship(deleteRule: .nullify, inverse: \SavedTitle.collections)
        var titles: [SavedTitle] = []

        init(name: String) {
            id = UUID()
            self.name = name
        }
    }

    @Model
    final class SavedWatchlistView {
        @Attribute(.unique) private(set) var id: UUID
        var name: String
        var search: String
        private var pinned: Bool?
        private var unwatchedOnly: Bool
        private var kindValue: String?
        private var sortValue: String
        private var releaseDecade: Int?
        private var minimumIMDbScore: Int?

        init(id: UUID) {
            self.id = id
            name = "Classic horror"
            search = "night"
            pinned = true
            unwatchedOnly = false
            kindValue = "film"
            sortValue = "imdbScore"
            releaseDecade = 1960
            minimumIMDbScore = 7
        }
    }
}

// The Saved View model shipped in Tubi Desk 1.5.0.
private enum PreFilterWatchlist {
    @Model
    final class SavedWatchlistView {
        @Attribute(.unique) private(set) var id: UUID
        fileprivate(set) var name: String
        fileprivate(set) var search: String
        fileprivate var pinned: Bool?
        private var unwatchedOnly: Bool
        private var kindValue: String?
        private var sortValue: String

        init(id: UUID) {
            self.id = id
            name = "Unwatched Films"
            search = "night"
            pinned = true
            unwatchedOnly = true
            kindValue = "film"
            sortValue = "imdbScore"
        }
    }
}

// The on-disk model shipped before the Watchlist gained watched status.
private enum PreWatchedLibrary {
    @Model
    final class SavedTitle {
        @Attribute(.unique) var id: String
        var name: String
        var url: URL
        var isFavourite: Bool = false
        var releaseYear: Int?
        var imdbID: String?
        var dateAdded: Date
        var collections: [TitleCollection] = []
        private var kindValue: String

        init(_ page: TubiSite.TitlePage, dateAdded: Date) {
            id = page.id
            name = page.defaultName
            url = page.url
            isFavourite = true
            releaseYear = 1968
            imdbID = "tt0063350"
            self.dateAdded = dateAdded
            kindValue = page.kind.rawValue
        }
    }

    @Model
    final class TitleCollection {
        @Attribute(.unique) var id: UUID
        var name: String
        @Relationship(deleteRule: .nullify, inverse: \SavedTitle.collections)
        var titles: [SavedTitle] = []

        init(id: UUID, name: String) {
            self.id = id
            self.name = name
        }
    }
}
