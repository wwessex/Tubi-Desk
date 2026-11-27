import Foundation
import Security

struct TMDBScore: Equatable, Sendable {
    let value: Double
    let url: URL
}

actor TMDBRatings {
    struct Title: Hashable, Sendable {
        let kind: TubiSite.TitlePage.Kind
        let imdbID: String?
        let name: String?
        let year: Int?
    }

    struct Match: Sendable {
        let imdbID: String?
        let score: TMDBScore?
    }

    private enum Lookup {
        case loading(Task<Match?, any Error>)
        case complete(Match?, expiresAt: Date)
    }

    private let token: String
    private let session: URLSession
    private var lookups: [Title: Lookup] = [:]

    init(token: String, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.token = token
        self.session = session
    }

    func validate() async throws {
        _ = try await read(endpoint("authentication"))
    }

    func match(_ title: Title) async -> Match? {
        let key = title.imdbID.map { Title(kind: title.kind, imdbID: $0, name: nil, year: nil) } ?? title
        switch lookups[key] {
        case .loading(let pending): return try? await pending.value
        case .complete(let score, let expiry) where expiry > Date(): return score
        default: break
        }

        let pending: Task<Match?, any Error> = Task { try await self.resolve(key) }
        lookups[key] = .loading(pending)
        do {
            let result = try await pending.value
            lookups[key] = .complete(result, expiresAt: Date().addingTimeInterval(3600))
            return result
        } catch {
            lookups[key] = .complete(nil, expiresAt: Date().addingTimeInterval(60))
            return nil
        }
    }

    private func resolve(_ title: Title) async throws -> Match? {
        if let id = title.imdbID, IMDbTitleID.number(in: id) != nil {
            let url = endpoint("find/\(id)", query: [.init(name: "external_source", value: "imdb_id")])
            return Match(imdbID: id, score: try Self.decodeScore(from: await read(url), kind: title.kind))
        }

        guard let name = title.name, let year = title.year, title.kind != .episode else { return nil }
        let tv = title.kind == .series
        let path = tv ? "tv" : "movie"
        let url = endpoint("search/\(path)", query: [
            .init(name: "query", value: name),
            .init(name: tv ? "first_air_date_year" : "year", value: String(year)),
        ])
        guard let result = try Self.uniqueSearchResult(from: await read(url), name: name, year: year) else { return nil }
        let external = try? await read(endpoint("\(path)/\(result.id)/external_ids"))
        let id = external.flatMap { try? JSONDecoder().decode(ExternalIDs.self, from: $0).imdbID }
        return Match(
            imdbID: id.flatMap { IMDbTitleID.number(in: $0) != nil ? $0 : nil },
            score: result.score(kind: title.kind)
        )
    }

    static func decodeScore(from data: Data, kind: TubiSite.TitlePage.Kind = .film) throws -> TMDBScore? {
        let results = try JSONDecoder().decode(FindResults.self, from: data)
        let candidates = switch kind {
        case .film: results.movies
        case .series: results.series
        case .episode: results.episodes
        }
        guard let candidates, candidates.count == 1 else { return nil }
        return candidates.first?.score(kind: kind)
    }

    static func uniqueSearchResult(from data: Data, name: String, year: Int) throws -> Result? {
        let search = try JSONDecoder().decode(SearchResults.self, from: data)
        guard search.totalPages == 1 else { return nil }
        func normalised(_ text: String) -> String {
            let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
        }
        let expected = normalised(name)
        guard !expected.isEmpty else { return nil }
        let matches = search.results.filter { result in
            let date = result.releaseDate ?? result.firstAirDate
            let names = [result.title, result.originalTitle, result.name, result.originalName].compactMap { $0 }
            return result.id > 0 && date.map { String($0.prefix(4)) } == String(year) && names.contains { normalised($0) == expected }
        }
        return matches.count == 1 ? matches.first : nil
    }

    private func endpoint(_ path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(string: "https://api.themoviedb.org/3/\(path)")!
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    private func read(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return data
        case 401, 403: throw TMDBError.rejectedToken
        default: throw TMDBError.serviceUnavailable
        }
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private struct FindResults: Decodable {
        let movies: [Result]?
        let series: [Result]?
        let episodes: [Result]?
        enum CodingKeys: String, CodingKey {
            case movies = "movie_results", series = "tv_results", episodes = "tv_episode_results"
        }
    }

    private struct SearchResults: Decodable {
        let results: [Result]
        let totalPages: Int
        enum CodingKeys: String, CodingKey { case results, totalPages = "total_pages" }
    }

    private struct ExternalIDs: Decodable {
        let imdbID: String?
        enum CodingKeys: String, CodingKey { case imdbID = "imdb_id" }
    }

    struct Result: Decodable {
        let id: Int
        let title: String?
        let originalTitle: String?
        let name: String?
        let originalName: String?
        let releaseDate: String?
        let firstAirDate: String?
        let voteCount: Int?
        let voteAverage: Double?
        let showID: Int?
        let seasonNumber: Int?
        let episodeNumber: Int?

        enum CodingKeys: String, CodingKey {
            case id, title, name
            case originalTitle = "original_title", originalName = "original_name"
            case releaseDate = "release_date", firstAirDate = "first_air_date"
            case voteCount = "vote_count", voteAverage = "vote_average"
            case showID = "show_id", seasonNumber = "season_number", episodeNumber = "episode_number"
        }

        func score(kind: TubiSite.TitlePage.Kind) -> TMDBScore? {
            guard id > 0, let voteCount, voteCount > 0,
                  let value = voteAverage, (0...10).contains(value) else { return nil }
            let path: String
            switch kind {
            case .film: path = "movie/\(id)"
            case .series: path = "tv/\(id)"
            case .episode:
                guard let showID, showID > 0, let seasonNumber, seasonNumber >= 0,
                      let episodeNumber, episodeNumber > 0 else { return nil }
                path = "tv/\(showID)/season/\(seasonNumber)/episode/\(episodeNumber)"
            }
            return TMDBScore(value: value, url: URL(string: "https://www.themoviedb.org/\(path)")!)
        }
    }
}

enum TMDBError: LocalizedError {
    case invalidToken, rejectedToken, serviceUnavailable, keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidToken: String(localized: "Enter a TMDB API read access token.")
        case .rejectedToken: String(localized: "TMDB rejected this token. Check the API read access token in your TMDB account.")
        case .serviceUnavailable: String(localized: "TMDB could not be reached. Try again later.")
        case .keychain(let status): String(localized: "The TMDB token could not be accessed in Keychain (\(status)).")
        }
    }
}

enum TMDBKeychain {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.williamwessex.tubidesk.tmdb",
         kSecAttrAccount as String: "api-read-access-token"]
    }

    static func read() throws -> String? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { _, new in new } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw TMDBError.keychain(status) }
        return (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func save(_ token: String) throws {
        let value = [kSecValueData as String: Data(token.utf8)]
        var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TMDBError.keychain(status) }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TMDBError.keychain(status) }
    }
}
