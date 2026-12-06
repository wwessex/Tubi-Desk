import Foundation
import Observation

struct FilmPlaybackPosition: Codable, Equatable, Identifiable {
    let url: URL
    let name: String
    let releaseYear: Int?
    let seconds: Int
    let duration: Int

    var id: String { TubiSite.titlePage(for: url)?.id ?? url.absoluteString }
    var displayName: String { SavedTitle.displayNameWithYear(name: name, releaseYear: releaseYear) }
    var remainingSeconds: Int { duration - seconds }

    static func timecode(_ seconds: Int, locale: Locale) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern).locale(locale))
    }

    fileprivate var isValid: Bool {
        TubiSite.titlePage(for: url)?.kind == .film && !name.isEmpty &&
            (1...86_400).contains(duration) && seconds >= 5 && seconds < duration - 2
    }
}

@MainActor
@Observable
final class ContinueWatchingStore {
    private let fileURL: URL
    private(set) var films: [FilmPlaybackPosition]

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "TubiDesk/ContinueWatching.json")) throws {
        self.fileURL = fileURL
        do {
            var seen = Set<String>()
            films = try JSONDecoder().decode([FilmPlaybackPosition].self, from: Data(contentsOf: fileURL))
                .filter { $0.isValid && seen.insert($0.id).inserted }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            films = []
        }
    }

    func position(for title: SavedTitle) -> FilmPlaybackPosition? {
        guard title.kind == .film else { return nil }
        return films.first { $0.id == title.id }
    }

    func record(_ film: FilmPlaybackPosition, paused: Bool) throws {
        guard film.isValid else { return }
        if let previous = films.first, previous.id == film.id,
           previous.seconds == film.seconds || (!paused && abs(previous.seconds - film.seconds) < 5) { return }
        try save([film] + films.filter { $0.id != film.id })
    }

    func remove(id: String) throws {
        let remaining = films.filter { $0.id != id }
        if remaining.count != films.count { try save(remaining) }
    }

    private func save(_ updated: [FilmPlaybackPosition]) throws {
        let data = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        films = updated
    }
}
