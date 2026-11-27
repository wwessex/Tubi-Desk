import Foundation
import Security

struct TMDBScore: Equatable {
    let value: Double
    let movieID: Int
}

actor TMDBRatings {
    private enum Lookup {
        case loading(Task<TMDBScore?, any Error>)
        case complete(TMDBScore?, expiresAt: Date)
    }

    private let token: String
    private let session: URLSession
    private var lookups: [String: Lookup] = [:]

    init(token: String, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.token = token
        self.session = session
    }

    func validate() async throws {
        _ = try await read(URL(string: "https://api.themoviedb.org/3/authentication")!)
    }

    func score(for imdbID: String) async -> TMDBScore? {
        guard IMDbTitleID.number(in: imdbID) != nil else { return nil }
        switch lookups[imdbID] {
        case .loading(let pending): return try? await pending.value
        case .complete(let score, let expiry) where expiry > Date(): return score
        default: break
        }

        var endpoint = URLComponents(string: "https://api.themoviedb.org/3/find/\(imdbID)")!
        endpoint.queryItems = [URLQueryItem(name: "external_source", value: "imdb_id")]
        let url = endpoint.url!
        let pending = Task {
            try Self.decodeScore(from: await read(url))
        }
        lookups[imdbID] = .loading(pending)
        do {
            let score = try await pending.value
            lookups[imdbID] = .complete(score, expiresAt: Date().addingTimeInterval(3600))
            return score
        } catch {
            lookups[imdbID] = .complete(nil, expiresAt: Date().addingTimeInterval(60))
            return nil
        }
    }

    static func decodeScore(from data: Data) throws -> TMDBScore? {
        let results = try JSONDecoder().decode(Results.self, from: data).movieResults
        guard results.count == 1, let movie = results.first, movie.id > 0,
              movie.voteCount > 0, (0...10).contains(movie.voteAverage) else { return nil }
        return TMDBScore(value: movie.voteAverage, movieID: movie.id)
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

    private struct Results: Decodable {
        let movieResults: [Movie]
        enum CodingKeys: String, CodingKey { case movieResults = "movie_results" }
    }

    private struct Movie: Decodable {
        let id: Int
        let voteCount: Int
        let voteAverage: Double
        enum CodingKeys: String, CodingKey {
            case id
            case voteCount = "vote_count"
            case voteAverage = "vote_average"
        }
    }
}

enum TMDBError: LocalizedError {
    case invalidToken, rejectedToken, serviceUnavailable, keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidToken: "Enter a TMDB API read access token."
        case .rejectedToken: "TMDB rejected this token. Check the API read access token in your TMDB account."
        case .serviceUnavailable: "TMDB could not be reached. Try again later."
        case .keychain(let status): "The TMDB token could not be accessed in Keychain (\(status))."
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
