import Foundation

struct QuickOpenSearch {
    enum Group: CaseIterable, Hashable {
        case titles, collections, savedViews
    }

    struct Entry: Identifiable {
        enum ID: Hashable {
            case title(String), collection(UUID), savedView(UUID)
        }

        let id: ID
        let name: String
        var kind: TubiSite.TitlePage.Kind?
        var year: Int?

        var group: Group {
            switch id {
            case .title: .titles
            case .collection: .collections
            case .savedView: .savedViews
            }
        }
    }

    private let entries: [Entry]
    private var selectionIndex = 0

    private(set) var results: [Entry]

    var selection: Entry? {
        results.indices.contains(selectionIndex) ? results[selectionIndex] : nil
    }

    @MainActor
    init(library: LibraryStore) {
        let titles = library.titles.sorted { first, second in
            switch first.displayName.localizedStandardCompare(second.displayName) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame:
                if first.releaseYear != second.releaseYear {
                    return (first.releaseYear ?? .max) < (second.releaseYear ?? .max)
                }
                return first.id < second.id
            }
        }
        entries = titles.map {
            Entry(id: .title($0.id), name: $0.displayName, kind: $0.kind, year: $0.releaseYear)
        } + library.collections.map {
            Entry(id: .collection($0.id), name: $0.name)
        } + library.watchlistViews.map {
            Entry(id: .savedView($0.id), name: $0.name)
        }
        results = entries
    }

    mutating func updateQuery(_ query: String) {
        let terms = query.split(whereSeparator: \.isWhitespace)
        results = entries.filter { entry in
            terms.allSatisfy { term in
                entry.name.localizedStandardContains(term)
                || entry.year.map { String($0).contains(term) } == true
            }
        }
        selectionIndex = 0
    }

    mutating func moveSelection(by offset: Int) {
        guard !results.isEmpty else { return }
        selectionIndex = min(max(selectionIndex + offset, 0), results.count - 1)
    }
}
