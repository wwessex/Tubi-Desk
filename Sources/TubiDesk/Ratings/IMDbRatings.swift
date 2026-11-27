import Foundation
import zlib

enum IMDbTitleID {
    static func number(in id: String) -> Int? {
        guard id.hasPrefix("tt"), id.count >= 9 else { return nil }
        let digits = id.dropFirst(2)
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(digits), value > 0 else { return nil }
        return value
    }
}

struct IMDbRatings {
    private let scores: [Int: UInt8]

    init(contentsOf url: URL) throws {
        guard let file = url.withUnsafeFileSystemRepresentation({ gzopen($0, "rb") }) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { gzclose(file) }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var data = Data()
        while true {
            let count = buffer.withUnsafeMutableBytes { gzread(file, $0.baseAddress, UInt32($0.count)) }
            guard count >= 0, data.count + Int(count) <= 96 * 1024 * 1024 else {
                throw SourceError.invalidDataset
            }
            if count == 0 {
                var error: Int32 = 0
                _ = gzerror(file, &error)
                guard error == Z_OK || error == Z_STREAM_END else { throw SourceError.invalidDataset }
                break
            }
            data.append(contentsOf: buffer.prefix(Int(count)))
        }
        try self.init(data: data)
    }

    init(data: Data) throws {
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        guard lines.first == "tconst\taverageRating\tnumVotes" else { throw SourceError.invalidDataset }
        var scores: [Int: UInt8] = [:]
        scores.reserveCapacity(lines.count)
        for line in lines.dropFirst() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3, let id = IMDbTitleID.number(in: String(fields[0])),
                  let score = Double(fields[1]), (1...10).contains(score),
                  let votes = Int(fields[2]), votes > 0 else { continue }
            scores[id] = UInt8((score * 10).rounded())
        }
        guard !scores.isEmpty else { throw SourceError.invalidDataset }
        self.scores = scores
    }

    subscript(id: String) -> Double? {
        IMDbTitleID.number(in: id).flatMap { scores[$0] }.map { Double($0) / 10 }
    }

    enum SourceError: LocalizedError {
        case invalidDataset

        var errorDescription: String? { "Choose IMDb’s title.ratings.tsv.gz or title.ratings.tsv file." }
    }
}

actor IMDbRatingsSource {
    let file: URL
    private var ratings: IMDbRatings?

    init(file: URL) { self.file = file }

    func score(for id: String) throws -> Double? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        if ratings == nil { ratings = try IMDbRatings(contentsOf: file) }
        return ratings?[id]
    }

    func importData(from source: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        guard let fileSize = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...96 * 1024 * 1024).contains(fileSize) else { throw IMDbRatings.SourceError.invalidDataset }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let candidate = file.deletingLastPathComponent().appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: candidate) }
        try data.write(to: candidate, options: .atomic)
        let parsed = try IMDbRatings(contentsOf: candidate)
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try FileManager.default.replaceItemAt(file, withItemAt: candidate)
        } else {
            try FileManager.default.moveItem(at: candidate, to: file)
        }
        ratings = parsed
    }

    func remove() throws {
        try FileManager.default.removeItem(at: file)
        ratings = nil
    }
}
