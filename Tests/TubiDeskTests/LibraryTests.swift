import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct LibraryTests {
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
        #expect(throws: (any Error).self) { try readOnly.delete(collection) }
        #expect(readOnly.collections.map(\.id) == [collection.id])
        #expect(saved.collections.map(\.id) == [collection.id])
        #expect(collection.titles.map(\.id) == [saved.id])
    }

    private func makeStore() throws -> LibraryStore {
        try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func film(path: String = "movies/675222/night-of-the-living-dead") throws -> TubiSite.TitlePage {
        let url = try #require(URL(string: "https://tubitv.com/\(path)"))
        return try #require(TubiSite.titlePage(for: url))
    }
}
