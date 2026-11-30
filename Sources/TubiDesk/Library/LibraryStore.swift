import Foundation
import SwiftData

@Model
final class SavedTitle {
    @Attribute(.unique) fileprivate(set) var id: String
    fileprivate(set) var name: String
    fileprivate(set) var url: URL
    fileprivate(set) var isFavourite: Bool = false
    fileprivate var watched: Bool?
    fileprivate(set) var releaseYear: Int?
    fileprivate(set) var imdbID: String?
    fileprivate(set) var runtimeSeconds: Int?
    fileprivate(set) var dateAdded: Date
    fileprivate(set) var collections: [TitleCollection] = []
    private var kindValue: String

    var kind: TubiSite.TitlePage.Kind? { TubiSite.TitlePage.Kind(rawValue: kindValue) }
    var isWatched: Bool { watched == true }
    var releaseDecade: Int? { releaseYear.map { ($0 / 10) * 10 } }
    var runtimeMinutes: Int? { runtimeSeconds.map { ($0 + 59) / 60 } }

    var displayName: String {
        if let releaseYear {
            let suffix = " (\(releaseYear))"
            if name.hasSuffix(suffix), name.count > suffix.count { return String(name.dropLast(suffix.count)) }
        }
        return name
    }

    var displayNameWithYear: String {
        guard let releaseYear else { return displayName }
        return "\(displayName) (\(releaseYear))"
    }

    fileprivate init(title: TubiSite.TitlePage, name: String, details: TubiTitleDetails?) {
        id = title.id
        self.name = name
        url = title.url
        releaseYear = details?.releaseYear
        imdbID = details?.imdbID
        runtimeSeconds = title.kind == .film ? details?.runtimeSeconds : nil
        dateAdded = Date()
        kindValue = title.kind.rawValue
    }
}

@Model
final class TitleCollection {
    @Attribute(.unique) fileprivate(set) var id: UUID
    fileprivate(set) var name: String
    @Relationship(deleteRule: .nullify, inverse: \SavedTitle.collections)
    fileprivate(set) var titles: [SavedTitle] = []

    fileprivate init(name: String) {
        id = UUID()
        self.name = name
    }
}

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
    private var collectionID: UUID?

    var isPinned: Bool { pinned == true }

    fileprivate(set) var options: WatchlistOptions {
        get {
            WatchlistOptions(
                unwatchedOnly: unwatchedOnly,
                kind: kindValue.flatMap(TubiSite.TitlePage.Kind.init(rawValue:)),
                sort: WatchlistOptions.Sort(rawValue: sortValue) ?? .dateAdded,
                releaseDecade: releaseDecade,
                minimumIMDbScore: minimumIMDbScore,
                maximumRuntimeMinutes: maximumRuntimeMinutes,
                collectionID: collectionID
            )
        }
        set {
            unwatchedOnly = newValue.unwatchedOnly
            kindValue = newValue.kind?.rawValue
            sortValue = newValue.sort.rawValue
            releaseDecade = newValue.releaseDecade
            minimumIMDbScore = newValue.minimumIMDbScore
            maximumRuntimeMinutes = newValue.maximumRuntimeMinutes
            collectionID = newValue.collectionID
        }
    }

    fileprivate init(name: String, search: String, options: WatchlistOptions) {
        id = UUID()
        self.name = name
        self.search = search
        unwatchedOnly = options.unwatchedOnly
        kindValue = options.kind?.rawValue
        sortValue = options.sort.rawValue
        releaseDecade = options.releaseDecade
        minimumIMDbScore = options.minimumIMDbScore
        maximumRuntimeMinutes = options.maximumRuntimeMinutes
        collectionID = options.collectionID
    }
}

enum LibraryError: LocalizedError, Equatable {
    case emptyCollectionName
    case duplicateCollectionName
    case emptyWatchlistViewName
    case duplicateWatchlistViewName
    case missingWatchlistView
    case missingTitle
    case missingCollection

    var errorDescription: String? {
        switch self {
        case .emptyCollectionName: String(localized: "Enter a name for the collection.")
        case .duplicateCollectionName: String(localized: "A collection with that name already exists.")
        case .emptyWatchlistViewName: String(localized: "Enter a name for the saved view.")
        case .duplicateWatchlistViewName: String(localized: "A saved view with that name already exists.")
        case .missingWatchlistView: String(localized: "This saved view is no longer in your watchlist.")
        case .missingTitle: String(localized: "This title is no longer in your watchlist.")
        case .missingCollection: String(localized: "This collection is no longer in your library.")
        }
    }
}

@MainActor
@Observable
final class LibraryStore {
    private(set) var titles: [SavedTitle]
    private(set) var collections: [TitleCollection]
    private(set) var watchlistViews: [SavedWatchlistView]

    var pinnedWatchlistViews: [SavedWatchlistView] { watchlistViews.filter(\.isPinned) }

    private let context: ModelContext

    convenience init() throws {
        let fileManager = FileManager.default
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let folder = applicationSupport.appending(component: "TubiDesk", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try self.init(configuration: ModelConfiguration(
            "Library",
            url: folder.appending(component: "Library.store"),
            cloudKitDatabase: .none
        ))
    }

    init(configuration: ModelConfiguration) throws {
        let schema = Schema([SavedTitle.self, TitleCollection.self, SavedWatchlistView.self])
        let container = try ModelContainer(for: schema, configurations: configuration)
        context = ModelContext(container)
        context.autosaveEnabled = false
        titles = try context.fetch(FetchDescriptor(sortBy: [
            SortDescriptor(\SavedTitle.dateAdded, order: .reverse),
            SortDescriptor(\SavedTitle.id)
        ]))
        collections = try context.fetch(FetchDescriptor<TitleCollection>())
        watchlistViews = try context.fetch(FetchDescriptor<SavedWatchlistView>())
        sortCollections()
        sortWatchlistViews()
    }

    func savedTitle(id: String) -> SavedTitle? {
        titles.first { $0.id == id }
    }

    @discardableResult
    func save(title: TubiSite.TitlePage, name: String? = nil, details: TubiTitleDetails? = nil) throws -> SavedTitle {
        if let existing = savedTitle(id: title.id) {
            if let details { try updateDetails(details, for: title) }
            return existing
        }

        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = SavedTitle(
            title: title,
            name: trimmedName.flatMap { $0.isEmpty ? nil : $0 } ?? title.defaultName,
            details: details
        )
        context.insert(saved)
        try saveChanges()
        titles.insert(saved, at: 0)
        return saved
    }

    func updateDetails(_ details: TubiTitleDetails, for page: TubiSite.TitlePage) throws {
        guard let title = savedTitle(id: page.id) else { return }
        let year = details.releaseYear ?? title.releaseYear
        let imdbID = details.imdbID ?? title.imdbID
        let runtime = page.kind == .film ? details.runtimeSeconds ?? title.runtimeSeconds : nil
        guard year != title.releaseYear || imdbID != title.imdbID || runtime != title.runtimeSeconds else { return }

        title.releaseYear = year
        title.imdbID = imdbID
        title.runtimeSeconds = runtime
        try saveChanges()
    }

    func remove(_ title: SavedTitle) throws {
        guard let index = titles.firstIndex(where: { $0 === title }) else { throw LibraryError.missingTitle }

        title.collections.removeAll()
        context.delete(title)
        try saveChanges()
        titles.remove(at: index)
    }

    func setFavourite(_ favourite: Bool, for title: SavedTitle) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        guard title.isFavourite != favourite else { return }

        title.isFavourite = favourite
        try saveChanges()
    }

    func setWatched(_ watched: Bool, for title: SavedTitle) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        guard title.isWatched != watched else { return }

        title.watched = watched ? true : nil
        try saveChanges()
    }

    func availableWatchlistOptions(_ options: WatchlistOptions) -> WatchlistOptions {
        guard let id = options.collectionID, !collections.contains(where: { $0.id == id }) else { return options }
        var available = options
        available.collectionID = nil
        return available
    }

    @discardableResult
    func saveWatchlistView(named name: String, search: String, options: WatchlistOptions) throws -> SavedWatchlistView {
        let view = SavedWatchlistView(
            name: try watchlistViewName(name), search: search, options: availableWatchlistOptions(options)
        )
        context.insert(view)
        try saveChanges()
        watchlistViews.append(view)
        sortWatchlistViews()
        return view
    }

    func rename(_ view: SavedWatchlistView, to name: String) throws {
        guard watchlistViews.contains(where: { $0 === view }) else { throw LibraryError.missingWatchlistView }
        let validatedName = try watchlistViewName(name, excluding: view)
        guard view.name != validatedName else { return }

        view.name = validatedName
        try saveChanges()
        sortWatchlistViews()
    }

    func update(_ view: SavedWatchlistView, search: String, options: WatchlistOptions) throws {
        guard watchlistViews.contains(where: { $0 === view }) else { throw LibraryError.missingWatchlistView }
        let options = availableWatchlistOptions(options)
        guard view.search != search || view.options != options else { return }

        view.search = search
        view.options = options
        try saveChanges()
    }

    func setPinned(_ pinned: Bool, for view: SavedWatchlistView) throws {
        guard watchlistViews.contains(where: { $0 === view }) else { throw LibraryError.missingWatchlistView }
        guard view.isPinned != pinned else { return }

        view.pinned = pinned ? true : nil
        try saveChanges()
    }

    func delete(_ view: SavedWatchlistView) throws {
        guard let index = watchlistViews.firstIndex(where: { $0 === view }) else {
            throw LibraryError.missingWatchlistView
        }

        context.delete(view)
        try saveChanges()
        watchlistViews.remove(at: index)
    }

    @discardableResult
    func createCollection(named name: String) throws -> TitleCollection {
        let collection = TitleCollection(name: try collectionName(name))
        context.insert(collection)
        try saveChanges()
        collections.append(collection)
        sortCollections()
        return collection
    }

    func rename(_ collection: TitleCollection, to name: String) throws {
        guard collections.contains(where: { $0 === collection }) else { throw LibraryError.missingCollection }
        let validatedName = try collectionName(name, excluding: collection)
        guard collection.name != validatedName else { return }

        collection.name = validatedName
        try saveChanges()
        sortCollections()
    }

    func delete(_ collection: TitleCollection) throws {
        guard let index = collections.firstIndex(where: { $0 === collection }) else {
            throw LibraryError.missingCollection
        }

        for view in watchlistViews where view.options.collectionID == collection.id {
            view.options.collectionID = nil
        }
        collection.titles.removeAll()
        context.delete(collection)
        try saveChanges()
        collections.remove(at: index)
    }

    func setMembership(_ included: Bool, for title: SavedTitle, in collection: TitleCollection) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        guard collections.contains(where: { $0 === collection }) else { throw LibraryError.missingCollection }

        let existingIndex = collection.titles.firstIndex { $0 === title }
        switch (included, existingIndex) {
        case (true, nil): collection.titles.append(title)
        case (false, .some(let index)): collection.titles.remove(at: index)
        default: return
        }
        try saveChanges()
    }

    private func saveChanges() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func collectionName(_ name: String, excluding collection: TitleCollection? = nil) throws -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw LibraryError.emptyCollectionName }
        guard !collections.contains(where: {
            $0 !== collection && $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }) else {
            throw LibraryError.duplicateCollectionName
        }
        return trimmedName
    }

    private func watchlistViewName(_ name: String, excluding view: SavedWatchlistView? = nil) throws -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { throw LibraryError.emptyWatchlistViewName }
        guard !watchlistViews.contains(where: {
            $0 !== view && $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }) else {
            throw LibraryError.duplicateWatchlistViewName
        }
        return trimmedName
    }

    private func sortCollections() {
        collections.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func sortWatchlistViews() {
        watchlistViews.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
