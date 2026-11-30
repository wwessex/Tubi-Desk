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
    private static let currentVersion = 1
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

    private struct Header: Decodable {
        let format: String
        let version: Int
    }

    private let format: String
    private let version: Int
    let titles: [Title]
    let collections: [Collection]
    let savedViews: [SavedView]

    init(titles: [Title], collections: [Collection], savedViews: [SavedView]) {
        format = Self.formatName
        version = Self.currentVersion
        self.titles = titles
        self.collections = collections
        self.savedViews = savedViews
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
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == formatName else {
            throw LibraryBackupError.invalidBackup
        }
        guard header.version == currentVersion else { throw LibraryBackupError.unsupportedVersion }
        guard let backup = try? decoder.decode(Self.self, from: data) else {
            throw LibraryBackupError.invalidBackup
        }
        try backup.validate()
        return backup
    }

    func validate() throws {
        let titleIDs = Set(titles.map(\.id))
        let collectionIDs = Set(collections.map(\.id))
        guard titleIDs.count == titles.count, collectionIDs.count == collections.count,
              Set(savedViews.map(\.id)).count == savedViews.count else {
            throw LibraryBackupError.invalidBackup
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
    struct MergePlan {
        struct Counts: Equatable {
            var added = 0
            var updated = 0
        }

        struct Summary: Equatable {
            var titles = Counts()
            var collections = Counts()
            var savedViews = Counts()

            var hasChanges: Bool {
                [titles, collections, savedViews].contains { $0.added > 0 || $0.updated > 0 }
            }
        }

        var summary = Summary()
        var titles: [Title] = []
        var collections: [Collection] = []
        var savedViews: [SavedView] = []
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

        for (id, collection) in mergedCollections where collection != localCollections[id] {
            plan.collections.append(collection)
            if localCollections[id] == nil {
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
        return plan
    }

    private static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: .caseInsensitive, locale: .current)
    }
}
