import Foundation

struct TubiTitleDetails: Equatable, Sendable {
    let name: String?
    let releaseYear: Int?
    let imdbID: String?
    let runtimeSeconds: Int?

    init(name: String?, releaseYear: Int?, imdbID: String?, runtimeSeconds: Int? = nil) {
        self.name = name
        self.releaseYear = releaseYear
        self.imdbID = imdbID
        self.runtimeSeconds = runtimeSeconds
    }

    static func read(document: String, for title: TubiSite.TitlePage) -> Self? {
        guard let metadata = try? JSONDecoder().decode(Document.self, from: Data(document.utf8)),
              metadata.url.flatMap(TubiSite.titlePage(for:))?.id == title.id else { return nil }

        let entries = metadata.structuredData
            .compactMap { try? JSONDecoder().decode(StructuredData.self, from: Data($0.utf8)) }
            .flatMap(\.entries)
        let matches = entries.filter { $0.matches(title) }
        let entry = matches.first
        let canonicalMatches = metadata.canonical.flatMap(TubiSite.titlePage(for:))?.id == title.id
        let date = canonicalMatches ? metadata.videoReleaseDate : nil
        let year = [entry?.releasedEvent?.startDate, entry?.dateCreated, date]
            .compactMap { $0.flatMap(releaseYear(from:)) }.first
        let imdbIDs = Set((entry?.sameAs ?? []).compactMap(imdbID(from:)))
        let catalogueIMDbID = metadata.catalogueIMDbID.flatMap {
            IMDbTitleID.number(in: $0) == nil ? nil : $0
        }
        var runtimes = Set(matches.compactMap { $0.duration.flatMap(runtime(from:)) })
        // On client-side navigation the canonical URL can change while the previous film's data is still present.
        let hasDifferentMovie = matches.isEmpty && entries.contains { $0.types.contains("Movie") }
        if canonicalMatches, !hasDifferentMovie, let duration = metadata.videoDuration.flatMap(Int.init),
           (1...86_400).contains(duration) {
            runtimes.insert(duration)
        }
        let runtime = title.kind == .film && runtimes.count == 1 ? runtimes.first : nil
        let name = entry?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entry != nil || year != nil || runtime != nil || catalogueIMDbID != nil else { return nil }
        return Self(
            name: name == "" ? nil : name,
            releaseYear: year,
            imdbID: imdbIDs.count == 1 ? imdbIDs.first : catalogueIMDbID,
            runtimeSeconds: runtime
        )
    }

    private static let documentMetadataReader = #"""
        function titleDocumentMetadata(root, pageURL) {
            const href = root.querySelector('link[rel="canonical"]')?.getAttribute('href');
            let canonical;
            try { if (href) canonical = new URL(href, pageURL).href; } catch { }
            return {
                url: pageURL,
                canonical,
                videoReleaseDate: root.querySelector('meta[property="video:release_date"]')?.content,
                videoDuration: root.querySelector('meta[property="video:duration"]')?.content,
                structuredData: Array.from(root.querySelectorAll('script[type="application/ld+json"]'),
                    script => script.textContent)
            };
        }
        """#

    static let documentLookup = documentMetadataReader + "\nreturn JSON.stringify(titleDocumentMetadata(document, location.href));"

    private static let catalogueIMDbMatcher = #"""
        function imdbIDFromCatalogue(state, reactState, titleID, recordType) {
            const catalogue = state?.video?.byId;
            const records = [catalogue?.[titleID], catalogue?.[titleID.padStart(10, "0")]];
            const queries = reactState?.queries;
            if (Array.isArray(queries)) {
                for (const query of queries.slice(0, 128)) {
                    const pages = query?.state?.data?.pages;
                    if (Array.isArray(pages)) records.push(...pages.slice(0, 16));
                }
            }
            const matches = new Set(records.filter(record =>
                record?.type === recordType && String(record.id) === titleID && /^tt[0-9]{7,17}$/.test(record.imdb_id)
            ).map(record => record.imdb_id));
            return matches.size === 1 ? [...matches][0] : null;
        }
        """#

    // Return only the exact IMDb identifier. Keep account and playback data inside the page.
    static let catalogueIMDbLookup = catalogueIMDbMatcher + """

        return imdbIDFromCatalogue(window.__data, window.__REACT_QUERY_STATE__, titleID, recordType);
        """

    static let publicCatalogueIMDbParser = catalogueIMDbMatcher + #"""

        function imdbIDFromPublicScripts(scripts, titleID, recordType) {
            const states = {};
            for (const script of scripts) {
                const assignment = script.trim().match(/^window\.(__data|__REACT_QUERY_STATE__)\s*=\s*(\{[\s\S]*\})\s*;?$/);
                if (!assignment) continue;
                // Tubi serialises absent properties as undefined. Leave quoted strings intact.
                const json = assignment[2].replace(/"(?:[^"\\]|\\[\s\S])*"|\bundefined\b/g, value =>
                    value === "undefined" ? "null" : value
                );
                try { states[assignment[1]] = JSON.parse(json); } catch { }
            }
            return imdbIDFromCatalogue(states.__data, states.__REACT_QUERY_STATE__, titleID, recordType);
        }
        """#

    static let publicDocumentLookup = publicCatalogueIMDbParser + "\n" + documentMetadataReader + #"""

        const url = new URL(pageURL);
        if (url.origin !== location.origin) return null;
        const request = new AbortController();
        const timeout = setTimeout(() => request.abort(), 5000);
        try {
            const response = await fetch(url, {
                credentials: "omit", redirect: "error", signal: request.signal,
                headers: { Accept: "text/html" }
            });
            if (!response.ok) return null;
            // Template content is inert. Read the page data without running its scripts or loading media.
            const template = document.createElement("template");
            template.innerHTML = await response.text();
            const scripts = Array.from(template.content.querySelectorAll("script:not([src])"), script => script.textContent);
            const metadata = titleDocumentMetadata(template.content, response.url);
            metadata.catalogueIMDbID = imdbIDFromPublicScripts(scripts, titleID, recordType);
            return JSON.stringify(metadata);
        } finally {
            clearTimeout(timeout);
        }
        """#

    private static func releaseYear(from date: String) -> Int? {
        guard date.count == 4 || date.dropFirst(4).first == "-",
              date.utf8.prefix(4).allSatisfy({ (48...57).contains($0) }),
              let year = Int(date.prefix(4)), (1870...2100).contains(year) else { return nil }
        return year
    }

    private static func runtime(from duration: String) -> Int? {
        guard let match = duration.wholeMatch(of: #/PT(?:([0-9]{1,5})H)?(?:([0-9]{1,5})M)?(?:([0-9]{1,5})S)?/#) else {
            return nil
        }
        let hours = match.1.flatMap { Int($0) } ?? 0
        let minutes = match.2.flatMap { Int($0) } ?? 0
        let seconds = match.3.flatMap { Int($0) } ?? 0
        let total = hours * 3600 + minutes * 60 + seconds
        return (1...86_400).contains(total) ? total : nil
    }

    private static func imdbID(from link: String) -> String? {
        guard let url = URL(string: link), TubiSite.isHTTPSWebURL(url),
              let host = url.host()?.lowercased(), ["imdb.com", "www.imdb.com"].contains(host) else { return nil }
        let path = url.path().split(separator: "/")
        guard path.count == 2, path[0] == "title", IMDbTitleID.number(in: String(path[1])) != nil else { return nil }
        return String(path[1])
    }

    private struct Document: Decodable {
        let url: URL?
        let canonical: URL?
        let videoReleaseDate: String?
        let videoDuration: String?
        let catalogueIMDbID: String?
        let structuredData: [String]
    }

    private struct StructuredData: Decodable {
        let entries: [Entry]

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let graph = try? container.decode(Graph.self) {
                entries = graph.entries
            } else if let list = try? container.decode([Entry].self) {
                entries = list
            } else {
                entries = [try container.decode(Entry.self)]
            }
        }

        private struct Graph: Decodable {
            let entries: [Entry]
            enum CodingKeys: String, CodingKey { case entries = "@graph" }
        }
    }

    private struct Entry: Decodable {
        let types: [String]
        let url: URL?
        let name: String?
        let dateCreated: String?
        let duration: String?
        let releasedEvent: Release?
        let sameAs: [String]

        struct Release: Decodable { let startDate: String? }

        enum CodingKeys: String, CodingKey {
            case types = "@type"
            case url, name, dateCreated, duration, releasedEvent, sameAs
        }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            types = (try? fields.decode([String].self, forKey: .types))
                ?? (try? fields.decode(String.self, forKey: .types)).map { [$0] } ?? []
            url = try? fields.decode(URL.self, forKey: .url)
            name = try? fields.decode(String.self, forKey: .name)
            dateCreated = try? fields.decode(String.self, forKey: .dateCreated)
            duration = try? fields.decode(String.self, forKey: .duration)
            releasedEvent = try? fields.decode(Release.self, forKey: .releasedEvent)
            sameAs = (try? fields.decode([String].self, forKey: .sameAs))
                ?? (try? fields.decode(String.self, forKey: .sameAs)).map { [$0] } ?? []
        }

        func matches(_ title: TubiSite.TitlePage) -> Bool {
            let type = switch title.kind {
            case .film: "Movie"
            case .series: "TVSeries"
            case .episode: "TVEpisode"
            }
            return types.contains(type) && url.flatMap(TubiSite.titlePage(for:))?.id == title.id
        }
    }
}
