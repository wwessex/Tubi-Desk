import Foundation

enum LibraryBackupError: LocalizedError, Equatable {
    case invalidBackup
    case unsupportedVersion
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidBackup: String(localized: "This file is not a valid Tubi Desk library backup.")
        case .unsupportedVersion: String(localized: "This backup format is not supported by this version of Tubi Desk.")
        case .fileTooLarge: String(localized: "Tubi Desk library backups must be 16 MB or smaller.")
        }
    }
}

struct LibraryBackup: Codable, Sendable {
    private static let formatName = "tubi-desk-library"
    private static let maximumFileSize = 16_000_000

    struct Title: Codable, Equatable, Sendable {
        let id: String
        let url: URL
        let name: String
        let dateAdded: Date
        var isFavourite: Bool
        var isWatched: Bool
        var releaseYear: Int?
        var imdbID: String?
        var runtimeSeconds: Int?

        func titlePage() throws -> TubiSite.TitlePage {
            guard let page = TubiSite.titlePage(for: url), page.id == id else {
                throw LibraryBackupError.invalidBackup
            }
            return page
        }
    }

    struct Collection: Codable, Equatable, Sendable {
        let id: UUID
        let name: String
        var titleIDs: [String]
    }

    struct SavedView: Codable, Equatable, Sendable {
        let id: UUID
        var name: String
        let search: String
        var options: WatchlistOptions
        var isPinned: Bool
    }

    private enum CodingKeys: String, CodingKey {
        case format, version, titles, collections, savedViews, watchNextTitleIDs, viewingDiary, continueWatching
    }

    private let format: String
    private let version: Int
    let titles: [Title]
    let collections: [Collection]
    let savedViews: [SavedView]
    let watchNextTitleIDs: [String]?
    let viewingDiary: [ViewingDiaryRecord]?
    let continueWatching: [ContinueWatchingBackupEntry]?

    init(
        titles: [Title], collections: [Collection], savedViews: [SavedView], watchNextTitleIDs: [String],
        viewingDiary: [ViewingDiaryRecord] = [], continueWatching: [ContinueWatchingBackupEntry]? = nil
    ) {
        format = Self.formatName
        version = continueWatching != nil ? 4 : (viewingDiary.isEmpty ? 2 : 3)
        self.titles = titles
        self.collections = collections
        self.savedViews = savedViews
        self.watchNextTitleIDs = watchNextTitleIDs
        self.viewingDiary = version >= 3 ? viewingDiary : nil
        self.continueWatching = continueWatching
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        format = try values.decode(String.self, forKey: .format)
        guard format == Self.formatName else { throw LibraryBackupError.invalidBackup }
        version = try values.decode(Int.self, forKey: .version)
        switch version {
        case 1: watchNextTitleIDs = nil
        case 2...4: watchNextTitleIDs = try values.decode([String].self, forKey: .watchNextTitleIDs)
        default: throw LibraryBackupError.unsupportedVersion
        }
        viewingDiary = version >= 3 ? try values.decode([ViewingDiaryRecord].self, forKey: .viewingDiary) : nil
        if version == 4 {
            let entries = try values.decode([ContinueWatchingBackupEntry].self, forKey: .continueWatching)
            continueWatching = try ContinueWatchingBackupEntry.positions(entries).map(ContinueWatchingBackupEntry.init)
        } else {
            continueWatching = nil
        }
        titles = try values.decode([Title].self, forKey: .titles)
        collections = try values.decode([Collection].self, forKey: .collections)
        savedViews = try values.decode([SavedView].self, forKey: .savedViews)
    }

    func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumFileSize else { throw LibraryBackupError.fileTooLarge }
        return data
    }

    static func read(from url: URL) throws -> LibraryBackup {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }

        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw LibraryBackupError.invalidBackup
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumFileSize + 1) ?? Data()
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> LibraryBackup {
        guard data.count <= maximumFileSize else { throw LibraryBackupError.fileTooLarge }
        let backup: LibraryBackup
        do {
            backup = try JSONDecoder().decode(Self.self, from: data)
            try BackupJSONKeys.validate(data, includesProgress: backup.version == 4)
        } catch let error as LibraryBackupError {
            throw error
        } catch {
            throw LibraryBackupError.invalidBackup
        }
        try backup.validate()
        return backup
    }

    func validate() throws {
        if let continueWatching {
            _ = try ContinueWatchingBackupEntry.positions(continueWatching)
        }
        let titleIDs = Set(titles.map(\.id))
        let collectionIDs = Set(collections.map(\.id))
        guard titleIDs.count == titles.count, collectionIDs.count == collections.count,
              Set(savedViews.map(\.id)).count == savedViews.count else {
            throw LibraryBackupError.invalidBackup
        }

        if let watchNextTitleIDs {
            let queued = Set(watchNextTitleIDs)
            guard queued.count == watchNextTitleIDs.count, queued.isSubset(of: titleIDs) else {
                throw LibraryBackupError.invalidBackup
            }
        }

        if let viewingDiary {
            let entryIDs = Set(viewingDiary.map(\.id))
            guard entryIDs.count == viewingDiary.count, viewingDiary.allSatisfy({ record in
                TubiSite.titlePage(for: record.url)?.id == record.titleID &&
                    Self.validName(record.name) && record.watchedOn.timeIntervalSinceReferenceDate.isFinite &&
                    (record.releaseYear.map { (1...9999).contains($0) } ?? true)
            }) else {
                throw LibraryBackupError.invalidBackup
            }
        }

        for title in titles {
            let page = try title.titlePage()
            guard Self.validName(title.name), title.dateAdded.timeIntervalSinceReferenceDate.isFinite,
                  title.releaseYear.map({ (1...9999).contains($0) }) ?? true,
                  title.imdbID.map({ IMDbTitleID.number(in: $0) != nil }) ?? true,
                  title.runtimeSeconds.map({ page.kind == .film && (1...86_400).contains($0) }) ?? true else {
                throw LibraryBackupError.invalidBackup
            }
        }

        for collection in collections {
            let members = Set(collection.titleIDs)
            guard Self.validName(collection.name), members.count == collection.titleIDs.count,
                  members.isSubset(of: titleIDs) else {
                throw LibraryBackupError.invalidBackup
            }
        }

        for view in savedViews {
            let options = view.options
            guard Self.validName(view.name),
                  options.collectionID.map(collectionIDs.contains) ?? true,
                  options.releaseDecade.map({ (0..<10_000).contains($0) && $0.isMultiple(of: 10) }) ?? true,
                  options.minimumIMDbScore.map({ (1...10).contains($0) }) ?? true,
                  options.maximumRuntimeMinutes.map({ (1...1_440).contains($0) }) ?? true else {
                throw LibraryBackupError.invalidBackup
            }
        }
    }

    private static func validName(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

extension LibraryBackup {
    func includingContinueWatching(_ entries: [PlaybackPosition]) throws -> LibraryBackup {
        LibraryBackup(titles: titles, collections: collections, savedViews: savedViews,
                      watchNextTitleIDs: watchNextTitleIDs ?? [], viewingDiary: viewingDiary ?? [],
                      continueWatching: try entries.map(ContinueWatchingBackupEntry.init))
    }

    func planContinueWatching(into local: [PlaybackPosition],
                              useBackupPositions: Set<String> = []) throws -> ContinueWatchingMergePlan {
        let incoming = try ContinueWatchingBackupEntry.positions(continueWatching ?? [])
        return try ContinueWatchingMergePlan(local: local, incoming: incoming, useBackupPositions: useBackupPositions)
    }

    enum MergeResult: Equatable {
        case applied
        case previewChanged(MergePlan)
        case noChanges
    }

    struct MergePlan: Equatable {
        struct Counts: Equatable {
            var added = 0
            var updated = 0
        }

        struct Summary: Equatable {
            var titles = Counts()
            var collections = Counts()
            var savedViews = Counts()
            var watchNext = Counts()
            var viewingDiary = Counts()

            var hasChanges: Bool {
                [titles, collections, savedViews, watchNext, viewingDiary].contains { $0.added > 0 || $0.updated > 0 }
            }
        }

        struct WatchNext: Equatable {
            struct Entry: Equatable, Identifiable {
                let id: String
                let displayName: String
            }

            let projectedTitleIDs: [String]
            let appended: [Entry]
            let alreadyQueued: Int

            var currentCount: Int { projectedTitleIDs.count - appended.count }
        }

        var summary = Summary()
        var titles: [Title] = []
        var collections: [Collection] = []
        var savedViews: [SavedView] = []
        var watchNext: WatchNext?
        var viewingDiary: [ViewingDiaryRecord] = []
    }

    func planMerge(into local: LibraryBackup) throws -> MergePlan {
        try validate()
        var plan = MergePlan()
        let localTitles = Dictionary(uniqueKeysWithValues: local.titles.map { ($0.id, $0) })
        for incoming in titles {
            if var existing = localTitles[incoming.id] {
                existing.isFavourite = existing.isFavourite || incoming.isFavourite
                existing.isWatched = existing.isWatched || incoming.isWatched
                existing.releaseYear = existing.releaseYear ?? incoming.releaseYear
                existing.imdbID = existing.imdbID ?? incoming.imdbID
                existing.runtimeSeconds = existing.runtimeSeconds ?? incoming.runtimeSeconds
                if existing != localTitles[incoming.id] {
                    plan.titles.append(existing)
                    plan.summary.titles.updated += 1
                }
            } else {
                plan.titles.append(incoming)
                plan.summary.titles.added += 1
            }
        }

        let localCollections = Dictionary(uniqueKeysWithValues: local.collections.map { ($0.id, $0) })
        var mergedCollections = localCollections
        var namesToCollectionIDs: [String: UUID] = [:]
        for collection in local.collections {
            namesToCollectionIDs[Self.nameKey(collection.name)] = collection.id
        }

        var collectionIDMap: [UUID: UUID] = [:]
        for incoming in collections {
            let nameKey = Self.nameKey(incoming.name)
            let id = localCollections[incoming.id]?.id ?? namesToCollectionIDs[nameKey] ?? incoming.id
            collectionIDMap[incoming.id] = id
            if var existing = mergedCollections[id] {
                existing.titleIDs = Set(existing.titleIDs).union(incoming.titleIDs).sorted()
                mergedCollections[id] = existing
            } else {
                var added = incoming
                added.titleIDs.sort()
                mergedCollections[id] = added
                namesToCollectionIDs[nameKey] = id
            }
        }

        // Canonicalise dictionary output so equivalent plans compare equal at confirmation.
        for collection in mergedCollections.values.sorted(by: { $0.id.uuidString < $1.id.uuidString })
            where collection != localCollections[collection.id] {
            plan.collections.append(collection)
            if localCollections[collection.id] == nil {
                plan.summary.collections.added += 1
            } else {
                plan.summary.collections.updated += 1
            }
        }

        let localViews = Dictionary(uniqueKeysWithValues: local.savedViews.map { ($0.id, $0) })
        var reservedNames = Set((local.savedViews + savedViews).map { Self.nameKey($0.name) })
        var usedNames = Set(local.savedViews.map { Self.nameKey($0.name) })
        for var incoming in savedViews {
            if var existing = localViews[incoming.id] {
                if incoming.isPinned && !existing.isPinned {
                    existing.isPinned = true
                    plan.savedViews.append(existing)
                    plan.summary.savedViews.updated += 1
                }
                continue
            }

            if usedNames.contains(Self.nameKey(incoming.name)) {
                let originalName = incoming.name
                var suffix = 2
                repeat {
                    incoming.name = "\(originalName) (\(suffix))"
                    suffix += 1
                } while reservedNames.contains(Self.nameKey(incoming.name))
            }
            usedNames.insert(Self.nameKey(incoming.name))
            reservedNames.insert(Self.nameKey(incoming.name))
            incoming.options.collectionID = incoming.options.collectionID.flatMap { collectionIDMap[$0] }
            plan.savedViews.append(incoming)
            plan.summary.savedViews.added += 1
        }

        if let watchNextTitleIDs {
            let currentQueue = local.watchNextTitleIDs ?? []
            var seen = Set(currentQueue)
            let mergedTitles = localTitles.merging(plan.titles.map { ($0.id, $0) }) { _, updated in updated }
            let appended = try watchNextTitleIDs.filter { seen.insert($0).inserted }.map { id in
                guard let title = mergedTitles[id] else { throw LibraryBackupError.invalidBackup }
                return MergePlan.WatchNext.Entry(
                    id: id, displayName: SavedTitle.displayNameWithYear(name: title.name, releaseYear: title.releaseYear)
                )
            }
            plan.watchNext = MergePlan.WatchNext(
                projectedTitleIDs: currentQueue + appended.map(\.id),
                appended: appended,
                alreadyQueued: watchNextTitleIDs.count - appended.count
            )
            plan.summary.watchNext.added = appended.count
        }
        if let viewingDiary {
            let localEntryIDs = Set((local.viewingDiary ?? []).map(\.id))
            plan.viewingDiary = viewingDiary.filter { !localEntryIDs.contains($0.id) }
            plan.summary.viewingDiary.added = plan.viewingDiary.count
        }
        return plan
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: .current)
    }
}
