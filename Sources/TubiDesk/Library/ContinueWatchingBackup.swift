import Foundation

struct ContinueWatchingBackupEntry: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        case inProgress, finished, dismissed

        var completion: PlaybackPosition.Completion? {
            switch self {
            case .inProgress: nil
            case .finished: .finished
            case .dismissed: .dismissed
            }
        }
    }

    struct Episode: Codable, Equatable, Sendable {
        let seriesName: String?
        let seasonNumber: Int?
        let episodeNumber: Int?

        var isValid: Bool {
            (seriesName.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true)
                && (seasonNumber.map { (0...999).contains($0) } ?? true)
                && (episodeNumber.map { (1...9_999).contains($0) } ?? true)
        }
    }

    let titleID: String
    let url: URL
    let name: String
    let positionSeconds: Int
    let durationSeconds: Int
    let state: State
    let releaseYear: Int?
    let episode: Episode?

    init(_ position: PlaybackPosition) throws {
        guard let page = TubiSite.titlePage(for: position.url) else { throw LibraryBackupError.invalidBackup }
        titleID = page.id
        url = page.url
        name = position.name
        positionSeconds = position.seconds
        durationSeconds = position.duration
        state = switch position.completion {
        case nil: .inProgress
        case .finished: .finished
        case .dismissed: .dismissed
        }
        releaseYear = position.releaseYear
        episode = position.episode.map {
            Episode(seriesName: $0.seriesName, seasonNumber: $0.seasonNumber, episodeNumber: $0.episodeNumber)
        }
    }

    func playbackPosition() throws -> PlaybackPosition {
        guard let page = TubiSite.titlePage(for: url), page.id == titleID,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              releaseYear.map({ (1...9_999).contains($0) }) ?? true, episode?.isValid ?? true else {
            throw LibraryBackupError.invalidBackup
        }
        let details = episode.map {
            EpisodeDetails(seriesName: $0.seriesName, seasonNumber: $0.seasonNumber, episodeNumber: $0.episodeNumber, title: nil)
        }
        let position = PlaybackPosition(url: page.url, name: name, releaseYear: releaseYear, seconds: positionSeconds,
                                        duration: durationSeconds, episode: details, completion: state.completion)
        guard position.isValid else { throw LibraryBackupError.invalidBackup }
        return position
    }

    static func positions(_ entries: [Self]) throws -> [PlaybackPosition] {
        guard Set(entries.map(\.titleID)).count == entries.count else { throw LibraryBackupError.invalidBackup }
        return try entries.map { try $0.playbackPosition() }
    }
}

struct ContinueWatchingMergePlan: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        enum Outcome: Equatable, Sendable {
            case added, alreadyPresent, keptLocal, replacedPosition, appliedDismissal
        }

        let backup: PlaybackPosition
        let local: PlaybackPosition?
        let outcome: Outcome

        var canUseBackupPosition: Bool {
            guard let local else { return false }
            return local.completion == nil && backup.completion == nil
                && (local.seconds != backup.seconds || local.duration != backup.duration)
        }
    }

    let baseline: [PlaybackPosition]
    let result: [PlaybackPosition]
    let entries: [Entry]

    var hasChanges: Bool { result != baseline }

    init(local: [PlaybackPosition], incoming: [PlaybackPosition], useBackupPositions: Set<String>) throws {
        var indices: [String: Int] = [:]
        for (index, position) in local.enumerated() {
            guard indices.updateValue(index, forKey: position.id) == nil else { throw LibraryBackupError.invalidBackup }
        }

        var merged = local
        var entries: [Entry] = []
        for backup in incoming {
            guard let index = indices[backup.id] else {
                merged.append(backup)
                entries.append(Entry(backup: backup, local: nil, outcome: .added))
                continue
            }

            let destination = local[index]
            let outcome: Entry.Outcome
            switch (destination.completion, backup.completion) {
            case (nil, nil) where destination.seconds == backup.seconds && destination.duration == backup.duration:
                outcome = .alreadyPresent
            case (nil, nil) where useBackupPositions.contains(backup.id):
                merged[index] = PlaybackPosition(url: destination.url, name: destination.name, releaseYear: destination.releaseYear,
                                                 seconds: backup.seconds, duration: backup.duration, episode: destination.episode)
                outcome = .replacedPosition
            case (.finished, .dismissed):
                merged[index].completion = .dismissed
                outcome = .appliedDismissal
            case (.finished, .finished), (.dismissed, .dismissed):
                outcome = .alreadyPresent
            default:
                outcome = .keptLocal
            }
            entries.append(Entry(backup: backup, local: destination, outcome: outcome))
        }
        baseline = local
        result = merged
        self.entries = entries
    }
}
