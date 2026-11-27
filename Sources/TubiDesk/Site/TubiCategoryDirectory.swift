import Foundation
import Observation
import libxml2

struct TubiCategorySection: Identifiable, Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let title: String
        let url: URL
        var id: URL { url }
    }

    let title: String
    var items: [Item]
    var id: String { title }

    static func parse(_ data: Data, relativeTo base: URL) -> [Self] {
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024 else { return [] }
        let options = Int32(HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue)
        let document = data.withUnsafeBytes { bytes in
            htmlReadMemory(bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(bytes.count), nil, "UTF-8", options)
        }
        guard let document else { return [] }
        defer { xmlFreeDoc(document) }
        guard let context = xmlXPathNewContext(document) else { return [] }
        defer { xmlXPathFreeContext(context) }

        func nodes(_ query: String) -> [xmlNodePtr] {
            guard let value = query.utf8CString.withUnsafeBufferPointer({ buffer in
                buffer.baseAddress!.withMemoryRebound(to: xmlChar.self, capacity: buffer.count) {
                    xmlXPathEvalExpression($0, context)
                }
            }) else { return [] }
            defer { xmlXPathFreeObject(value) }
            guard let set = value.pointee.nodesetval, let table = set.pointee.nodeTab else { return [] }
            return (0 ..< Int(set.pointee.nodeNr)).compactMap { table[$0] }
        }

        func text(_ children: xmlNodePtr?) -> String {
            var current = children
            var result = ""
            while let node = current {
                switch node.pointee.type {
                case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
                    if let content = node.pointee.content { result += String(cString: content) }
                case XML_ELEMENT_NODE, XML_ENTITY_REF_NODE:
                    result += text(node.pointee.children)
                default:
                    break
                }
                current = node.pointee.next
            }
            return result
        }

        func label(_ node: xmlNodePtr) -> String {
            text(node.pointee.children).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        func href(_ node: xmlNodePtr) -> String? {
            var attribute = node.pointee.properties
            while let value = attribute {
                if String(cString: value.pointee.name) == "href" { return text(value.pointee.children) }
                attribute = value.pointee.next
            }
            return nil
        }

        var sections: [Self] = []
        var indexByTitle: [String: Int] = [:]
        var visited: [String: Set<URL>] = [:]
        for section in nodes("//main//section[.//h2]") {
            context.pointee.node = section
            guard let heading = nodes(".//h2").first else { continue }
            let title = label(heading)
            guard !title.isEmpty else { continue }
            for link in nodes(".//a[@href]") {
                guard let href = href(link), !href.isEmpty else { continue }
                let url = URL(string: href, relativeTo: base)?.absoluteURL
                guard let url, let categoryURL = validCategory(url) else { continue }
                let name = label(link)
                guard !name.isEmpty, visited[title, default: []].insert(categoryURL).inserted else { continue }
                if indexByTitle[title] == nil {
                    indexByTitle[title] = sections.count
                    sections.append(Self(title: title, items: []))
                }
                sections[indexByTitle[title]!].items.append(Item(title: name, url: categoryURL))
            }
        }
        return sections
    }

    private static func validCategory(_ url: URL) -> URL? {
        guard TubiSite.isTubiURL(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var parts = components.path.split(separator: "/")
        if parts.first?.range(of: #"^[a-z]{2}-[a-z]{2}$"#, options: .regularExpression) != nil { parts.removeFirst() }
        guard parts.count >= 2, let prefix = parts.first, ["category", "hubs", "explore", "live"].contains(prefix) else { return nil }
        components.fragment = nil
        return components.url
    }

    static func fetch() async throws -> [Self] {
        var request = URLRequest(url: TubiSite.categories, timeoutInterval: 12)
        request.setValue(Locale.preferredLanguages.prefix(3).joined(separator: ", "), forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let url = response.url, TubiSite.isTubiURL(url) else { throw URLError(.badServerResponse) }
        let sections = parse(data, relativeTo: url)
        guard !sections.isEmpty else { throw URLError(.cannotParseResponse) }
        return sections
    }
}

@MainActor
@Observable
final class TubiCategoryDirectory {
    private(set) var sections: [TubiCategorySection] = []
    private(set) var isLoading = false
    private(set) var loadFailed = false
    private var updatedAt: Date?

    func load(force: Bool = false) async {
        guard !isLoading, force || updatedAt.map({ Date().timeIntervalSince($0) >= 600 }) ?? true else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            sections = try await TubiCategorySection.fetch()
            updatedAt = Date()
            loadFailed = false
        } catch {
            guard !Task.isCancelled else { return }
            loadFailed = sections.isEmpty
        }
    }
}
