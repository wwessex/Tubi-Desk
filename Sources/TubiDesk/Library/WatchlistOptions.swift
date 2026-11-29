import Foundation

struct WatchlistOptions: Equatable {
    enum Sort: String, CaseIterable {
        case dateAdded, releaseYear, imdbScore, tmdbScore

        var usesScores: Bool { self == .imdbScore || self == .tmdbScore }
    }

    var unwatchedOnly = false
    var kind: TubiSite.TitlePage.Kind?
    var sort: Sort = .dateAdded

    func includes(_ title: SavedTitle) -> Bool {
        (!unwatchedOnly || !title.isWatched) && (kind == nil || title.kind == kind)
    }

    func matching(_ titles: [SavedTitle], search: String) -> [SavedTitle] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return titles.filter {
            includes($0) && (term.isEmpty || $0.name.localizedStandardContains(term)
                || $0.displayNameWithYear.localizedStandardContains(term))
        }
    }

    static func pick(from titles: [SavedTitle], excluding currentID: String? = nil) -> SavedTitle? {
        guard titles.count > 1, let currentID else { return titles.randomElement() }
        return titles.filter { $0.id != currentID }.randomElement()
    }

    func ordered(_ titles: [SavedTitle], scores: [String: FilmRatings.Scores] = [:]) -> [SavedTitle] {
        switch sort {
        case .dateAdded: titles.sorted(by: addedMostRecently)
        case .releaseYear: ordered(titles, by: \.releaseYear)
        case .imdbScore: ordered(titles) { scores[$0.id]?.imdb }
        case .tmdbScore: ordered(titles) { scores[$0.id]?.tmdb?.value }
        }
    }

    private func ordered<Value: Comparable>(
        _ titles: [SavedTitle], by value: (SavedTitle) -> Value?
    ) -> [SavedTitle] {
        titles.sorted { first, second in
            let left = value(first)
            let right = value(second)
            if left == right { return addedMostRecently(first, second) }
            guard let left else { return false }
            guard let right else { return true }
            return left > right
        }
    }

    private func addedMostRecently(_ first: SavedTitle, _ second: SavedTitle) -> Bool {
        if first.dateAdded == second.dateAdded { return first.id < second.id }
        return first.dateAdded > second.dateAdded
    }
}
