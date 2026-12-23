using System.Buffers.Binary;
using System.Globalization;
using System.IO.Compression;
using System.Runtime.CompilerServices;
using TubiDesk.Core;

[assembly: InternalsVisibleTo("TubiDesk.Integration.Tests")]

namespace TubiDesk.Infrastructure;

public sealed class ImdbRatings(string file, HttpClient client)
{
    internal sealed record Limits(int SourceBytes = 96 * 1024 * 1024, int ExpandedBytes = 96 * 1024 * 1024,
        int RowBytes = 256, int Rows = 5_000_000, int Entries = 3_000_000, int MinimumDownload = 1_000_000);

    internal Limits Bounds { get; init; } = new();
    private static readonly Uri Source = new("https://datasets.imdbws.com/title.ratings.tsv.gz");
    private readonly SemaphoreSlim gate = new(1);
    private volatile Dictionary<long, byte> scores = [];
    private DateTimeOffset lastAttempt = DateTimeOffset.MinValue;
    public DateTimeOffset? LastUpdated => File.Exists(file) ? File.GetLastWriteTimeUtc(file) : null;

    public double? Score(string? imdbId) => LibraryBackup.ImdbNumber(imdbId) is long id && scores.TryGetValue(id, out byte score)
        ? score / 10d : null;

    public async Task LoadAsync(CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            if (File.Exists(file) && scores.Count == 0)
            {
                await using var stream = File.OpenRead(file);
                scores = await ParseAsync(stream, Bounds, false, cancellation).ConfigureAwait(false);
            }
        }
        finally { gate.Release(); }
    }

    public async Task RefreshAsync(bool force, CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            var now = DateTimeOffset.UtcNow;
            if (!force && ((LastUpdated is { } last && now - last < TimeSpan.FromDays(1) && scores.Count > 0)
                || now - lastAttempt < TimeSpan.FromMinutes(15)))
                return;
            lastAttempt = now;
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
            timeout.CancelAfter(TimeSpan.FromMinutes(2));
            using var response = await client.GetAsync(Source, HttpCompletionOption.ResponseHeadersRead, timeout.Token)
                .ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            if (response.StatusCode != System.Net.HttpStatusCode.OK || response.RequestMessage?.RequestUri != Source)
                throw new InvalidDataException("Unexpected IMDb dataset response.");
            long? length = response.Content.Headers.ContentLength;
            if (length > Bounds.SourceBytes)
                throw new InvalidDataException("The IMDb download is too large.");

            Dictionary<long, byte>? candidate = null;
            await AtomicFile.WriteAsync(file, async temporary =>
            {
                await using var body = await response.Content.ReadAsStreamAsync(timeout.Token).ConfigureAwait(false);
                await HttpBodies.CopyBoundedAsync(body, temporary, Bounds.SourceBytes, timeout.Token).ConfigureAwait(false);
                if (length.HasValue && temporary.Position != length)
                    throw new InvalidDataException("The IMDb download is incomplete.");
                temporary.Position = 0;
                candidate = await ParseAsync(temporary, Bounds, true, timeout.Token).ConfigureAwait(false);
                if (candidate.Count < Bounds.MinimumDownload ||
                    candidate.Count * 10 < 9 * await InstalledCountAsync(timeout.Token).ConfigureAwait(false))
                    throw new InvalidDataException("The IMDb download contains too few ratings.");
            }, timeout.Token).ConfigureAwait(false);
            // Publish only after the validated file has replaced the previous cache.
            scores = candidate!;
        }
        finally { gate.Release(); }
    }

    private async Task<int> InstalledCountAsync(CancellationToken cancellation)
    {
        if (scores.Count != 0)
            return scores.Count;
        try
        {
            await using var installed = File.OpenRead(file);
            return (await ParseAsync(installed, Bounds, false, cancellation).ConfigureAwait(false)).Count;
        }
        catch (FileNotFoundException) { return 0; }
        catch (InvalidDataException) { return 0; } // A corrupt cache has no reliable count. Preserve other I/O errors.
    }

    public static Task<Dictionary<long, byte>> ReadAsync(Stream compressed, CancellationToken cancellation) =>
        ParseAsync(compressed, new Limits(), false, cancellation);

    internal static async Task<Dictionary<long, byte>> ParseAsync(Stream compressed, Limits limits,
        bool download, CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        if (!compressed.CanSeek || compressed.Length - compressed.Position < 18 ||
            compressed.Length - compressed.Position > limits.SourceBytes)
            throw new InvalidDataException("Invalid IMDb gzip file size.");
        long start = compressed.Position;
        compressed.Seek(-8, SeekOrigin.End);
        var footer = new byte[8];
        await compressed.ReadExactlyAsync(footer, cancellation).ConfigureAwait(false);
        uint expectedSize = BinaryPrimitives.ReadUInt32LittleEndian(footer.AsSpan(4));
        if (expectedSize == 0 || expectedSize > limits.ExpandedBytes)
            throw new InvalidDataException("Invalid IMDb dataset size.");
        compressed.Position = start;
        await using var gzip = new GZipStream(compressed, CompressionMode.Decompress, leaveOpen: true);
        var parser = new Parser(limits, download);
        byte[] buffer = new byte[65_536];
        uint crc = uint.MaxValue;
        int total = 0;
        while (true)
        {
            int read = await gzip.ReadAsync(buffer, cancellation).ConfigureAwait(false);
            if (read == 0) break;
            total += read;
            if (total > expectedSize)
                throw new InvalidDataException("Invalid IMDb dataset size.");
            crc = UpdateCrc(crc, buffer.AsSpan(0, read));
            parser.Consume(buffer.AsSpan(0, read));
        }
        if (total != expectedSize || ~crc != BinaryPrimitives.ReadUInt32LittleEndian(footer))
            throw new InvalidDataException("The IMDb dataset did not pass its checksum.");
        return parser.Finish();
    }

    private static readonly uint[] CrcTable = Enumerable.Range(0, 256).Select(value =>
    {
        uint remainder = (uint)value;
        for (int bit = 0; bit < 8; bit++)
            remainder = (remainder >> 1) ^ ((remainder & 1) == 0 ? 0u : 0xedb88320u);
        return remainder;
    }).ToArray();

    private static uint UpdateCrc(uint crc, ReadOnlySpan<byte> data)
    {
        foreach (byte value in data)
            crc = CrcTable[(crc ^ value) & 0xff] ^ (crc >> 8);
        return crc;
    }

    internal sealed class Parser(Limits limits, bool download)
    {
        private readonly Dictionary<long, byte> parsed = [];
        // A UTF-8 newline may begin immediately after a full row and span reads.
        private readonly byte[] row = new byte[limits.RowBytes + 2];
        private int used, rows;
        private bool afterCr, header, incomplete;

        internal void Consume(ReadOnlySpan<byte> bytes)
        {
            foreach (byte b in bytes)
            {
                bool followsCr = afterCr;
                afterCr = b == 13;
                if (b == 10 && followsCr) continue;
                if (b is >= 10 and <= 13)
                    EndRow();
                else if (b == 0x85 && used >= 1 && row[used - 1] == 0xc2)
                {
                    used--;
                    EndRow();
                }
                else if (b is 0xa8 or 0xa9 && used >= 2 && row[used - 2] == 0xe2 && row[used - 1] == 0x80)
                {
                    used -= 2;
                    EndRow();
                }
                else
                {
                    if (used == row.Length) throw new InvalidDataException("IMDb row too long.");
                    row[used++] = b;
                }
            }
        }

        internal Dictionary<long, byte> Finish()
        {
            if (used > 0) EndRow();
            if (incomplete || parsed.Count == 0)
                throw new InvalidDataException("Incomplete IMDb ratings.");
            return parsed;
        }

        private void EndRow()
        {
            if (++rows > limits.Rows || used > limits.RowBytes)
                throw new InvalidDataException("IMDb row limit exceeded.");
            ReadOnlySpan<byte> line = row.AsSpan(0, used);
            used = 0;
            if (line.IsEmpty) return;
            if (!header)
            {
                if (line.StartsWith("\uFEFF"u8)) line = line[3..];
                if (!line.SequenceEqual("tconst\taverageRating\tnumVotes"u8))
                    throw new InvalidDataException("Invalid IMDb ratings header.");
                header = true;
                return;
            }

            int first = line.IndexOf((byte)'\t');
            int second = line.LastIndexOf((byte)'\t');
            if (first < 9 || second <= first || !line.StartsWith("tt"u8)
                || !long.TryParse(line[2..first], NumberStyles.None, CultureInfo.InvariantCulture, out long id) || id <= 0
                || !double.TryParse(line[(first + 1)..second], NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out double score)
                || !long.TryParse(line[(second + 1)..], NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out long votes)
                || line.Contains((byte)0))
            {
                if (download || !System.Text.Unicode.Utf8.IsValid(line))
                    throw new InvalidDataException("Malformed IMDb record.");
                incomplete = true;
                return;
            }
            incomplete = false;
            if (!(score is >= 1 and <= 10) || votes <= 0) return;
            if (parsed.Count >= limits.Entries && !parsed.ContainsKey(id))
                throw new InvalidDataException("Too many IMDb ratings.");
            // Avoid successive large dictionary resizes only after observing substantial real data.
            if (parsed.Count == 100_000)
                parsed.EnsureCapacity(Math.Min(1_800_000, limits.Entries));
            parsed[id] = (byte)Math.Round(score * 10, MidpointRounding.AwayFromZero);
        }
    }
}
