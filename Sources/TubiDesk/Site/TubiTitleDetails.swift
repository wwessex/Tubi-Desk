import Foundation

struct TubiTitleDetails: Equatable, Sendable {
    let name: String?
    let releaseYear: Int?
    let imdbID: String?

    static func read(document: String, for title: TubiSite.TitlePage) -> Self? {
        guard let metadata = try? JSONDecoder().decode(Document.self, from: Data(document.utf8)),
              metadata.url.flatMap(TubiSite.titlePage(for:))?.id == title.id else { return nil }

        let entry = metadata.structuredData.lazy
            .compactMap { try? JSONDecoder().decode(StructuredData.self, from: Data($0.utf8)) }
            .flatMap(\.entries)
            .first { $0.matches(title) }
        let canonicalMatches = metadata.canonical.flatMap(TubiSite.titlePage(for:))?.id == title.id
        let date = canonicalMatches ? metadata.videoReleaseDate : nil
        let year = [entry?.releasedEvent?.startDate, entry?.dateCreated, date]
            .compactMap { $0.flatMap(releaseYear(from:)) }.first
        let imdbIDs = Set((entry?.sameAs ?? []).compactMap(imdbID(from:)))
        let name = entry?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard entry != nil || year != nil else { return nil }
        return Self(name: name == "" ? nil : name, releaseYear: year, imdbID: imdbIDs.count == 1 ? imdbIDs.first : nil)
    }

    private static func releaseYear(from date: String) -> Int? {
        guard date.count == 4 || date.dropFirst(4).first == "-",
              date.utf8.prefix(4).allSatisfy({ (48...57).contains($0) }),
              let year = Int(date.prefix(4)), (1870...2100).contains(year) else { return nil }
        return year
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
        let releasedEvent: Release?
        let sameAs: [String]

        struct Release: Decodable { let startDate: String? }

        enum CodingKeys: String, CodingKey {
            case types = "@type"
            case url, name, dateCreated, releasedEvent, sameAs
        }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            types = (try? fields.decode([String].self, forKey: .types))
                ?? (try? fields.decode(String.self, forKey: .types)).map { [$0] } ?? []
            url = try? fields.decode(URL.self, forKey: .url)
            name = try? fields.decode(String.self, forKey: .name)
            dateCreated = try? fields.decode(String.self, forKey: .dateCreated)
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
