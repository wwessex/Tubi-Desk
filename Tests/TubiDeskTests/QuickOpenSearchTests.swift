import Foundation
import SwiftData
import Testing
@testable import TubiDesk

@Suite @MainActor
struct QuickOpenSearchTests {
    @Test
    func sameNameTitlesKeepTheirIDsAndCanBeFoundByYear() throws {
        let library = try makeLibrary()
        let older = try saveFilm("110", named: "The Thing", year: 1982, in: library)
        let newer = try saveFilm("210", named: "The Thing", year: 2011, in: library)
        let unknown = try saveFilm("310", named: "The Thing", year: nil, in: library)
        var search = QuickOpenSearch(library: library)

        search.updateQuery(" The THING ")
        #expect(search.results.map(\.id) == [.title(older.id), .title(newer.id), .title(unknown.id)])
        #expect(search.results.map(\.name) == ["The Thing", "The Thing", "The Thing"])
        #expect(search.results.map(\.year) == [1982, 2011, nil])
        #expect(search.results.allSatisfy { $0.kind == .film })

        search.updateQuery("2011 thing")
        #expect(search.selection?.id == .title(newer.id))
        #expect(search.results.count == 1)
    }

    @Test
    func groupsResultsAndMovesSelectionAcrossGroups() throws {
        let library = try makeLibrary()
        let title = try saveFilm("110", named: "Café Noir", year: 2000, in: library)
        let collection = try library.createCollection(named: "Café Noir")
        let view = try library.saveWatchlistView(named: "Café Noir", search: "", options: .init())
        var search = QuickOpenSearch(library: library)
        search.updateQuery("cafe noir")

        #expect(search.results.map(\.group) == [.titles, .collections, .savedViews])
        #expect(search.selection?.id == .title(title.id))
        search.moveSelection(by: -1)
        #expect(search.selection?.id == .title(title.id))
        search.moveSelection(by: 1)
        #expect(search.selection?.id == .collection(collection.id))
        search.moveSelection(by: 1)
        #expect(search.selection?.id == .savedView(view.id))
        search.moveSelection(by: 1)
        #expect(search.selection?.id == .savedView(view.id))
        search.moveSelection(by: -1)
        #expect(search.selection?.id == .collection(collection.id))
        search.updateQuery("noir")
        #expect(search.selection?.id == .title(title.id))
    }

    @Test
    func emptyLibraryAndUnmatchedQueriesHaveNoSelection() throws {
        let library = try makeLibrary()
        var search = QuickOpenSearch(library: library)
        #expect(search.results.isEmpty)
        #expect(search.selection == nil)
        search.moveSelection(by: 1)
        #expect(search.selection == nil)

        let film = try saveFilm("110", named: "The Thing", year: 1982, in: library)
        search = QuickOpenSearch(library: library)
        search.updateQuery("Thing 2011")
        #expect(search.results.isEmpty)
        search.moveSelection(by: -1)
        #expect(search.selection == nil)
        search.updateQuery("   ")
        #expect(search.selection?.id == .title(film.id))
    }

    @Test
    func findsUnpinnedSavedViewByIDWithItsOriginalOptions() throws {
        let library = try makeLibrary()
        let collection = try library.createCollection(named: "Film Night")
        let options = WatchlistOptions(
            unwatchedOnly: true, kind: .film, sort: .shortestFirst, releaseDecade: 1990,
            minimumIMDbScore: 6, maximumRuntimeMinutes: 90, collectionID: collection.id
        )
        let view = try library.saveWatchlistView(named: "Short 90s Films", search: "mystery", options: options)
        var search = QuickOpenSearch(library: library)
        search.updateQuery("Short Films")

        let selection = try #require(search.selection)
        #expect(selection.id == .savedView(view.id))
        #expect(selection.group == .savedViews)
        #expect(!view.isPinned)
        #expect(view.search == "mystery")
        #expect(view.options == options)
    }

    private func makeLibrary() throws -> LibraryStore {
        try LibraryStore(configuration: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    private func saveFilm(_ id: String, named name: String, year: Int?, in library: LibraryStore) throws -> SavedTitle {
        let url = TubiSite.home.appending(path: "movies/\(id)/the-thing")
        let page = try #require(TubiSite.titlePage(for: url))
        return try library.save(title: page, name: name, details: .init(name: nil, releaseYear: year, imdbID: nil))
    }
}
