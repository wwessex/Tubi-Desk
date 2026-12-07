import Foundation

enum TubiSite {
    static let home = URL(string: "https://tubitv.com/")!
    static let categories = home.appending(path: "categories")
    static let movies = home.appending(path: "movies")
    static let series = home.appending(path: "tv-shows")
    static let account = URL(string: "https://tubitv.com/account")!
    static let listAndHistory = account.appending(path: "history")

    enum Category: String, Sendable {
        case horror
        case cultClassics = "cult_favorites"
        case thrillers
        case sciFiThrillers = "sci_fi_thriller"
    }

    static func collection(_ category: Category) -> URL {
        home.appending(path: "category").appending(component: category.rawValue)
    }

    static func search(_ query: String) -> URL {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var components = URLComponents(string: "https://tubitv.com/search")!
        if !term.isEmpty {
            // A search term occupies one path component, even when it contains a slash.
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            var encoded = term.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
            if encoded == "." || encoded == ".." {
                encoded = encoded.replacingOccurrences(of: ".", with: "%2E")
            }
            components.percentEncodedPath += "/" + encoded
        }
        return components.url!
    }

    static func isHTTPSWebURL(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return false }
        return components.scheme?.lowercased() == "https"
            && components.host?.isEmpty == false
            && components.user == nil
            && components.password == nil
            && (components.port == nil || components.port == 443)
    }

    static func isTubiURL(_ url: URL) -> Bool {
        guard isHTTPSWebURL(url), let host = url.host()?.lowercased() else { return false }
        return host == "tubitv.com" || host == "www.tubitv.com"
    }

    static func allowsEmbeddedNavigation(to url: URL) -> Bool {
        isTubiURL(url) || (isHTTPSWebURL(url) && url.host()?.lowercased() == "gdpr.tubi.tv")
    }

    static func isInternalErrorPage(_ url: URL) -> Bool {
        isTubiURL(url) && url.path(percentEncoded: true)
            .wholeMatch(of: #/\/static\/web500(?:_[a-z]{2}-[A-Za-z]{2})?\.html/#) != nil
    }

    struct TitlePage: Equatable, Sendable {
        enum Kind: String, Codable, Sendable {
            case film
            case series
            case episode

            fileprivate init?(route: Substring) {
                switch route {
                case "movies": self = .film
                case "series": self = .series
                case "tv-shows": self = .episode
                default: return nil
                }
            }
        }

        let id: String
        let url: URL
        let kind: Kind
        let defaultName: String

        func trailerURL(id trailerID: String) -> URL? {
            guard kind != .episode, let titleID = id.split(separator: "/").last,
                  let number = UInt64(trailerID), number > 0, String(number) == trailerID,
                  trailerID != titleID else { return nil }
            let firstPathComponent = url.pathComponents.dropFirst().first
            let root = firstPathComponent.flatMap { locale in
                locale.wholeMatch(of: #/[a-z]{2}-[a-z]{2}/#).map { _ in TubiSite.home.appending(component: locale) }
            } ?? TubiSite.home
            return root.appending(path: "movies").appending(component: trailerID)
        }

        func displayTitle(pageTitle: String) -> String {
            let title = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffixes = [" Streaming Online | Tubi Free TV", " - Free Movies | Tubi", " - Free TV Shows | Tubi"]
            guard title.hasPrefix("Watch "), let suffix = suffixes.first(where: title.hasSuffix) else {
                return defaultName
            }
            let name = title.dropFirst("Watch ".count).dropLast(suffix.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? defaultName : name
        }
    }

    static func titlePage(for url: URL) -> TitlePage? {
        guard isTubiURL(url), var components = URLComponents(url: url, resolvingAgainstBaseURL: true) else {
            return nil
        }

        var segments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        guard segments.first == "" else { return nil }
        segments.removeFirst()
        if segments.last == "" { segments.removeLast() }
        let canonicalSegments = segments
        if segments.first?.range(of: #"^[a-z]{2}-[a-z]{2}$"#, options: .regularExpression) != nil {
            segments.removeFirst()
        }

        guard (2...3).contains(segments.count), let kind = TitlePage.Kind(route: segments[0]),
              !segments[1].isEmpty, segments[1].utf8.allSatisfy({ (48...57).contains($0) }) else {
            return nil
        }

        let id = "\(segments[0])/\(segments[1])"
        var defaultName = "\(kind.rawValue.capitalized) \(segments[1])"
        if segments.count == 3 {
            guard let slug = segments[2].removingPercentEncoding, !slug.isEmpty,
                  slug.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }) else {
                return nil
            }
            let words = slug.split(whereSeparator: { $0 == "-" || $0 == "_" })
            if !words.isEmpty { defaultName = words.joined(separator: " ").capitalized }
        }

        components.scheme = "https"
        components.host = "tubitv.com"
        components.port = nil
        components.query = nil
        components.fragment = nil
        components.percentEncodedPath = "/" + canonicalSegments.joined(separator: "/")
        guard let canonicalURL = components.url else { return nil }
        return TitlePage(id: id, url: canonicalURL, kind: kind, defaultName: defaultName)
    }
}
