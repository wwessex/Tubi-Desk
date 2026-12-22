import Foundation
import Testing
import zlib
@testable import TubiDesk

struct IMDbRatingsTests {
    private static let header = "tconst\taverageRating\tnumVotes"
    private static let firstRow = "tt1048146\t4.9\t250"
    private static let secondRow = "tt11649338\t5.8\t9500"

    @Test(arguments: [false, true])
    func readsPlainAndGzipRowsAcrossChunks(compressed: Bool) throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(component: compressed ? "ratings.tsv.gz" : "ratings.tsv")

        var dataset = Data("\(Self.header)\r\n".utf8)
        // Start the first data row just before the decoder's 64 KiB buffer ends.
        dataset.append(Data(repeating: 0x0A, count: 64 * 1024 - 5 - dataset.count))
        dataset.append(contentsOf: "\(Self.firstRow)\r\n".utf8)
        // Put CR and LF in separate buffers, then finish with an unterminated row.
        dataset.append(Data(repeating: 0x0A, count: 2 * 64 * 1024 - 1 - dataset.count))
        dataset.append(contentsOf: "\r\n\(Self.secondRow)".utf8)
        if compressed {
            try writeGzip(dataset, to: file)
        } else {
            try dataset.write(to: file)
        }

        let ratings = try IMDbRatings(contentsOf: file)
        #expect(ratings["tt1048146"] == 4.9)
        #expect(ratings["tt11649338"] == 5.8)
    }

    @Test
    func enforcesLimitsWhileKeepingValidRowsAndDuplicateHandling() throws {
        let dataset = Data("\(Self.header)\r\n\(Self.firstRow)\r\n\(Self.secondRow)".utf8)
        let maxLineLength = Self.header.utf8.count
        let limits = IMDbRatings.Limits(expandedBytes: dataset.count, lineBytes: maxLineLength, lineCount: 3, entries: 2)
        let ratings = try IMDbRatings(data: dataset, limits: limits)
        #expect(ratings["tt11649338"] == 5.8)

        let exceededLimits = [
            IMDbRatings.Limits(expandedBytes: dataset.count - 1, lineBytes: maxLineLength, lineCount: 3, entries: 2),
            IMDbRatings.Limits(expandedBytes: dataset.count, lineBytes: maxLineLength - 1, lineCount: 3, entries: 2),
            IMDbRatings.Limits(expandedBytes: dataset.count, lineBytes: maxLineLength, lineCount: 2, entries: 2),
            IMDbRatings.Limits(expandedBytes: dataset.count, lineBytes: maxLineLength, lineCount: 3, entries: 1)
        ]
        for limit in exceededLimits {
            #expect(throws: IMDbRatings.SourceError.self) {
                try IMDbRatings(data: dataset, limits: limit)
            }
        }

        let duplicateUpdate = Data("\(Self.header)\n\(Self.firstRow)\ninvalid\ntt1048146\t6.1\t300\n".utf8)
        let oneEntry = IMDbRatings.Limits(expandedBytes: 256, lineBytes: maxLineLength, lineCount: 4, entries: 1)
        #expect(try IMDbRatings(data: duplicateUpdate, limits: oneEntry)["tt1048146"] == 6.1)
    }

    @Test
    func rejectedRefreshPreservesCachedFileAndLoadedRatings() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = folder.appending(component: "cache", directoryHint: .isDirectory)
        let installed = cache.appending(component: "ratings.dataset")
        let initial = folder.appending(component: "initial.tsv")
        let incoming = folder.appending(component: "incoming.tsv.gz")
        let original = Data("\(Self.header)\n\(Self.firstRow)\n".utf8)
        try original.write(to: initial)

        let source = IMDbRatingsSource(file: installed, minimumDownloadCount: 1)
        try await source.installDataset(from: initial)
        #expect(try await source.score(for: "tt1048146") == 4.9)

        // Include a valid rating before the out-of-bounds row to catch partial replacement.
        let oversizedLine = String(repeating: "x", count: IMDbRatings.Limits.standard.lineBytes + 1)
        try writeGzip(Data("\(Self.header)\n\(Self.secondRow)\n\(oversizedLine)\n".utf8), to: incoming)
        await #expect(throws: IMDbRatings.SourceError.self) {
            try await source.installDataset(from: incoming)
        }

        #expect(try Data(contentsOf: installed) == original)
        #expect(try await source.score(for: "tt1048146") == 4.9)
        #expect(try await source.score(for: "tt11649338") == nil)
        let reloaded = IMDbRatingsSource(file: installed)
        #expect(try await reloaded.score(for: "tt1048146") == 4.9)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path) == ["ratings.dataset"])

        try writeGzip(Data("\(Self.header)\n\(Self.secondRow)\n".utf8), to: incoming)
        try await source.installDataset(from: incoming)
        #expect(try await source.score(for: "tt1048146") == nil)
        #expect(try await source.score(for: "tt11649338") == 5.8)
        let refreshed = IMDbRatingsSource(file: installed)
        #expect(try await refreshed.score(for: "tt11649338") == 5.8)
    }

    @Test
    func rejectsTruncatedGzipAfterReadingRows() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(component: "ratings.tsv.gz")
        try writeGzip(Data("\(Self.header)\n\(Self.firstRow)\n".utf8), to: file)
        let compressed = try Data(contentsOf: file)
        try Data(compressed.dropLast(4)).write(to: file)
        #expect(throws: IMDbRatings.SourceError.self) { try IMDbRatings(contentsOf: file) }
    }

    @Test
    func productionLimitsCountBytesAndLogicalRows() throws {
        let limits = IMDbRatings.Limits.standard
        #expect(IMDbRatings.maximumFileBytes == 96 * 1024 * 1024)
        #expect(limits.expandedBytes == IMDbRatings.maximumFileBytes)
        #expect(limits.lineBytes == 256)
        #expect(limits.lineCount == 5_000_000)
        #expect(limits.entries == 3_000_000)
        let prefix = "\(Self.header)\r\n\(Self.firstRow)\n"
        let row = String(repeating: "é", count: 128)
        let data = Data((prefix + row + "\u{2028}" + Self.secondRow).utf8)
        let exact = IMDbRatings.Limits(expandedBytes: data.count, lineBytes: 256, lineCount: 4, entries: 2)
        #expect(try IMDbRatings(data: data, limits: exact)["tt11649338"] == 5.8)
        #expect(throws: IMDbRatings.SourceError.self) {
            try IMDbRatings(data: Data((prefix + row + "x\u{2029}" + Self.secondRow).utf8))
        }
    }

    @Test(arguments: [false, true])
    func handlesEveryNewlineAcrossReadBoundaries(compressed: Bool) throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(component: "rows")
        for separator in ["\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}", "\r\n"] {
            for split in 1...max(1, separator.utf8.count - 1) {
                let padding = 64 * 1024 - split - Self.header.utf8.count
                var data = Data(repeating: 0x0A, count: padding)
                data.append(contentsOf: "\(Self.header)\(separator)\(Self.firstRow)\(separator)\(Self.secondRow)".utf8)
                if compressed { try writeGzip(data, to: file) } else { try data.write(to: file) }
                let parsed = try IMDbRatings(contentsOf: file)
                #expect(parsed["tt1048146"] == 4.9)
                #expect(parsed["tt11649338"] == 5.8)
            }
        }
    }

    @Test
    func rejectsIncompleteLastRecordEvenBeforeBlankLines() throws {
        let prefix = "\(Self.header)\n\(Self.firstRow)\n"
        for tail in ["tt116", "tt11649338\t", "tt11649338\t5.8", "tt11649338\t5.8\t", "tt11649338\t\t1", "tt11649338\t5.8\t+"] {
            for ending in ["", "\r\n\n", "\u{2028}"] {
                #expect(throws: IMDbRatings.SourceError.self) {
                    try IMDbRatings(data: Data((prefix + tail + ending).utf8))
                }
            }
        }
        #expect(try IMDbRatings(data: Data((prefix + Self.secondRow).utf8))["tt11649338"] == 5.8)
    }

    @Test(arguments: [false, true])
    func protectsLoadedAndColdCachesAgainstReducedDownloads(loaded: Bool) async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let installed = folder.appending(component: "installed")
        let incoming = folder.appending(component: "incoming")
        func dataset(_ count: Int) -> String {
            Self.header + "\n" + (1...count).map { "tt\(1000000 + $0)\t7.2\t10" }.joined(separator: "\n")
        }
        let original = Data(dataset(10).utf8)
        try original.write(to: installed)
        let source = IMDbRatingsSource(file: installed, minimumDownloadCount: 2)
        if loaded { #expect(try await source.score(for: "tt1000010") == 7.2) }
        for bad in [dataset(8), dataset(8) + "\ntt1000001\t9.9\t2", dataset(10) + "\ntt1000011\t",
                    dataset(10) + "\ntt1000011\t\n" + Self.firstRow] {
            try writeGzip(Data(bad.utf8), to: incoming)
            await #expect(throws: IMDbRatings.SourceError.self) { try await source.installDataset(from: incoming) }
            #expect(try Data(contentsOf: installed) == original)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        }
        #expect(try await source.score(for: "tt1000010") == 7.2)
        try writeGzip(Data(dataset(9).utf8), to: incoming)
        try await source.installDataset(from: incoming)
        #expect(try await source.score(for: "tt1000010") == nil)
        #expect(try await IMDbRatingsSource(file: installed).score(for: "tt1000009") == 7.2)
    }

    @Test
    func downloadFloorDoesNotBlockSmallCachesOrRecovery() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(component: "installed")
        let input = folder.appending(component: "input")
        let small = Data("\(Self.header)\n\(Self.firstRow)".utf8)
        try small.write(to: input)
        let source = IMDbRatingsSource(file: file)
        await #expect(throws: IMDbRatings.SourceError.self) { try await source.installDataset(from: input) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
        try small.write(to: file)
        #expect(try await source.score(for: "tt1048146") == 4.9)
        try Data("invalid".utf8).write(to: file)
        let recovery = IMDbRatingsSource(file: file, minimumDownloadCount: 1)
        try await recovery.installDataset(from: input)
        #expect(try await recovery.score(for: "tt1048146") == 4.9)
    }

    @Test
    func failedGzipAndOversizedSourceKeepInstalledRatings() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(component: "installed")
        let incoming = folder.appending(component: "incoming")
        let original = Data("\(Self.header)\n\(Self.firstRow)".utf8)
        try original.write(to: file)
        let source = IMDbRatingsSource(file: file, minimumDownloadCount: 1)
        #expect(try await source.score(for: "tt1048146") == 4.9)
        try writeGzip(Data("\(Self.header)\n\(Self.secondRow)".utf8), to: incoming)
        let compressed = try Data(contentsOf: incoming)
        for length in [compressed.count - 1, compressed.count / 2, IMDbRatings.maximumFileBytes + 1] {
            try compressed.write(to: incoming)
            let handle = try FileHandle(forWritingTo: incoming)
            try handle.truncate(atOffset: UInt64(length))
            try handle.close()
            await #expect(throws: IMDbRatings.SourceError.self) { try await source.installDataset(from: incoming) }
            #expect(try Data(contentsOf: file) == original)
            #expect(try await source.score(for: "tt1048146") == 4.9)
            #expect(try await source.score(for: "tt11649338") == nil)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    private func writeGzip(_ data: Data, to url: URL) throws {
        guard let file = url.withUnsafeFileSystemRepresentation({ gzopen($0, "wb") }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let count = data.withUnsafeBytes { gzwrite(file, $0.baseAddress, UInt32($0.count)) }
        let status = gzclose(file)
        guard count == data.count, status == Z_OK else { throw CocoaError(.fileWriteUnknown) }
    }
}
