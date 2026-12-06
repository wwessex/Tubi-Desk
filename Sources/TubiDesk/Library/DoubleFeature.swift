struct DoubleFeature {
    static let timeBudget = 1...1_440

    let first: SavedTitle
    let second: SavedTitle
    let totalSeconds: Int

    static func pick(from results: [SavedTitle], budgetMinutes: Int) -> DoubleFeature? {
        guard timeBudget.contains(budgetMinutes) else { return nil }
        let budgetSeconds = budgetMinutes * 60
        let candidates = results.compactMap { title -> (title: SavedTitle, seconds: Int)? in
            guard !title.isWatched, title.kind == .film, let seconds = title.runtimeSeconds,
                  seconds > 0, seconds < budgetSeconds else { return nil }
            return (title, seconds)
        }.sorted { $0.seconds < $1.seconds }
        guard candidates.count >= 2 else { return nil }

        // A film can start a pair if it fits with the shortest other film.
        let shortest = candidates[0]
        let nextShortest = candidates[1]
        let possibleStarts = candidates.filter { film in
            let partner = film.title.id == shortest.title.id ? nextShortest : shortest
            return partner.seconds <= budgetSeconds - film.seconds
        }
        guard let first = possibleStarts.randomElement(),
              let second = candidates.filter({
                  $0.title.id != first.title.id && $0.seconds <= budgetSeconds - first.seconds
              }).randomElement() else { return nil }
        return DoubleFeature(first: first.title, second: second.title, totalSeconds: first.seconds + second.seconds)
    }
}
