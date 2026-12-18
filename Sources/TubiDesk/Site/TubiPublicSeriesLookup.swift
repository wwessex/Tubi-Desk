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
        guard episode.kind == .episode,
              let document = await document(at: episode.url, allowing: { TubiSite.titlePage(for: $0)?.id == episode.id })
        else { return nil }
        guard let parsed = await parseEpisodeHTML(document.html, address: document.url, episode: episode) else { return nil }
        return TubiTitleDetails.read(document: parsed, for: episode)
    }

    func catalogue(for listing: TubiSeriesCatalogue.Listing) async -> TubiSeriesCatalogue? {
        await readCatalogue(for: listing).catalogue
    }

    /// Load the ordered catalogue without fetching the details for every episode.
    func seriesProgress(for listing: TubiSeriesCatalogue.Listing) async -> TubiSeriesCatalogue.ReadResult {
        guard listing.season == nil else { return .unverified }
        return await readCatalogue(for: listing)
    }

    /// Re-read the current series listing before offering the selected episode's link.
    func verifySeriesEpisode(id: String, in listing: TubiSeriesCatalogue.Listing) async -> TubiSeriesCatalogue.EpisodeResult {
        switch await seriesProgress(for: listing) {
        case .available(let catalogue):
            return await verifyListedEpisode(id: id, in: catalogue)
        case .unavailable:
            return .unavailable
        case .unverified:
            return .unverified
        }
    }

    func verifyListedEpisode(id: String, in catalogue: TubiSeriesCatalogue) async -> TubiSeriesCatalogue.EpisodeResult {
        await catalogue.verifyEpisode(id: id, readEpisode: episodeDetails(for:), readCatalogue: readCatalogue(for:),
                                      recoverEpisode: recoverEpisode(at:))
    }

    func nextSeriesProgressEpisode(after episode: TubiSite.TitlePage, in listing: TubiSeriesCatalogue.Listing) async
        -> TubiSite.TitlePage? {
        await TubiSeriesCatalogue.resolve(after: episode, in: listing,
            readEpisode: episodeDetails(for:), readCatalogue: catalogue(for:), recoverEpisode: recoverEpisode(at:))
    }

    /// Tubi's ID route redirects to the published episode page. Verify its scope and canonical link.
    private func recoverEpisode(at url: URL) async -> (TubiSite.TitlePage, TubiTitleDetails)? {
        guard let document = await document(at: url, allowing: { Self.isEpisodeAddress($0, matching: url) }) else { return nil }
        return await recoveredEpisode(html: document.html, address: document.url, requested: url)
    }

    func recoveredEpisode(html: String, address: URL, requested: URL) async -> (TubiSite.TitlePage, TubiTitleDetails)? {
        struct Metadata: Decodable { let canonicalLinks: [URL] }
        guard Self.isEpisodeAddress(address, matching: requested),
              let request = TubiSite.titlePage(for: requested),
              let parsed = await parseEpisodeHTML(html, address: address, episode: request),
              let metadata = try? JSONDecoder().decode(Metadata.self, from: Data(parsed.utf8)),
              let first = metadata.canonicalLinks.first, let canonical = TubiSite.titlePage(for: first),
              metadata.canonicalLinks.allSatisfy({
                  Self.isEpisodeAddress($0, matching: requested) && TubiSite.titlePage(for: $0)?.url == canonical.url
              }),
              let details = TubiTitleDetails.read(document: parsed, for: canonical) else { return nil }
        return (canonical, details)
    }

    private nonisolated static func isEpisodeAddress(_ url: URL, matching requested: URL) -> Bool {
        guard let page = TubiSite.titlePage(for: url), let request = TubiSite.titlePage(for: requested),
              page.kind == .episode, page.id == request.id else { return false }
        return page.url.pathComponents.dropFirst().first == request.url.pathComponents.dropFirst().first
    }

    private func parseEpisodeHTML(_ html: String, address: URL, episode: TubiSite.TitlePage) async -> String? {
        guard let id = episode.id.split(separator: "/").last else { return nil }
        let parsed = try? await parser.callAsyncJavaScript(
            TubiTitleDetails.publicEpisodeHTMLLookup,
            arguments: ["html": html, "address": address.absoluteString, "titleID": String(id)],
            in: nil, contentWorld: .defaultClient
        ) as? String
        return Task.isCancelled ? nil : parsed
    }

    private func readCatalogue(for listing: TubiSeriesCatalogue.Listing) async -> TubiSeriesCatalogue.ReadResult {
        guard let document = await document(at: listing.url, allowing: {
            TubiSeriesCatalogue.Listing($0)?.sameCatalogue(as: listing) == true
        }) else { return .unverified }
        return await readCatalogue(for: listing, html: document.html, address: document.url)
    }

    func readCatalogue(for listing: TubiSeriesCatalogue.Listing, html: String, address: URL) async -> TubiSeriesCatalogue.ReadResult {
        let parsed = try? await parser.callAsyncJavaScript(
            TubiSeriesCatalogue.documentLookup,
            arguments: ["html": html, "address": address.absoluteString, "seriesID": listing.seriesID],
            in: nil, contentWorld: .defaultClient
        ) as? String
        guard !Task.isCancelled, let parsed else { return .unverified }
        return TubiSeriesCatalogue.read(document: parsed, listing: listing)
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
