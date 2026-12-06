import Foundation
import SwiftData

struct ViewingDiaryRecord: Codable, Equatable, Sendable {
    let id: UUID
    let titleID: String
    let name: String
    let url: URL
    let releaseYear: Int?
    let watchedOn: Date
}

@Model
final class ViewingDiaryEntry {
    @Attribute(.unique) private(set) var id: UUID
    private var titleID: String
    private var name: String
    private(set) var url: URL
    private var releaseYear: Int?
    private(set) var watchedOn: Date

    var displayName: String { SavedTitle.displayNameWithYear(name: name, releaseYear: releaseYear) }

    var record: ViewingDiaryRecord {
        ViewingDiaryRecord(
            id: id, titleID: titleID, name: name, url: url, releaseYear: releaseYear, watchedOn: watchedOn
        )
    }

    init(record: ViewingDiaryRecord) {
        id = record.id
        titleID = record.titleID
        name = record.name
        url = record.url
        releaseYear = record.releaseYear
        watchedOn = record.watchedOn
    }
}
