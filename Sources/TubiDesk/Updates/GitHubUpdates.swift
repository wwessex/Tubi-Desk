import Foundation

struct GitHubRelease: Decodable, Equatable, Sendable {
    let tag: String
    let draft: Bool
    let prerelease: Bool

    private enum CodingKeys: String, CodingKey {
        case tag = "tag_name"
        case draft, prerelease
    }

    var version: String { String(tag.dropFirst()) }

    var page: URL {
        URL(string: "https://github.com/wwessex/Tubi-Desk-macOS/releases/tag")!
            .appending(path: tag, directoryHint: .notDirectory)
    }

    static func available(in data: Data, installedVersion: String) throws -> GitHubRelease? {
        try JSONDecoder().decode(GitHubRelease.self, from: data).available(after: installedVersion)
    }

    static func available(at page: URL, installedVersion: String) throws -> GitHubRelease? {
        let release = GitHubRelease(tag: page.lastPathComponent, draft: false, prerelease: false)
        guard release.page == page else { throw GitHubUpdateError.invalidResponse }
        return try release.available(after: installedVersion)
    }

    private func available(after installedVersion: String) throws -> GitHubRelease? {
        guard !draft, !prerelease else { return nil }

        guard tag.hasPrefix("v"),
              let current = Self.versionParts(installedVersion),
              let latest = Self.versionParts(version) else {
            throw GitHubUpdateError.invalidVersion
        }
        return current.lexicographicallyPrecedes(latest) ? self : nil
    }

    private static func versionParts(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
        }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }
}

enum GitHubUpdateError: Error, Equatable {
    case invalidVersion
    case invalidResponse
}

struct GitHubUpdates {
    private static let latestRelease = URL(string: "https://api.github.com/repos/wwessex/Tubi-Desk-macOS/releases/latest")!
    private static let latestReleasePage = URL(string: "https://github.com/wwessex/Tubi-Desk-macOS/releases/latest")!

    let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func check(installedVersion: String) async throws -> GitHubRelease? {
        var request = URLRequest(url: Self.latestRelease, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TubiDesk", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.url?.scheme == "https", response.url?.host == "api.github.com" else {
            throw GitHubUpdateError.invalidResponse
        }
        if response.statusCode == 429 || (response.statusCode == 403 && response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            return try await checkReleasePage(installedVersion: installedVersion)
        }
        guard response.statusCode == 200 else { throw GitHubUpdateError.invalidResponse }
        return try GitHubRelease.available(in: data, installedVersion: installedVersion)
    }

    private func checkReleasePage(installedVersion: String) async throws -> GitHubRelease? {
        var request = URLRequest(url: Self.latestReleasePage, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 20)
        request.httpMethod = "HEAD"
        request.setValue("TubiDesk", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, let page = response.url else {
            throw GitHubUpdateError.invalidResponse
        }
        return try GitHubRelease.available(at: page, installedVersion: installedVersion)
    }
}
