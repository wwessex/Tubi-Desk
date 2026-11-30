import Foundation

struct WatchlistOptions: Equatable, Codable, Sendable {
    enum Sort: String, CaseIterable, Codable, Sendable {
        case dateAdded, releaseYear, shortestFirst, imdbScore, tmdbScore

        var usesScores: Bool { self == .imdbScore || self == .tmdbScore }
    }

    var unwatchedOnly = false
    var kind: TubiSite.TitlePage.Kind?
    var sort: Sort = .dateAdded
    var releaseDecade: Int?
    var minimumIMDbScore: Int?
    var maximumRuntimeMinutes: Int?
    var collectionID: UUID?

    func availableDecades(in titles: [SavedTitle]) -> [Int] {
        var decades = Set(titles.compactMap(\.releaseDecade))
        if let releaseDecade { decades.insert(releaseDecade) }
        return decades.sorted(by: >)
    }

    func includes(_ title: SavedTitle) -> Bool {
        let matchesMetadata = (!unwatchedOnly || !title.isWatched) &&
            (kind == nil || title.kind == kind) &&
            (releaseDecade == nil || title.releaseDecade == releaseDecade)
        guard matchesMetadata else { return false }
        guard let collectionID else { return true }
        return title.collections.contains { $0.id == collectionID }
    }

    func matchingMetadata(_ titles: [SavedTitle], search: String) -> [SavedTitle] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return titles.filter {
            includes($0) && (term.isEmpty || $0.name.localizedStandardContains(term)
                || $0.displayNameWithYear.localizedStandardContains(term))
        }
    }

    func matchingRuntime(_ titles: [SavedTitle]) -> (titles: [SavedTitle], hasUnknownRuntimes: Bool) {
        guard let maximumRuntimeMinutes else { return (titles, false) }
        var hasUnknownRuntimes = false
        let matches = titles.filter { title in
            guard title.kind == .film else { return false }
            guard let runtime = title.runtimeMinutes else {
                hasUnknownRuntimes = true
                return false
            }
            return runtime <= maximumRuntimeMinutes
        }
        return (matches, hasUnknownRuntimes)
    }

    func matchingIMDb(
        _ titles: [SavedTitle], scores: [String: FilmRatings.Scores]
    ) -> (titles: [SavedTitle], hasUnavailableScores: Bool) {
        guard let minimumIMDbScore else { return (titles, false) }
        var hasUnavailableScores = false
        let matches = titles.filter { title in
            guard let score = scores[title.id]?.imdb else {
                hasUnavailableScores = true
                return false
            }
            return score >= Double(minimumIMDbScore)
        }
        return (matches, hasUnavailableScores)
    }

    static func pick(from titles: [SavedTitle], excluding currentID: String? = nil) -> SavedTitle? {
        guard titles.count > 1, let currentID else { return titles.randomElement() }
        return titles.filter { $0.id != currentID }.randomElement()
    }

    func ordered(_ titles: [SavedTitle], scores: [String: FilmRatings.Scores] = [:]) -> [SavedTitle] {
        switch sort {
        case .dateAdded: titles.sorted(by: addedMostRecently)
        case .releaseYear: ordered(titles, by: \.releaseYear)
        case .shortestFirst: ordered(titles, ascending: true, by: \.runtimeSeconds)
        case .imdbScore: ordered(titles) { scores[$0.id]?.imdb }
        case .tmdbScore: ordered(titles) { scores[$0.id]?.tmdb?.value }
        }
    }

    private func ordered<Value: Comparable>(
        _ titles: [SavedTitle], ascending: Bool = false, by value: (SavedTitle) -> Value?
    ) -> [SavedTitle] {
        titles.sorted { first, second in
            let left = value(first)
            let right = value(second)
            if left == right { return addedMostRecently(first, second) }
            guard let left else { return false }
            guard let right else { return true }
            return ascending ? left < right : left > right
        }
    }

    private func addedMostRecently(_ first: SavedTitle, _ second: SavedTitle) -> Bool {
        if first.dateAdded == second.dateAdded { return first.id < second.id }
        return first.dateAdded > second.dateAdded
    }
}
