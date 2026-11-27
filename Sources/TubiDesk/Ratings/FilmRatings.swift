import Foundation
import Observation

@MainActor
@Observable
final class FilmRatings {
    struct Lookup: Equatable {
        let imdbID: String
        let imdbRevision: Int
        let tmdbRevision: Int
    }

    struct Scores {
        let imdb: Double?
        let tmdb: TMDBScore?
    }

    private let imdbSource: IMDbRatingsSource
    private var tmdb: TMDBRatings?
    private var didLoadToken = false
    private var imdbRevision = 0
    private var tmdbRevision = 0
    private(set) var hasIMDbSource: Bool
    private(set) var tmdbKeychainError: String?

    var isTMDBConnected: Bool { tmdb != nil }

    init() {
        let support = URL.applicationSupportDirectory.appending(path: "TubiDesk", directoryHint: .isDirectory)
        let file = support.appending(path: "IMDb-title-ratings.dataset")
        imdbSource = IMDbRatingsSource(file: file)
        hasIMDbSource = FileManager.default.fileExists(atPath: file.path)
    }

    func lookup(for title: SavedTitle) -> Lookup? {
        guard hasIMDbSource || tmdb != nil, title.kind == .film, let imdbID = title.imdbID else { return nil }
        return Lookup(imdbID: imdbID, imdbRevision: imdbRevision, tmdbRevision: tmdbRevision)
    }

    func scores(for lookup: Lookup) async -> Scores {
        async let imdbScore = try? imdbSource.score(for: lookup.imdbID)
        async let tmdbScore = tmdb?.score(for: lookup.imdbID)
        return await Scores(imdb: imdbScore, tmdb: tmdbScore)
    }

    func importIMDb(from file: URL) async throws {
        try await imdbSource.importData(from: file)
        hasIMDbSource = true
        imdbRevision += 1
    }

    func removeIMDb() async throws {
        try await imdbSource.remove()
        hasIMDbSource = false
        imdbRevision += 1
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
