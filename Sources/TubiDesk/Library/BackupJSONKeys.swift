import Foundation

enum BackupJSONKeys {
    private static let progressFields = Set(["positionSeconds", "durationSeconds", "releaseYear"].map { Data($0.utf8) })
    private static let episodeFields = Set(["seasonNumber", "episodeNumber"].map { Data($0.utf8) })

    // Match the portable JSON reader's checks for syntax that Foundation permits after typed decoding.
    static func validate(_ data: Data, includesProgress: Bool) throws {
        guard !data.contains(0) else { throw LibraryBackupError.invalidBackup }
        try data.withUnsafeBytes { bytes in
            let decoder = JSONDecoder()
            var objects: [Set<Data>] = []
            var depth = 0
            var progressDepth: Int?
            var index = 0

            func skipWhitespace() {
                while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
            }

            while index < bytes.count {
                let token = bytes[index]
                index += 1
                switch token {
                case 0x7B: // {
                    depth += 1
                    objects.append([])
                case 0x7D: // }
                    depth -= 1
                    _ = objects.popLast()
                case 0x5B: depth += 1 // [
                case 0x5D: // ]
                    if progressDepth == depth { progressDepth = nil }
                    depth -= 1
                case 0x2C: // ,
                    skipWhitespace()
                    if index < bytes.count, bytes[index] == 0x7D || bytes[index] == 0x5D {
                        throw LibraryBackupError.invalidBackup
                    }
                case 0x22: // "
                    let start = index
                    var hasEscape = false
                    while index < bytes.count, bytes[index] != 0x22 {
                        if bytes[index] == 0x5C {
                            hasEscape = true
                            index += 1
                        }
                        index += 1
                    }
                    guard index < bytes.count else { throw LibraryBackupError.invalidBackup }
                    let end = index
                    index += 1
                    skipWhitespace()
                    guard index < bytes.count, bytes[index] == 0x3A, !objects.isEmpty else { continue }
                    let key: Data
                    if hasEscape {
                        let decoded = try decoder.decode(String.self, from: Data(bytes[(start - 1)...end]))
                        key = Data(decoded.utf8)
                    } else {
                        key = Data(bytes[start..<end])
                    }
                    guard objects[objects.count - 1].insert(key).inserted else {
                        throw LibraryBackupError.invalidBackup
                    }
                    if includesProgress, depth == 1, key == Data("continueWatching".utf8) {
                        progressDepth = depth + 1
                    }
                    // Foundation also accepts whole decimals and exponents as Int values.
                    let isProgressInteger = progressDepth.map {
                        (depth == $0 + 1 && progressFields.contains(key)) || (depth == $0 + 2 && episodeFields.contains(key))
                    } ?? false
                    if isProgressInteger || (includesProgress && depth == 1 && key == Data("version".utf8)) {
                        index += 1
                        skipWhitespace()
                        if index < bytes.count, bytes[index] == 0x2D { index += 1 }
                        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
                        if index < bytes.count, [0x2E, 0x45, 0x65].contains(bytes[index]) {
                            throw LibraryBackupError.invalidBackup
                        }
                    }
                default: break
                }
            }
        }
    }
}
