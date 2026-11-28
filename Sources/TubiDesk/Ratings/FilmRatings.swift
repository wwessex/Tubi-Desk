import Foundation
import Observation

@MainActor
@Observable
final class FilmRatings {
    struct Lookup: Equatable, Sendable {
        let title: TMDBRatings.Title
        let imdbRevision: Int
        let tmdbRevision: Int
    }

    struct Scores: Sendable {
        let imdb: Double?
        let imdbID: String?
        let tmdb: TMDBScore?
    }

    private static let automaticIMDbKey = "automaticallyUpdatesIMDb"
    private let imdbSource: IMDbRatingsSource
    private var tmdb: TMDBRatings?
    private var didLoadToken = false
    private var imdbRevision = 0
    private var tmdbRevision = 0
    @ObservationIgnored private var imdbRefresh: Task<Void, Never>?
    @ObservationIgnored private var lastIMDbAttempt: Date?
    private(set) var imdbUpdatedAt: Date?
    private(set) var imdbUpdateError: String?
    private(set) var isUpdatingIMDb = false
    private(set) var tmdbKeychainError: String?
    var automaticallyUpdatesIMDb: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyUpdatesIMDb, forKey: Self.automaticIMDbKey)
            imdbRevision += 1
        }
    }

    var hasIMDbSource: Bool { imdbUpdatedAt != nil }
    var isTMDBConnected: Bool { tmdb != nil }

    init() {
        let support = URL.applicationSupportDirectory.appending(path: "TubiDesk", directoryHint: .isDirectory)
        let file = support.appending(path: "IMDb-title-ratings.dataset")
        imdbSource = IMDbRatingsSource(file: file)
        imdbUpdatedAt = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        automaticallyUpdatesIMDb = UserDefaults.standard.object(forKey: Self.automaticIMDbKey) as? Bool ?? true
    }

    func lookup(for title: SavedTitle) -> Lookup? {
        guard let kind = title.kind else { return nil }
        return lookup(name: title.name, year: title.releaseYear, kind: kind, imdbID: title.imdbID)
    }

    func lookup(name: String?, year: Int?, kind: TubiSite.TitlePage.Kind, imdbID: String?) -> Lookup? {
        let verifiedID = imdbID.flatMap { IMDbTitleID.number(in: $0) == nil ? nil : $0 }
        let hasTMDBSearch = tmdb != nil && kind != .episode && name != nil && year != nil
        guard hasTMDBSearch || (verifiedID != nil && (automaticallyUpdatesIMDb || hasIMDbSource || tmdb != nil)) else { return nil }
        return Lookup(
            title: .init(kind: kind, imdbID: verifiedID, name: name, year: year),
            imdbRevision: imdbRevision, tmdbRevision: tmdbRevision
        )
    }

    func scores(for lookup: Lookup) async -> Scores {
        let title = lookup.title
        async let tmdbMatch = tmdb?.match(title)
        let imdbID: String?
        if let verifiedID = title.imdbID { imdbID = verifiedID }
        else { imdbID = await tmdbMatch?.imdbID }

        let imdbScore: Double?
        if let imdbID {
            if !hasIMDbSource && automaticallyUpdatesIMDb { await refreshIMDb() }
            if hasIMDbSource && automaticallyUpdatesIMDb { Task { await refreshIMDb() } }
            imdbScore = try? await imdbSource.score(for: imdbID)
        } else {
            imdbScore = nil
        }
        return await Scores(imdb: imdbScore, imdbID: imdbID, tmdb: tmdbMatch?.score)
    }

    func refreshIMDb(force: Bool = false) async {
        if let imdbRefresh {
            await imdbRefresh.value
            return
        }
        if !force {
            guard automaticallyUpdatesIMDb,
                  imdbUpdatedAt.map({ Date().timeIntervalSince($0) >= 86_400 }) ?? true,
                  lastIMDbAttempt.map({ Date().timeIntervalSince($0) >= 900 }) ?? true else { return }
        }

        lastIMDbAttempt = Date()
        imdbUpdateError = nil
        isUpdatingIMDb = true
        let task = Task {
            defer { imdbRefresh = nil; isUpdatingIMDb = false }
            do {
                try await imdbSource.download()
                imdbUpdatedAt = Date()
                imdbRevision += 1
            } catch {
                imdbUpdateError = error.localizedDescription
            }
        }
        imdbRefresh = task
        await task.value
    }

    func loadTMDB() {
        guard !didLoadToken else { return }
        didLoadToken = true
        do {
            if let token = try TMDBKeychain.read() { tmdb = TMDBRatings(token: token) }
        } catch {
            tmdbKeychainError = error.localizedDescription
        }
    }

    func connectTMDB(token input: String) async throws {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw TMDBError.invalidToken }
        let client = TMDBRatings(token: token)
        try await client.validate()
        try TMDBKeychain.save(token)
        didLoadToken = true
        tmdbKeychainError = nil
        tmdb = client
        tmdbRevision += 1
    }

    func disconnectTMDB() throws {
        try TMDBKeychain.remove()
        didLoadToken = true
        tmdbKeychainError = nil
        tmdb = nil
        tmdbRevision += 1
    }
}
