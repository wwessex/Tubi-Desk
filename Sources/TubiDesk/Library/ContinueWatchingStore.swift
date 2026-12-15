import Foundation
import Observation

struct PlaybackPosition: Codable, Equatable, Identifiable, Sendable {
    enum Completion: String, Codable, Sendable { case finished, dismissed }

    let url: URL
    let name: String
    let releaseYear: Int?
    let seconds: Int
    let duration: Int
    var episode: EpisodeDetails?
    var completion: Completion?

    var id: String { TubiSite.titlePage(for: url)?.id ?? url.absoluteString }
    var displayName: String {
        episode?.displayName(for: name) ?? SavedTitle.displayNameWithYear(name: name, releaseYear: releaseYear)
    }
    var remainingSeconds: Int { duration - seconds }

    static func timecode(_ seconds: Int, locale: Locale) -> String {
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern).locale(locale))
    }

    var isValid: Bool {
        guard let kind = TubiSite.titlePage(for: url)?.kind,
              (kind == .film && episode == nil) || (kind == .episode && episode != nil),
              !name.isEmpty, (1...86_400).contains(duration) else { return false }
        if completion != nil { return kind == .episode && seconds == duration }
        return seconds >= 5 && seconds < duration - 2
    }
}

struct ContinueWatchingRow: Identifiable {
    enum Action {
        case resume(PlaybackPosition)
        case next(TubiSite.TitlePage)
        case series(URL)
    }

    let id: String
    let entries: [PlaybackPosition]

    var latest: PlaybackPosition { entries[0] }
    var title: String { id.hasPrefix("series/") ? latest.episode?.seriesName ?? latest.displayName : latest.displayName }
    var checkpoints: [PlaybackPosition] { entries.filter { $0.completion == nil } }
    var anchor: PlaybackPosition? { latest.completion == .finished ? latest : nil }
    var seriesURL: URL? {
        latest.episode?.seriesID.flatMap { TubiSeriesCatalogue.seriesURL(id: $0, for: latest.url) }
    }

    func action(successor: TubiSite.TitlePage?, entries allEntries: [PlaybackPosition]) -> Action? {
        if anchor != nil, let successor {
            if let entry = allEntries.first(where: { $0.id == successor.id }) {
                if entry.completion == nil { return .resume(entry) }
            } else {
                return .next(successor)
            }
        }
        if let checkpoint = checkpoints.first { return .resume(checkpoint) }
        return anchor == nil ? nil : seriesURL.map(Action.series)
    }

    static func group(_ entries: [PlaybackPosition]) -> [Self] {
        let keyed = entries.map { entry in
            let parent = entry.episode?.seriesID.flatMap(TubiSeriesCatalogue.normaliseSeriesID)
            return (id: parent.map { "series/\($0)" } ?? entry.id, entry: entry)
        }
        let groups = Dictionary(grouping: keyed, by: \.id)
        var seen: Set<String> = []
        return keyed.compactMap { id, _ in
            guard seen.insert(id).inserted, let group = groups[id] else { return nil }
            let row = Self(id: id, entries: group.map(\.entry))
            return row.action(successor: nil, entries: entries) == nil ? nil : row
        }
    }
}

@MainActor
@Observable
final class ContinueWatchingStore {
    enum RestoreResult: Equatable { case applied, noChanges, previewChanged }

    private let fileURL: URL
    private(set) var entries: [PlaybackPosition]
    var positions: [PlaybackPosition] { entries.filter { $0.completion == nil } }
    var rows: [ContinueWatchingRow] { ContinueWatchingRow.group(entries) }

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "TubiDesk/ContinueWatching.json")) throws {
        self.fileURL = fileURL
        do {
            var seen = Set<String>()
            entries = try JSONDecoder().decode([PlaybackPosition].self, from: Data(contentsOf: fileURL))
                .filter { $0.isValid && seen.insert($0.id).inserted }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            entries = []
        }
    }

    func position(for title: SavedTitle) -> PlaybackPosition? {
        positions.first { $0.id == title.id }
    }

    func record(_ position: PlaybackPosition, paused: Bool) throws {
        guard position.completion == nil, position.isValid else { return }
        var position = position
        let saved = entries.first { $0.id == position.id }
        position.episode = position.episode?.fillingMissingSeriesID(from: saved?.episode)
        if let previous = entries.first, previous.id == position.id, previous.completion == nil,
           previous.seconds == position.seconds || (!paused && abs(previous.seconds - position.seconds) < 5) { return }
        try save([position] + entries.filter { $0.id != position.id })
    }

    func complete(_ position: PlaybackPosition) throws {
        guard TubiSite.titlePage(for: position.url)?.kind == .episode else { return }
        let previous = entries.first { $0.id == position.id }
        guard previous?.completion == nil else { return }
        var finished = PlaybackPosition(url: position.url, name: position.name, releaseYear: position.releaseYear,
                                        seconds: position.duration, duration: position.duration,
                                        episode: position.episode?.fillingMissingSeriesID(from: previous?.episode))
        finished.completion = .finished
        guard finished.isValid else { return }
        try save([finished] + entries.filter { $0.id != finished.id })
    }

    func enrichMissingSeriesIDs(using lookup: (TubiSite.TitlePage) async throws -> EpisodeDetails?) async throws {
        for position in entries where position.episode != nil && position.episode?.seriesID == nil {
            try Task.checkCancellation()
            guard let page = TubiSite.titlePage(for: position.url) else { continue }
            let episode = try await lookup(page)
            try Task.checkCancellation()
            if let episode { try enrichEpisode(id: page.id, episode: episode) }
        }
    }

    func enrichEpisode(id: String, episode: EpisodeDetails) throws {
        guard episode.seriesID != nil, let index = entries.firstIndex(where: { $0.id == id }),
              let details = entries[index].episode, details.seriesID == nil else { return }
        var updated = entries
        updated[index].episode = details.fillingMissingSeriesID(from: episode)
        try save(updated)
    }

    func dismiss(id: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == id && $0.completion == .finished }) else { return }
        var updated = entries
        updated[index].completion = .dismissed
        try save(updated)
    }

    func remove(id: String) throws {
        let remaining = entries.filter { $0.id != id }
        if remaining.count != entries.count { try save(remaining) }
    }

    func applyRestore(_ plan: ContinueWatchingMergePlan) throws -> RestoreResult {
        try Task.checkCancellation()
        guard entries == plan.baseline else { return .previewChanged }
        guard plan.hasChanges else { return .noChanges }
        try save(plan.result)
        return .applied
    }

    private func save(_ updated: [PlaybackPosition]) throws {
        let data = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        entries = updated
    }
}
