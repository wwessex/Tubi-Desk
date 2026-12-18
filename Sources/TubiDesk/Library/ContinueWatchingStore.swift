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

    struct UndoAction: Equatable, Identifiable, Sendable {
        enum Kind: Equatable, Sendable { case removal, episodeFinished, suggestionDismissed }

        let id: UUID
        let kind: Kind
        let titleID: String
        let displayName: String
    }

    struct PlaybackObservation: Sendable {
        fileprivate let titleID: String
        fileprivate let revision: Int
    }

    private struct UndoRecord {
        let action: UndoAction
        let before: PlaybackPosition
        var after: PlaybackPosition?
        var olderIDs: Set<String>
        var watched: WatchedTransition?
    }

    private struct WatchedTransition: Codable {
        let episode: SeriesEpisodeIdentity
        let before: EpisodeWatchValue
        let after: EpisodeWatchValue
        let checkpoint: PlaybackPosition
    }

    private struct State {
        var entries: [PlaybackPosition]
        var undo: UndoRecord?
    }

    private let fileURL: URL
    private let library: LibraryStore?
    private var watchedJournal: URL { fileURL.appendingPathExtension("completion") }
    private var state: State
    @ObservationIgnored private var observationRevision = 0
    @ObservationIgnored private var restoreRevision = 0
    @ObservationIgnored private var userEdits: [String: Int] = [:]
    var entries: [PlaybackPosition] { state.entries }
    var positions: [PlaybackPosition] { entries.filter { $0.completion == nil } }

    func entry(for episode: SeriesEpisodeIdentity) -> PlaybackPosition? {
        entries.first(where: episode.matchesCheckpoint)
    }
    var rows: [ContinueWatchingRow] { ContinueWatchingRow.group(entries) }
    var pendingUndo: UndoAction? { state.undo?.action }

    init(fileURL: URL = .applicationSupportDirectory.appending(path: "TubiDesk/ContinueWatching.json"),
         library: LibraryStore? = nil) throws {
        self.fileURL = fileURL
        self.library = library
        do {
            var seen = Set<String>()
            let entries = try JSONDecoder().decode([PlaybackPosition].self, from: Data(contentsOf: fileURL))
                .filter { $0.isValid && seen.insert($0.id).inserted }
            state = State(entries: entries)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            state = State(entries: [])
        }
        try recoverWatchedTransition()
    }

    func position(for title: SavedTitle) -> PlaybackPosition? {
        positions.first { $0.id == title.id }
    }

    func playbackObservation(for id: String) -> PlaybackObservation {
        PlaybackObservation(titleID: id, revision: observationRevision)
    }

    func record(_ position: PlaybackPosition, paused: Bool, observation: PlaybackObservation? = nil) throws {
        guard position.completion == nil, position.isValid, accepts(observation, for: position.id) else { return }
        var position = position
        let saved = entries.first { $0.id == position.id }
        position.episode = position.episode?.fillingMissingSeriesID(from: saved?.episode)
        if let previous = entries.first, previous.id == position.id, previous.completion == nil,
           previous.seconds == position.seconds || (!paused && abs(previous.seconds - position.seconds) < 5) { return }
        try savePlaybackChange([position] + entries.filter { $0.id != position.id }, id: position.id)
    }

    func complete(_ position: PlaybackPosition, observation: PlaybackObservation? = nil) throws {
        try recoverWatchedTransition()
        guard accepts(observation, for: position.id) else { return }
        let previous = entries.first { $0.id == position.id }
        guard previous?.completion == nil, let finished = finishedEpisode(position, previous: previous) else { return }
        try savePlaybackChange([finished] + entries.filter { $0.id != finished.id }, id: finished.id,
                               watched: markWatched(after: finished))
    }

    private func finishedEpisode(_ position: PlaybackPosition, previous: PlaybackPosition?) -> PlaybackPosition? {
        guard TubiSite.titlePage(for: position.url)?.kind == .episode else { return nil }
        var finished = PlaybackPosition(url: position.url, name: position.name, releaseYear: position.releaseYear,
                                        seconds: position.duration, duration: position.duration,
                                        episode: position.episode?.fillingMissingSeriesID(from: previous?.episode))
        finished.completion = .finished
        return finished.isValid ? finished : nil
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
        var undo = state.undo
        if undo?.action.titleID == id {
            undo?.after = updated[index]
        }
        try save(updated, undo: undo)
    }

    func dismiss(id: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == id && $0.completion == .finished }) else { return }
        var updated = entries
        updated[index].completion = .dismissed
        try savePlaybackChange(updated, id: id, changesRecency: false)
    }

    func remove(id: String, observation: PlaybackObservation? = nil) throws {
        guard accepts(observation, for: id) else { return }
        let remaining = entries.filter { $0.id != id }
        if remaining.count != entries.count { try savePlaybackChange(remaining, id: id) }
    }

    func removeFromContinueWatching(id: String) throws {
        try applyUserAction(.removal, id: id)
    }

    func markEpisodeFinished(id: String) throws {
        try applyUserAction(.episodeFinished, id: id)
    }

    func dismissSuggestion(id: String) throws {
        try applyUserAction(.suggestionDismissed, id: id)
    }

    private func applyUserAction(_ kind: UndoAction.Kind, id: String) throws {
        try Task.checkCancellation()
        try recoverWatchedTransition()
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let before = entries[index]
        var updated = entries
        let after: PlaybackPosition?
        switch kind {
        case .removal:
            guard before.completion == nil else { return }
            updated.remove(at: index)
            after = nil
        case .episodeFinished:
            guard before.completion == nil, let finished = finishedEpisode(before, previous: before) else { return }
            updated.remove(at: index)
            updated.insert(finished, at: 0)
            after = finished
        case .suggestionDismissed:
            guard before.completion == .finished else { return }
            updated[index].completion = .dismissed
            after = updated[index]
        }
        let action = UndoAction(id: UUID(), kind: kind, titleID: id, displayName: before.displayName)
        let watched = kind == .episodeFinished ? after.flatMap(markWatched(after:)) : nil
        let undo = UndoRecord(action: action, before: before, after: after,
                              olderIDs: Set(entries.dropFirst(index + 1).map(\.id)), watched: watched)
        try save(updated, undo: undo, watched: watched)
        noteUserEdit(id)
    }

    func undo(_ action: UndoAction) throws -> Bool {
        try Task.checkCancellation()
        try recoverWatchedTransition()
        guard let undo = state.undo, undo.action == action else { return false }
        let current = entries.first { $0.id == action.titleID }
        guard current == undo.after else {
            state.undo = nil
            return false
        }
        var restored = undo.before
        restored.episode = restored.episode?.fillingMissingSeriesID(from: current?.episode)
        var updated = entries.filter { $0.id != action.titleID }
        let index = updated.firstIndex { undo.olderIDs.contains($0.id) } ?? updated.endIndex
        updated.insert(restored, at: index)
        let watched = undo.watched.flatMap { original in
            guard library?.episodeWatchValue(original.episode) == original.after else { return nil as WatchedTransition? }
            return WatchedTransition(episode: original.episode, before: original.after, after: original.before, checkpoint: restored)
        }
        try save(updated, undo: nil, watched: watched)
        noteUserEdit(action.titleID)
        return true
    }

    func applyRestore(_ plan: ContinueWatchingMergePlan) throws -> RestoreResult {
        try Task.checkCancellation()
        guard entries == plan.baseline else { return .previewChanged }
        guard plan.hasChanges else { return .noChanges }
        try save(plan.result, undo: nil)
        observationRevision += 1
        restoreRevision = observationRevision
        userEdits.removeAll()
        return .applied
    }

    private func accepts(_ observation: PlaybackObservation?, for id: String) -> Bool {
        guard let observation else { return true }
        return observation.titleID == id && observation.revision >= max(restoreRevision, userEdits[id, default: 0])
    }

    private func noteUserEdit(_ id: String) {
        observationRevision += 1
        userEdits[id] = observationRevision
    }

    private func savePlaybackChange(_ updated: [PlaybackPosition], id: String, changesRecency: Bool = true,
                                    watched: WatchedTransition? = nil) throws {
        var undo = state.undo
        if undo?.action.titleID == id {
            undo = nil
        } else if changesRecency {
            undo?.olderIDs.remove(id)
        }
        try save(updated, undo: undo, watched: watched)
    }

    private func markWatched(after checkpoint: PlaybackPosition) -> WatchedTransition? {
        guard let library, let episode = SeriesEpisodeIdentity(checkpoint: checkpoint) else { return nil }
        let before = library.episodeWatchValue(episode)
        guard before.watched != true else { return nil }
        return WatchedTransition(episode: episode, before: before, after: EpisodeWatchValue(watched: true, revision: UUID()),
                                 checkpoint: checkpoint)
    }

    private func recoverWatchedTransition() throws {
        guard let library else { return }
        let data: Data
        do { data = try Data(contentsOf: watchedJournal) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return }
        let saved = try JSONDecoder().decode(WatchedTransition.self, from: data)
        if SeriesEpisodeIdentity(checkpoint: saved.checkpoint) == saved.episode &&
            entries.first(where: { $0.id == saved.checkpoint.id }) == saved.checkpoint {
            try library.applyEpisodeWatch(saved.after, for: saved.episode, expecting: saved.before)
        }
        try FileManager.default.removeItem(at: watchedJournal)
    }

    private func save(_ updated: [PlaybackPosition], undo: UndoRecord?, watched: WatchedTransition? = nil) throws {
        try recoverWatchedTransition()
        let data = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let watched, let library {
            let oldData: Data?
            do { oldData = try Data(contentsOf: fileURL) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { oldData = nil }
            try JSONEncoder().encode(watched).write(to: watchedJournal, options: .atomic)
            try data.write(to: fileURL, options: .atomic)
            do {
                try library.applyEpisodeWatch(watched.after, for: watched.episode, expecting: watched.before)
            } catch {
                // Keep the journal if rollback fails so the on-disk transition can be reconciled.
                do {
                    if let oldData { try oldData.write(to: fileURL, options: .atomic) }
                    else { try FileManager.default.removeItem(at: fileURL) }
                    try? FileManager.default.removeItem(at: watchedJournal)
                } catch {
                    state = State(entries: updated, undo: undo)
                    throw error
                }
                throw error
            }
            try? FileManager.default.removeItem(at: watchedJournal)
        } else {
            try data.write(to: fileURL, options: .atomic)
        }
        state = State(entries: updated, undo: undo)
    }
}
