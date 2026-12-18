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
    fileprivate var watchNextPosition: Int?
    fileprivate(set) var dateAdded: Date
    fileprivate(set) var collections: [TitleCollection] = []
    private var kindValue: String

    var kind: TubiSite.TitlePage.Kind? { TubiSite.TitlePage.Kind(rawValue: kindValue) }
    var isWatched: Bool { watched == true }
    var isInWatchNext: Bool { watchNextPosition != nil }
    var releaseDecade: Int? { releaseYear.map { ($0 / 10) * 10 } }
    var runtimeMinutes: Int? { runtimeSeconds.map { ($0 + 59) / 60 } }

    var displayName: String {
        Self.displayName(name: name, releaseYear: releaseYear)
    }

    var displayNameWithYear: String {
        Self.displayNameWithYear(name: name, releaseYear: releaseYear)
    }

    static func displayNameWithYear(name: String, releaseYear: Int?) -> String {
        guard let releaseYear else { return name }
        return "\(displayName(name: name, releaseYear: releaseYear)) (\(releaseYear))"
    }

    private static func displayName(name: String, releaseYear: Int?) -> String {
        if let releaseYear {
            let suffix = " (\(releaseYear))"
            if name.hasSuffix(suffix), name.count > suffix.count { return String(name.dropLast(suffix.count)) }
        }
        return name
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

    fileprivate init(name: String, id: UUID = UUID()) {
        self.id = id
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

    fileprivate init(name: String, search: String, options: WatchlistOptions, id: UUID = UUID()) {
        self.id = id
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
    case missingViewing
    case invalidViewingDate
    case episodeSeriesMismatch

    var errorDescription: String? {
        switch self {
        case .emptyCollectionName: String(localized: "Enter a name for the collection.")
        case .duplicateCollectionName: String(localized: "A collection with that name already exists.")
        case .emptyWatchlistViewName: String(localized: "Enter a name for the saved view.")
        case .duplicateWatchlistViewName: String(localized: "A saved view with that name already exists.")
        case .missingWatchlistView: String(localized: "This saved view is no longer in your watchlist.")
        case .missingTitle: String(localized: "This title is no longer in your watchlist.")
        case .missingCollection: String(localized: "This collection is no longer in your library.")
        case .missingViewing: String(localized: "This entry is no longer in your Viewing Diary.")
        case .invalidViewingDate: String(localized: "Enter a valid viewing date and time.")
        case .episodeSeriesMismatch: String(localized: "This episode is linked to a different series.")
        }
    }
}

@MainActor
@Observable
final class LibraryStore {
    enum WatchNextMove: Int {
        case up = -1
        case down = 1
    }

    private struct WatchNextCompletion {
        let title: SavedTitle
        let index: Int
        let previousWatched: Bool?
        let diaryEntryID: UUID
    }

    private(set) var titles: [SavedTitle]
    private(set) var collections: [TitleCollection]
    private(set) var watchlistViews: [SavedWatchlistView]
    private(set) var viewingDiary: [ViewingDiaryEntry]
    private(set) var lastRemovedViewing: ViewingDiaryRecord?
    private var watchNextCompletion: WatchNextCompletion?
    private var episodeWatchRecords: [String: SeriesEpisodeWatch]

    var pinnedWatchlistViews: [SavedWatchlistView] { watchlistViews.filter(\.isPinned) }
    var lastCompletedWatchNextTitle: SavedTitle? { watchNextCompletion?.title }

    var watchNextTitles: [SavedTitle] {
        titles.compactMap { title in
            title.watchNextPosition.map { (position: $0, title: title) }
        }
        .sorted { ($0.position, $0.title.id) < ($1.position, $1.title.id) }
        .map(\.title)
    }

    var watchNextKnownFilmRuntimeSeconds: Int? {
        let runtimes = titles.compactMap { title in
            title.isInWatchNext && title.kind == .film ? title.runtimeSeconds : nil
        }
        return runtimes.isEmpty ? nil : runtimes.reduce(0, +)
    }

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
        let schema = Schema([SavedTitle.self, TitleCollection.self, SavedWatchlistView.self, ViewingDiaryEntry.self,
                             SeriesEpisodeWatch.self])
        let container = try ModelContainer(for: schema, configurations: configuration)
        context = ModelContext(container)
        context.autosaveEnabled = false
        titles = try context.fetch(FetchDescriptor(sortBy: [
            SortDescriptor(\SavedTitle.dateAdded, order: .reverse),
            SortDescriptor(\SavedTitle.id)
        ]))
        collections = try context.fetch(FetchDescriptor<TitleCollection>())
        watchlistViews = try context.fetch(FetchDescriptor<SavedWatchlistView>())
        viewingDiary = try context.fetch(FetchDescriptor<ViewingDiaryEntry>())
        episodeWatchRecords = try Dictionary(uniqueKeysWithValues:
            context.fetch(FetchDescriptor<SeriesEpisodeWatch>()).map { ($0.episodeID, $0) })
        sortViewingDiary()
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

        let saved = insertTitle(title, name: name, details: details)
        try saveChanges()
        titles.insert(saved, at: 0)
        return saved
    }

    private func insertTitle(_ title: TubiSite.TitlePage, name: String?, details: TubiTitleDetails?) -> SavedTitle {
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = SavedTitle(
            title: title,
            name: trimmedName.flatMap { $0.isEmpty ? nil : $0 } ?? title.defaultName,
            details: details
        )
        if episodeWatchRecords[title.id]?.isWatched == true { saved.watched = true }
        context.insert(saved)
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

        episodeWatchRecords[title.id]?.isWatched = title.isWatched
        title.collections.removeAll()
        context.delete(title)
        try saveChanges()
        titles.remove(at: index)
        clearWatchNextCompletion(for: title)
    }

    func addToWatchNext(_ title: SavedTitle) throws {
        try addToWatchNext([title])
    }

    func addToWatchNext(_ selection: [SavedTitle]) throws {
        guard selection.allSatisfy({ title in titles.contains { $0 === title } }) else {
            throw LibraryError.missingTitle
        }
        var seen = Set<String>()
        let added = selection.filter { !$0.isInWatchNext && seen.insert($0.id).inserted }
        guard !added.isEmpty else { return }
        try saveWatchNextOrder(watchNextTitles + added)
        for title in added {
            clearWatchNextCompletion(for: title)
        }
    }

    @discardableResult
    func saveAndAddToWatchNext(
        title: TubiSite.TitlePage, name: String? = nil, details: TubiTitleDetails? = nil
    ) throws -> SavedTitle {
        if let existing = savedTitle(id: title.id) {
            try addToWatchNext(existing)
            return existing
        }

        let saved = insertTitle(title, name: name, details: details)
        try saveWatchNextOrder(watchNextTitles + [saved])
        titles.insert(saved, at: 0)
        return saved
    }

    func removeFromWatchNext(_ title: SavedTitle) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        guard title.isInWatchNext else { return }
        title.watchNextPosition = nil
        try saveChanges()
    }

    func markWatchedAndRemoveFromWatchNext(_ title: SavedTitle) throws {
        guard let index = watchNextTitles.firstIndex(where: { $0 === title }) else { return }
        let entry = insertViewing(for: title)
        let completion = WatchNextCompletion(
            title: title, index: index, previousWatched: title.watched, diaryEntryID: entry.id
        )
        setSavedWatched(true, for: title)
        title.watchNextPosition = nil
        try saveChanges()
        addToViewingDiary(entry)
        watchNextCompletion = completion
    }

    func undoWatchNextCompletion() throws {
        guard let completion = watchNextCompletion else { return }
        var queue = watchNextTitles
        queue.insert(completion.title, at: min(completion.index, queue.count))
        setSavedWatched(completion.previousWatched, for: completion.title)
        let entryID = completion.diaryEntryID
        let entryIndex = viewingDiary.firstIndex { $0.id == entryID }
        if let entryIndex {
            context.delete(viewingDiary[entryIndex])
        }
        try saveWatchNextOrder(queue)
        if let entryIndex {
            viewingDiary.remove(at: entryIndex)
        }
        if lastRemovedViewing?.id == entryID {
            lastRemovedViewing = nil
        }
        watchNextCompletion = nil
    }

    private func clearWatchNextCompletion(for title: SavedTitle) {
        if watchNextCompletion?.title === title {
            watchNextCompletion = nil
        }
    }

    func moveInWatchNext(_ title: SavedTitle, _ move: WatchNextMove) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        var queue = watchNextTitles
        guard let index = queue.firstIndex(where: { $0 === title }) else { return }
        let neighbour = index + move.rawValue
        guard queue.indices.contains(neighbour) else { return }
        queue.swapAt(index, neighbour)
        try saveWatchNextOrder(queue)
    }

    private func saveWatchNextOrder(_ queue: [SavedTitle]) throws {
        assignWatchNextPositions(queue)
        try saveChanges()
    }

    private func assignWatchNextPositions(_ queue: [SavedTitle]) {
        for (index, title) in queue.enumerated() where title.watchNextPosition != index {
            title.watchNextPosition = index
        }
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

        if watched {
            try logViewing(for: title)
        } else {
            setSavedWatched(nil, for: title)
            try saveChanges()
            clearWatchNextCompletion(for: title)
        }
    }

    private func setSavedWatched(_ watched: Bool?, for title: SavedTitle) {
        title.watched = watched
        episodeWatchRecords[title.id]?.revision = UUID()
    }

    func episodeWatched(_ episode: SeriesEpisodeIdentity) -> Bool? {
        let record = episodeWatchRecords[episode.episodeID]
        if let record, record.seriesID != episode.seriesID { return nil }
        return savedTitle(id: episode.episodeID)?.isWatched ?? record?.isWatched
    }

    func episodeWatchValue(_ episode: SeriesEpisodeIdentity) -> EpisodeWatchValue {
        EpisodeWatchValue(watched: episodeWatched(episode), revision: episodeWatchRecords[episode.episodeID]?.revision)
    }

    /// Series Progress edits affect the watched flag without logging a diary entry.
    func setEpisodeWatched(_ watched: Bool, for episode: SeriesEpisodeIdentity) throws {
        let current = episodeWatchValue(episode)
        if current.watched == watched, current.revision != nil { return }
        _ = try applyEpisodeWatch(EpisodeWatchValue(watched: watched, revision: UUID()), for: episode, expecting: current)
    }

    @discardableResult
    func applyEpisodeWatch(_ value: EpisodeWatchValue, for episode: SeriesEpisodeIdentity,
                           expecting expected: EpisodeWatchValue) throws -> Bool {
        let existing = episodeWatchRecords[episode.episodeID]
        if let existing, existing.seriesID != episode.seriesID { throw LibraryError.episodeSeriesMismatch }
        let previous = episodeWatchValue(episode)
        if previous == value { return true }
        guard previous == expected else { return false }
        let title = savedTitle(id: episode.episodeID)
        guard let watched = value.watched else {
            guard title == nil, let existing else { return false }
            context.delete(existing)
            try saveChanges()
            episodeWatchRecords.removeValue(forKey: episode.episodeID)
            return true
        }
        let record = existing ?? SeriesEpisodeWatch(episode: episode, watched: watched)
        if existing == nil { context.insert(record) }
        record.isWatched = watched
        record.revision = value.revision
        if let title { title.watched = watched ? true : nil }
        try saveChanges()
        episodeWatchRecords[episode.episodeID] = record
        if previous.watched != watched, let title { clearWatchNextCompletion(for: title) }
        return true
    }

    /// Adopt a retained completion once the episode's parent has been verified.
    func adoptEpisodeCompletion(_ position: PlaybackPosition, for episode: SeriesEpisodeIdentity) throws {
        guard episode.matchesCompletion(position) else { return }
        if let title = savedTitle(id: episode.episodeID) {
            // Register the parent for later Watchlist removal without overriding the saved flag.
            if episodeWatchRecords[episode.episodeID] == nil { try setEpisodeWatched(title.isWatched, for: episode) }
        } else if episodeWatchRecords[episode.episodeID] == nil {
            try setEpisodeWatched(true, for: episode)
        }
    }

    func logViewing(for title: SavedTitle) throws {
        guard titles.contains(where: { $0 === title }) else { throw LibraryError.missingTitle }
        let entry = insertViewing(for: title)
        setSavedWatched(true, for: title)
        try saveChanges()
        addToViewingDiary(entry)
        clearWatchNextCompletion(for: title)
    }

    func diaryMonths(in calendar: Calendar) -> [(month: Date, entries: [ViewingDiaryEntry])] {
        let months = Dictionary(grouping: viewingDiary) { entry in
            calendar.dateInterval(of: .month, for: entry.watchedOn)?.start ?? entry.watchedOn
        }
        return months.sorted { $0.key > $1.key }.map { (month: $0.key, entries: $0.value) }
    }

    func updateViewingDate(_ date: Date, for id: UUID) throws {
        guard let entry = viewingDiary.first(where: { $0.id == id }) else { throw LibraryError.missingViewing }
        guard date.timeIntervalSinceReferenceDate.isFinite else { throw LibraryError.invalidViewingDate }
        guard date != entry.watchedOn else { return }

        entry.watchedOn = date
        try saveChanges()
        sortViewingDiary()
    }

    func removeViewing(id: UUID) throws {
        guard let index = viewingDiary.firstIndex(where: { $0.id == id }) else { throw LibraryError.missingViewing }
        let entry = viewingDiary[index]
        let record = entry.record
        context.delete(entry)
        try saveChanges()
        viewingDiary.remove(at: index)
        lastRemovedViewing = record
    }

    func undoViewingRemoval() throws {
        guard let record = lastRemovedViewing else { return }
        let restored = ViewingDiaryEntry(record: record)
        context.insert(restored)
        try saveChanges()
        addToViewingDiary(restored)
        lastRemovedViewing = nil
    }

    private func insertViewing(for title: SavedTitle) -> ViewingDiaryEntry {
        let entry = ViewingDiaryEntry(record: ViewingDiaryRecord(
            id: UUID(), titleID: title.id, name: title.name, url: title.url,
            releaseYear: title.releaseYear, watchedOn: .now
        ))
        context.insert(entry)
        return entry
    }

    private func addToViewingDiary(_ entry: ViewingDiaryEntry) {
        viewingDiary.append(entry)
        sortViewingDiary()
    }

    private func sortViewingDiary() {
        viewingDiary.sort { ($0.watchedOn, $0.id) > ($1.watchedOn, $1.id) }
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

extension LibraryStore {
    func makeBackup() -> LibraryBackup {
        LibraryBackup(
            titles: titles.map {
                LibraryBackup.Title(
                    id: $0.id, url: $0.url, name: $0.name, dateAdded: $0.dateAdded,
                    isFavourite: $0.isFavourite, isWatched: $0.isWatched,
                    releaseYear: $0.releaseYear, imdbID: $0.imdbID, runtimeSeconds: $0.runtimeSeconds
                )
            },
            collections: collections.map {
                LibraryBackup.Collection(id: $0.id, name: $0.name, titleIDs: $0.titles.map(\.id).sorted())
            },
            savedViews: watchlistViews.map {
                LibraryBackup.SavedView(
                    id: $0.id, name: $0.name, search: $0.search, options: availableWatchlistOptions($0.options),
                    isPinned: $0.isPinned
                )
            },
            watchNextTitleIDs: watchNextTitles.map(\.id),
            viewingDiary: viewingDiary.map(\.record)
        )
    }

    func previewMerge(_ backup: LibraryBackup) throws -> LibraryBackup.MergePlan {
        try backup.planMerge(into: makeBackup())
    }

    // Replan against the current store so a stale preview can be shown again before any write.
    func merge(
        _ backup: LibraryBackup, expecting expected: LibraryBackup.MergePlan
    ) throws -> LibraryBackup.MergeResult {
        let plan = try previewMerge(backup)
        guard plan == expected else { return .previewChanged(plan) }
        guard plan.summary.hasChanges else { return .noChanges }

        var titlesByID = Dictionary(uniqueKeysWithValues: titles.map { ($0.id, $0) })
        var collectionsByID = Dictionary(uniqueKeysWithValues: collections.map { ($0.id, $0) })
        var viewsByID = Dictionary(uniqueKeysWithValues: watchlistViews.map { ($0.id, $0) })

        let importedViewings = plan.viewingDiary.map(ViewingDiaryEntry.init(record:))
        do {
            for record in plan.titles {
                let title: SavedTitle
                let watched: Bool
                if let existing = titlesByID[record.id] {
                    title = existing
                    watched = record.isWatched
                } else {
                    title = SavedTitle(title: try record.titlePage(), name: record.name, details: nil)
                    title.dateAdded = record.dateAdded
                    context.insert(title)
                    titlesByID[record.id] = title
                    watched = record.isWatched || episodeWatchRecords[record.id]?.isWatched == true
                }
                title.isFavourite = record.isFavourite
                title.watched = watched ? true : nil
                title.releaseYear = record.releaseYear
                title.imdbID = record.imdbID
                title.runtimeSeconds = record.runtimeSeconds
            }

            for record in plan.collections {
                let collection: TitleCollection
                if let existing = collectionsByID[record.id] {
                    collection = existing
                } else {
                    collection = TitleCollection(name: record.name, id: record.id)
                    context.insert(collection)
                    collectionsByID[record.id] = collection
                }
                collection.titles = try record.titleIDs.map { id in
                    guard let title = titlesByID[id] else { throw LibraryBackupError.invalidBackup }
                    return title
                }
            }

            for record in plan.savedViews {
                let view: SavedWatchlistView
                if let existing = viewsByID[record.id] {
                    view = existing
                } else {
                    view = SavedWatchlistView(
                        name: record.name, search: record.search, options: record.options, id: record.id
                    )
                    context.insert(view)
                    viewsByID[record.id] = view
                }
                view.pinned = record.isPinned ? true : nil
            }

            if let queue = plan.watchNext, !queue.appended.isEmpty {
                let orderedTitles = try queue.projectedTitleIDs.map { id in
                    guard let title = titlesByID[id] else { throw LibraryBackupError.invalidBackup }
                    return title
                }
                assignWatchNextPositions(orderedTitles)
            }

            for entry in importedViewings {
                context.insert(entry)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        viewingDiary.append(contentsOf: importedViewings)
        sortViewingDiary()
        if let removed = lastRemovedViewing, importedViewings.contains(where: { $0.id == removed.id }) {
            lastRemovedViewing = nil
        }
        titles = titlesByID.values.sorted {
            $0.dateAdded == $1.dateAdded ? $0.id < $1.id : $0.dateAdded > $1.dateAdded
        }
        collections = Array(collectionsByID.values)
        watchlistViews = Array(viewsByID.values)
        sortCollections()
        sortWatchlistViews()
        if lastCompletedWatchNextTitle?.isInWatchNext == true {
            watchNextCompletion = nil
        }
        return .applied
    }
}
