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
    static let maximumFileBytes = 96 * 1024 * 1024

    struct Limits {
        // Leave room for the official dataset to grow while bounding parser memory.
        static let standard = Self(
            expandedBytes: IMDbRatings.maximumFileBytes,
            lineBytes: 256,
            lineCount: 5_000_000,
            entries: 3_000_000
        )

        let expandedBytes: Int
        let lineBytes: Int
        let lineCount: Int
        let entries: Int
    }

    private let scores: [Int: UInt8]

    fileprivate var count: Int { scores.count }

    init(contentsOf url: URL, requireCompleteRows: Bool = false) throws {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...Self.maximumFileBytes).contains(size) else { throw SourceError.invalidDataset }
        guard let file = url.withUnsafeFileSystemRepresentation({ gzopen($0, "rb") }) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { gzclose(file) }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var parser = Parser(limits: .standard, requireCompleteRows: requireCompleteRows)
        while true {
            let count = buffer.withUnsafeMutableBytes { gzread(file, $0.baseAddress, UInt32($0.count)) }
            guard count >= 0 else { throw SourceError.invalidDataset }
            if count == 0 {
                var error: Int32 = 0
                _ = gzerror(file, &error)
                guard error == Z_OK || error == Z_STREAM_END else { throw SourceError.invalidDataset }
                break
            }
            try buffer.withUnsafeBufferPointer { try parser.consume($0.prefix(Int(count))) }
        }
        scores = try parser.finish()
    }

    init(data: Data, limits: Limits = .standard) throws {
        var parser = Parser(limits: limits)
        try data.withUnsafeBytes { try parser.consume($0.bindMemory(to: UInt8.self)[...]) }
        scores = try parser.finish()
    }

    private struct Parser {
        let limits: Limits
        private var expandedBytes = 0
        private var lineCount = 0
        private var line: [UInt8] = []
        private var previousWasCR = false
        private var hasHeader = false
        private var scores: [Int: UInt8] = [:]

        private let requireCompleteRows: Bool
        private var incompleteLastRow = false

        init(limits: Limits, requireCompleteRows: Bool = false) {
            self.requireCompleteRows = requireCompleteRows
            self.limits = limits
        }

        mutating func consume(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) throws {
            guard bytes.count <= limits.expandedBytes - expandedBytes else { throw SourceError.invalidDataset }
            expandedBytes += bytes.count

            for byte in bytes {
                let followsCR = previousWasCR
                previousWasCR = byte == 0x0D
                switch byte {
                case 0x0A where followsCR:
                    continue
                case 0x0A...0x0D:
                    try finishLine()
                // Keep partial UTF-8 separators across reads, including at the row limit.
                case 0x85 where line.last == 0xC2:
                    line.removeLast()
                    try finishLine()
                case 0xA8, 0xA9:
                    if line.suffix(2).elementsEqual([0xE2, 0x80]) {
                        line.removeLast(2)
                        try finishLine()
                    } else {
                        try append(byte)
                    }
                default:
                    try append(byte)
                }
            }
        }

        private mutating func append(_ byte: UInt8) throws {
            // At most two bytes can be pending before a separator is recognised.
            guard line.count < limits.lineBytes + 2 else { throw SourceError.invalidDataset }
            line.append(byte)
        }

        mutating func finish() throws -> [Int: UInt8] {
            if !line.isEmpty { try finishLine() }
            guard !incompleteLastRow, !scores.isEmpty else { throw SourceError.invalidDataset }
            return scores
        }

        private mutating func finishLine() throws {
            guard lineCount < limits.lineCount, line.count <= limits.lineBytes else { throw SourceError.invalidDataset }
            lineCount += 1
            guard !line.isEmpty else { return }

            let text = String(decoding: line, as: UTF8.self)
            line.removeAll(keepingCapacity: true)
            if !hasHeader {
                guard text == "tconst\taverageRating\tnumVotes" else { throw SourceError.invalidDataset }
                hasHeader = true
                return
            }

            let fields = text.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            // A complete record may omit its newline. Blank lines must not hide
            // an incomplete tail. Downloaded rows must be well formed throughout.
            guard fields.count == 3, let id = IMDbTitleID.number(in: String(fields[0])),
                  let score = Double(fields[1]), let votes = Int(fields[2]) else {
                if requireCompleteRows { throw SourceError.invalidDataset }
                incompleteLastRow = true
                return
            }
            incompleteLastRow = false
            guard (1...10).contains(score), votes > 0 else { return }
            guard scores.count < limits.entries || scores[id] != nil else { throw SourceError.invalidDataset }
            scores[id] = UInt8((score * 10).rounded())
        }
    }

    subscript(id: String) -> Double? {
        IMDbTitleID.number(in: id).flatMap { scores[$0] }.map { Double($0) / 10 }
    }

    enum SourceError: LocalizedError {
        case invalidDataset, downloadFailed

        var errorDescription: String? {
            switch self {
            case .invalidDataset: String(localized: "IMDb’s ratings file is invalid.")
            case .downloadFailed: String(localized: "IMDb ratings could not be downloaded. Try again later.")
            }
        }
    }
}

actor IMDbRatingsSource {
    let file: URL
    private let session: URLSession
    private var ratings: IMDbRatings?
    private let minimumDownloadCount: Int

    // The official feed had 1.75 million titles in December 2026. Keep this
    // plausibility check separate from parsing small local and legacy caches.
    init(file: URL, session: URLSession = URLSession(configuration: .ephemeral),
         minimumDownloadCount: Int = 1_000_000) {
        self.minimumDownloadCount = minimumDownloadCount
        self.file = file
        self.session = session
    }

    func score(for id: String) throws -> Double? {
        if ratings == nil {
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
            ratings = try IMDbRatings(contentsOf: file)
        }
        return ratings?[id]
    }

    static let datasetURL = URL(string: "https://datasets.imdbws.com/title.ratings.tsv.gz")!

    func download() async throws {
        var request = URLRequest(url: Self.datasetURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("application/gzip, application/octet-stream", forHTTPHeaderField: "Accept")
        let (temporaryFile, response) = try await session.download(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.url == Self.datasetURL else { throw IMDbRatings.SourceError.downloadFailed }

        try installDataset(from: temporaryFile)
    }

    func installDataset(from source: URL) throws {
        let manager = FileManager.default
        guard let fileSize = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              (1...IMDbRatings.maximumFileBytes).contains(fileSize) else { throw IMDbRatings.SourceError.invalidDataset }
        let folder = file.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let candidate = folder.appending(component: UUID().uuidString)
        defer { try? manager.removeItem(at: candidate) }
        try manager.copyItem(at: source, to: candidate)
        let parsed = try IMDbRatings(contentsOf: candidate, requireCompleteRows: true)
        guard parsed.count >= minimumDownloadCount else { throw IMDbRatings.SourceError.invalidDataset }
        if manager.fileExists(atPath: file.path(percentEncoded: false)) {
            // Apply the same 10% maximum drop before the first lookup after launch.
            var previousCount = ratings?.count
            if previousCount == nil {
                do {
                    previousCount = try IMDbRatings(contentsOf: file).count
                } catch IMDbRatings.SourceError.invalidDataset {
                    // A corrupt dataset has no reliable count. Propagate other I/O errors.
                }
            }
            if let previousCount, parsed.count * 10 < previousCount * 9 {
                throw IMDbRatings.SourceError.invalidDataset
            }
            _ = try manager.replaceItemAt(file, withItemAt: candidate)
        } else {
            try manager.moveItem(at: candidate, to: file)
        }
        ratings = parsed
    }
}
