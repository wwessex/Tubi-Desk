import Foundation
import WebKit

/// Reads public catalogue documents without disturbing the visible player or its website session.
@MainActor
final class TubiPublicSeriesLookup {
    private final class ScopedRedirect: NSObject, URLSessionTaskDelegate {
        let allows: @Sendable (URL) -> Bool

        init(allows: @escaping @Sendable (URL) -> Bool) { self.allows = allows }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let url = request.url, allows(url) else { return nil }
            return request
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    private lazy var parser: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return WKWebView(frame: .zero, configuration: configuration)
    }()

    func episodeDetails(for episode: TubiSite.TitlePage) async -> TubiTitleDetails? {
        guard episode.kind == .episode, let id = episode.id.split(separator: "/").last,
              let document = await document(at: episode.url, allowing: { TubiSite.titlePage(for: $0)?.id == episode.id })
        else { return nil }
        let parsed = try? await parser.callAsyncJavaScript(
            TubiTitleDetails.publicEpisodeHTMLLookup,
            arguments: ["html": document.html, "address": document.url.absoluteString, "titleID": String(id)],
            in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, let parsed else { return nil }
        return TubiTitleDetails.read(document: parsed, for: episode)
    }

    func catalogue(for listing: TubiSeriesCatalogue.Listing) async -> TubiSeriesCatalogue? {
        guard let document = await document(at: listing.url, allowing: {
            TubiSeriesCatalogue.Listing($0)?.sameCatalogue(as: listing) == true
        }) else { return nil }
        return await catalogue(for: listing, html: document.html, address: document.url)
    }

    func catalogue(for listing: TubiSeriesCatalogue.Listing, html: String, address: URL) async -> TubiSeriesCatalogue? {
        let parsed = try? await parser.callAsyncJavaScript(
            TubiSeriesCatalogue.documentLookup,
            arguments: ["html": html, "address": address.absoluteString, "seriesID": listing.seriesID],
            in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, let parsed else { return nil }
        return TubiSeriesCatalogue(document: parsed, listing: listing)
    }

    private func document(
        at url: URL, allowing allows: @escaping @Sendable (URL) -> Bool
    ) async -> (html: String, url: URL)? {
        guard allows(url), !Task.isCancelled else { return nil }
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let limit = 8 * 1024 * 1024
        do {
            let (temporaryFile, response) = try await Self.session.download(for: request, delegate: ScopedRedirect(allows: allows))
            defer { try? FileManager.default.removeItem(at: temporaryFile) }
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  let address = response.url, allows(address), !Task.isCancelled,
                  let size = try temporaryFile.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size <= limit else { return nil }
            let data = try Data(contentsOf: temporaryFile)
            return (String(decoding: data, as: UTF8.self), address)
        } catch { return nil }
    }
}
