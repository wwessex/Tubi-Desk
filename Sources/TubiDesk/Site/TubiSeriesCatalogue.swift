import Foundation

struct TubiSeriesCatalogue {
    struct Listing: Sendable {
        let seriesID: String
        let season: Int?
        let url: URL

        init?(_ url: URL) {
            guard TubiSite.isTubiURL(url), !url.absoluteString.contains("\\"),
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            var segments = parts.percentEncodedPath.split(separator: "/")
            let locale = segments.first?.wholeMatch(of: #/[a-z]{2}-[a-z]{2}/#) != nil
            let count = segments.count - (locale ? 1 : 0)
            if count == 4 {
                guard let suffix = segments.popLast(),
                      let match = suffix.wholeMatch(of: #/season-([0-9]{1,3})/#),
                      let season = Int(match.1) else { return nil }
                self.season = season
            } else {
                season = nil
            }
            parts.percentEncodedPath = "/" + segments.joined(separator: "/")
            guard let base = parts.url.flatMap(TubiSite.titlePage(for:)), base.kind == .series,
                  let id = base.id.split(separator: "/").last,
                  let seriesID = TubiSeriesCatalogue.normaliseSeriesID(String(id)) else { return nil }
            self.seriesID = seriesID
            self.url = season.map { base.url.appending(component: "season-\($0)") } ?? base.url
        }

        func sameCatalogue(as other: Self) -> Bool {
            seriesID == other.seriesID && season == other.season &&
                url.pathComponents.dropFirst().first == other.url.pathComponents.dropFirst().first
        }

        func episodeLookupURL(id: String) -> URL {
            let scope = url.pathComponents.dropFirst().first
            let root = if let scope, scope.wholeMatch(of: #/[a-z]{2}-[a-z]{2}/#) != nil {
                TubiSite.home.appending(component: scope)
            } else { TubiSite.home }
            return root.appending(path: "tv-shows").appending(component: id)
        }
    }

    struct Successor: Equatable {
        let episodeID: String
        let season: Int
    }

    struct Season: Equatable {
        let number: Int
        let episodeIDs: [String]
    }

    enum ReadResult {
        case available(TubiSeriesCatalogue)
        case unavailable
        case unverified

        var catalogue: TubiSeriesCatalogue? {
            if case .available(let catalogue) = self { return catalogue }
            return nil
        }
    }

    enum EpisodeResult: Equatable {
        case verified(TubiSite.TitlePage, TubiTitleDetails)
        case ambiguous
        case unavailable
        case unverified

        var page: TubiSite.TitlePage? {
            if case .verified(let page, _) = self { return page }
            return nil
        }
    }

    private struct SeasonRecord: Decodable, Equatable {
        let number: String
        let episodeIDs: [String]
    }

    private struct Snapshot: Decodable, Equatable {
        let seriesID: String
        let isSequential: Bool
        let seasons: [SeasonRecord]
    }

    private struct Document: Decodable {
        let url: URL
        let canonical: URL
        let snapshots: [Snapshot]
        let links: [URL]
        let unavailable: Bool
    }

    let seasons: [Season]
    let listing: Listing
    private let links: [URL]

    static func seriesURL(id: String, for episodeURL: URL) -> URL? {
        guard let id = normaliseSeriesID(id), TubiSite.titlePage(for: episodeURL)?.kind == .episode else { return nil }
        let prefix = episodeURL.pathComponents.dropFirst().first
        let root = if let prefix, prefix.wholeMatch(of: #/[a-z]{2}-[a-z]{2}/#) != nil {
            TubiSite.home.appending(component: prefix)
        } else { TubiSite.home }
        return root.appending(path: "series").appending(component: id)
    }

    static func normaliseSeriesID(_ id: String) -> String? {
        guard id.wholeMatch(of: #/[0-9]{1,20}/#) != nil else { return nil }
        let digits = id.drop(while: { $0 == "0" })
        return digits.isEmpty ? nil : String(digits)
    }

    init?(document: String, listing: Listing) {
        guard let catalogue = Self.read(document: document, listing: listing).catalogue else { return nil }
        self = catalogue
    }

    private init(seasons: [Season], links: [URL], listing: Listing) {
        self.seasons = seasons
        self.links = links
        self.listing = listing
    }

    static func read(document: String, listing: Listing) -> ReadResult {
        guard let document = try? JSONDecoder().decode(Document.self, from: Data(document.utf8)),
              Listing(document.url)?.sameCatalogue(as: listing) == true,
              let canonical = Listing(document.canonical), canonical.sameCatalogue(as: listing) else { return .unverified }
        if document.unavailable { return .unavailable }
        let matches = document.snapshots.filter { Self.normaliseSeriesID($0.seriesID) == listing.seriesID }
        guard let snapshot = matches.first, snapshot.isSequential, !snapshot.seasons.isEmpty,
              matches.allSatisfy({ $0.isSequential && $0.seasons == snapshot.seasons }) else { return .unverified }
        let numbers = snapshot.seasons.compactMap { season in
            season.number.wholeMatch(of: #/[0-9]{1,3}/#) == nil ? nil : Int(season.number)
        }
        let episodes = snapshot.seasons.flatMap(\.episodeIDs)
        guard numbers.count == snapshot.seasons.count,
              zip(numbers, numbers.dropFirst()).allSatisfy({ $0.0 < $0.1 }),
              episodes.allSatisfy({ $0.wholeMatch(of: #/[1-9][0-9]{0,19}/#) != nil }),
              Set(episodes).count == episodes.count else { return .unverified }
        let seasons = zip(numbers, snapshot.seasons).map { Season(number: $0, episodeIDs: $1.episodeIDs) }
        return .available(Self(seasons: seasons, links: document.links, listing: canonical))
    }

    func successor(after episode: TubiSite.TitlePage) -> Successor? {
        guard episode.kind == .episode, let id = episode.id.split(separator: "/").last,
              let index = seasons.firstIndex(where: { $0.episodeIDs.contains(String(id)) }),
              let offset = seasons[index].episodeIDs.firstIndex(of: String(id)) else { return nil }
        let number = seasons[index].number
        let entries = seasons[index].episodeIDs
        if offset + 1 < entries.count { return Successor(episodeID: entries[offset + 1], season: number) }
        guard index + 1 < seasons.count, seasons[index + 1].number == number + 1,
              let next = seasons[index + 1].episodeIDs.first else { return nil }
        return Successor(episodeID: next, season: number + 1)
    }

    /// Find listed checkpoints to verify, preserving stored recency.
    func checkpointCandidates(in entries: [PlaybackPosition]) -> [PlaybackPosition] {
        let listed = Set(seasons.flatMap(\.episodeIDs).map { "tv-shows/\($0)" })
        return entries.filter { entry in
            listed.contains(entry.id) && (entry.episode?.seriesID == nil || entry.episode?.seriesID == listing.seriesID)
        }
    }

    private func links(to episodeID: String, in catalogue: TubiSeriesCatalogue) -> [TubiSite.TitlePage] {
        var seen: Set<URL> = []
        return catalogue.links.compactMap(TubiSite.titlePage(for:)).filter {
            $0.kind == .episode && $0.id == "tv-shows/\(episodeID)" && seen.insert($0.url).inserted
        }
    }

    /// Resolve one episode on demand from a validated series listing.
    @MainActor
    func verifyEpisode(
        id episodeID: String, readEpisode: (TubiSite.TitlePage) async -> TubiTitleDetails?,
        readCatalogue: (Listing) async -> ReadResult,
        recoverEpisode: ((URL) async -> (TubiSite.TitlePage, TubiTitleDetails)?)? = nil
    ) async -> EpisodeResult {
        guard listing.season == nil, !Task.isCancelled,
              let season = seasons.first(where: { $0.episodeIDs.contains(episodeID) }) else { return .unverified }
        var targets = links(to: episodeID, in: self)
        if targets.isEmpty,
           let seasonListing = Listing(listing.url.appending(component: "season-\(season.number)")) {
            let result = await readCatalogue(seasonListing)
            guard !Task.isCancelled else { return .unverified }
            switch result {
            case .available(let seasonCatalogue)
                where seasonCatalogue.listing.sameCatalogue(as: seasonListing) && seasons == seasonCatalogue.seasons:
                targets = links(to: episodeID, in: seasonCatalogue)
            case .unavailable:
                return .unavailable
            default:
                return .unverified
            }
        }
        if targets.count > 1 { return .ambiguous }
        let resolved: (TubiSite.TitlePage, TubiTitleDetails)?
        if let target = targets.first {
            resolved = await readEpisode(target).map { (target, $0) }
        } else {
            resolved = await recoverEpisode?(listing.episodeLookupURL(id: episodeID))
        }
        guard !Task.isCancelled, let (target, details) = resolved,
              details.episode?.seriesID == listing.seriesID else { return .unverified }
        if targets.isEmpty, let reportedSeason = details.episode?.seasonNumber, reportedSeason != season.number {
            return .unverified
        }
        return details.isUnavailable ? .unavailable : .verified(target, details)
    }

    @MainActor
    static func resolve(
        after episode: TubiSite.TitlePage, in listing: Listing,
        readEpisode: (TubiSite.TitlePage) async -> TubiTitleDetails?,
        readCatalogue: (Listing) async -> Self?,
        recoverEpisode: ((URL) async -> (TubiSite.TitlePage, TubiTitleDetails)?)? = nil
    ) async -> TubiSite.TitlePage? {
        guard episode.kind == .episode, listing.season == nil,
              let anchor = await readEpisode(episode), !anchor.isUnavailable,
              anchor.episode?.seriesID == listing.seriesID,
              let catalogue = await readCatalogue(listing),
              catalogue.listing.sameCatalogue(as: listing),
              let next = catalogue.successor(after: episode) else { return nil }
        return await catalogue.verifyEpisode(id: next.episodeID, readEpisode: readEpisode, readCatalogue: { listing in
            if let seasonCatalogue = await readCatalogue(listing) { return .available(seasonCatalogue) }
            return .unverified
        }, recoverEpisode: recoverEpisode).page
    }

    static let documentLookup = [TubiTitleDetails.publicCatalogueParser, TubiTitleDetails.publicHTMLParser,
        TubiTitleDetails.availabilityReader, #"""
        const page = parsePublicHTML(html, address);
        const root = page.root;
        const canonical = root.querySelector('link[rel="canonical"]')?.getAttribute('href');
        if (!canonical) return null;
        const queries = statesFromPublicScripts(page.scripts).__REACT_QUERY_STATE__
            .flatMap(state => Array.isArray(state?.queries) ? state.queries : []);
        if (queries.length > 128) return null;
        const snapshots = queries.filter(q => q?.queryKey?.[0] === "seriesPaginationInfo" &&
            /^0*[1-9][0-9]*$/.test(String(q.queryKey[1])) &&
            String(q.queryKey[1]).replace(/^0+/, "") === seriesID).map(q => {
            const data = q.state?.data;
            if (!Array.isArray(data?.seasons) || data.seasons.length > 256) return null;
            return {
                seriesID: String(q.queryKey[1]), isSequential: data.isSequential === true,
                seasons: data.seasons.map(season => ({
                    number: String(season?.number),
                    episodeIDs: Array.isArray(season?.episodes) && season.episodes.length <= 4096
                        ? season.episodes.map(episode => String(episode?.id)) : ["invalid"]
                }))
            };
        });
        if (snapshots.includes(null)) return null;
        const links = Array.from(root.querySelectorAll('a[href]'), anchor => anchor.getAttribute('href'))
            .flatMap(href => {
                try {
                    const url = new URL(href, page.url);
                    return /\/tv-shows\//.test(url.pathname) ? [url.href] : [];
                } catch { return []; }
            });
        if (links.length > 4096) return null;
        return JSON.stringify({ url: page.url, canonical: new URL(canonical, page.url).href,
            snapshots, links, unavailable: hasUnavailableBadge(root) });
        """#].joined(separator: "\n")
}
