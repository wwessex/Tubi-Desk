import Foundation
import SwiftData

@main @MainActor
enum WatchlistFixture {
    private struct Film: Decodable {
        let name: String
        let year: Int
        let imdbID: String
    }

    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
        let films = try JSONDecoder().decode([Film].self, from: Data(contentsOf: fixture))
        let files = FileManager.default
        guard !files.fileExists(atPath: folder.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = try LibraryStore(configuration: ModelConfiguration(
            "Library", url: folder.appending(component: "Library.store"), cloudKitDatabase: .none
        ))
        for (index, film) in films.enumerated() {
            let url = URL(string: "https://tubitv.com/movies/\(9987001 + index)/qa-film")!
            let title = TubiSite.titlePage(for: url)!
            try store.save(title: title, name: film.name, details: .init(
                name: film.name, releaseYear: film.year, imdbID: film.imdbID
            ))
        }
        print("Seeded \(store.titles.count) synthetic Watchlist titles.")
    }
}
