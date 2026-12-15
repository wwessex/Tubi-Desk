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
    }

    struct Successor: Equatable {
        let episodeID: String
        let season: Int
    }

    private struct Season: Decodable, Equatable {
        let number: String
        let episodeIDs: [String]
    }

    private struct Snapshot: Decodable, Equatable {
        let seriesID: String
        let isSequential: Bool
        let seasons: [Season]
    }

    private struct Document: Decodable {
        let url: URL
        let canonical: URL
        let snapshots: [Snapshot]
        let links: [URL]
        let unavailable: Bool
    }

    private let seasons: [Season]
    private let links: [URL]
    private let listing: Listing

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
        guard let document = try? JSONDecoder().decode(Document.self, from: Data(document.utf8)),
              !document.unavailable,
              Listing(document.url)?.sameCatalogue(as: listing) == true,
              let canonical = Listing(document.canonical), canonical.sameCatalogue(as: listing) else { return nil }
        let matches = document.snapshots.filter { Self.normaliseSeriesID($0.seriesID) == listing.seriesID }
        guard let snapshot = matches.first, snapshot.isSequential, !snapshot.seasons.isEmpty,
              matches.allSatisfy({ $0.isSequential && $0.seasons == snapshot.seasons }) else { return nil }
        let numbers = snapshot.seasons.compactMap { season in
            season.number.wholeMatch(of: #/[0-9]{1,3}/#) == nil ? nil : Int(season.number)
        }
        let episodes = snapshot.seasons.flatMap(\.episodeIDs)
        guard numbers.count == snapshot.seasons.count,
              zip(numbers, numbers.dropFirst()).allSatisfy({ $0.0 < $0.1 }),
              episodes.allSatisfy({ $0.wholeMatch(of: #/[1-9][0-9]{0,19}/#) != nil }),
              Set(episodes).count == episodes.count else { return nil }
        seasons = snapshot.seasons
        links = document.links
        self.listing = canonical
    }

    func successor(after episode: TubiSite.TitlePage) -> Successor? {
        guard episode.kind == .episode, let id = episode.id.split(separator: "/").last,
              let index = seasons.firstIndex(where: { $0.episodeIDs.contains(String(id)) }),
              let number = Int(seasons[index].number),
              let offset = seasons[index].episodeIDs.firstIndex(of: String(id)) else { return nil }
        let entries = seasons[index].episodeIDs
        if offset + 1 < entries.count { return Successor(episodeID: entries[offset + 1], season: number) }
        guard index + 1 < seasons.count, Int(seasons[index + 1].number) == number + 1,
              let next = seasons[index + 1].episodeIDs.first else { return nil }
        return Successor(episodeID: next, season: number + 1)
    }

    private func links(to candidate: Successor, in catalogue: TubiSeriesCatalogue) -> [TubiSite.TitlePage] {
        guard seasons == catalogue.seasons else { return [] }
        var seen: Set<URL> = []
        return catalogue.links.compactMap(TubiSite.titlePage(for:)).filter {
            $0.kind == .episode && $0.id == "tv-shows/\(candidate.episodeID)" && seen.insert($0.url).inserted
        }
    }

    @MainActor
    static func resolve(
        after episode: TubiSite.TitlePage, in listing: Listing,
        readEpisode: (TubiSite.TitlePage) async -> TubiTitleDetails?,
        readCatalogue: (Listing) async -> Self?
    ) async -> TubiSite.TitlePage? {
        guard episode.kind == .episode, listing.season == nil,
              let anchor = await readEpisode(episode), !anchor.isUnavailable,
              anchor.episode?.seriesID == listing.seriesID,
              let catalogue = await readCatalogue(listing),
              let next = catalogue.successor(after: episode) else { return nil }
        var targets = catalogue.links(to: next, in: catalogue)
        if targets.isEmpty,
           let season = Listing(catalogue.listing.url.appending(component: "season-\(next.season)")),
           let seasonCatalogue = await readCatalogue(season) {
            targets = catalogue.links(to: next, in: seasonCatalogue)
        }
        guard targets.count == 1, let target = targets.first,
              let details = await readEpisode(target), !details.isUnavailable,
              details.episode?.seriesID == listing.seriesID else { return nil }
        return target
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
