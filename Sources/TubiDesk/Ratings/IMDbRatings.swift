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
            lineBytes: 1024,
            lineCount: 5_000_000,
            entries: 4_000_000
        )

        let expandedBytes: Int
        let lineBytes: Int
        let lineCount: Int
        let entries: Int
    }

    private let scores: [Int: UInt8]

    init(contentsOf url: URL) throws {
        guard let file = url.withUnsafeFileSystemRepresentation({ gzopen($0, "rb") }) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { gzclose(file) }

        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var parser = Parser(limits: .standard)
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

        init(limits: Limits) {
            self.limits = limits
        }

        mutating func consume(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) throws {
            guard bytes.count <= limits.expandedBytes - expandedBytes else { throw SourceError.invalidDataset }
            expandedBytes += bytes.count

            for byte in bytes {
                switch byte {
                case 0x0A:
                    if !previousWasCR { try finishLine() }
                    previousWasCR = false
                case 0x0D:
                    try finishLine()
                    previousWasCR = true
                default:
                    previousWasCR = false
                    guard line.count < limits.lineBytes else { throw SourceError.invalidDataset }
                    line.append(byte)
                }
            }
        }

        mutating func finish() throws -> [Int: UInt8] {
            if !line.isEmpty { try finishLine() }
            guard !scores.isEmpty else { throw SourceError.invalidDataset }
            return scores
        }

        private mutating func finishLine() throws {
            guard lineCount < limits.lineCount else { throw SourceError.invalidDataset }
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
            guard fields.count == 3, let id = IMDbTitleID.number(in: String(fields[0])),
                  let score = Double(fields[1]), (1...10).contains(score),
                  let votes = Int(fields[2]), votes > 0 else { return }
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

    init(file: URL, session: URLSession = URLSession(configuration: .ephemeral)) {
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
        let parsed = try IMDbRatings(contentsOf: candidate)
        if manager.fileExists(atPath: file.path(percentEncoded: false)) {
            _ = try manager.replaceItemAt(file, withItemAt: candidate)
        } else {
            try manager.moveItem(at: candidate, to: file)
        }
        ratings = parsed
    }
}
