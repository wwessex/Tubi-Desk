import Foundation
import SwiftData

struct SeriesEpisodeIdentity: Codable, Equatable, Sendable {
    let episodeID: String
    let seriesID: String

    init?(_ result: TubiSeriesCatalogue.EpisodeResult) {
        guard case .verified(let page, let details) = result, !details.isUnavailable else { return nil }
        self.init(page: page, parent: details.episode?.seriesID)
    }

    init?(checkpoint: PlaybackPosition) {
        guard checkpoint.isValid, let page = TubiSite.titlePage(for: checkpoint.url) else { return nil }
        self.init(page: page, parent: checkpoint.episode?.seriesID)
    }

    private init?(page: TubiSite.TitlePage, parent: String?) {
        guard page.kind == .episode,
              let canonical = TubiSite.titlePage(for: page.url), canonical.kind == .episode, canonical.id == page.id,
              let seriesID = parent.flatMap(TubiSeriesCatalogue.normaliseSeriesID) else { return nil }
        episodeID = page.id
        self.seriesID = seriesID
    }

    func matchesCheckpoint(_ position: PlaybackPosition) -> Bool {
        position.id == episodeID && position.isValid &&
            (position.episode?.seriesID == nil || position.episode?.seriesID == seriesID)
    }

    func matchesCompletion(_ position: PlaybackPosition) -> Bool {
        position.completion != nil && matchesCheckpoint(position)
    }
}

struct EpisodeWatchValue: Codable, Equatable, Sendable {
    let watched: Bool?
    let revision: UUID?
}

@Model
final class SeriesEpisodeWatch {
    @Attribute(.unique) private(set) var episodeID: String
    private(set) var seriesID: String
    var isWatched: Bool
    var revision: UUID?

    init(episode: SeriesEpisodeIdentity, watched: Bool) {
        episodeID = episode.episodeID
        seriesID = episode.seriesID
        isWatched = watched
    }
}
