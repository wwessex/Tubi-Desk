using System.Buffers.Binary;
using System.Globalization;
using System.IO.Compression;
using System.Text;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed class ImdbRatings(string file, HttpClient client)
{
    private const int Limit = 96 * 1024 * 1024;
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
                scores = await ReadAsync(stream, cancellation).ConfigureAwait(false);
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
            if (response.RequestMessage?.RequestUri != Source)
                throw new InvalidDataException("IMDb returned an unexpected dataset address.");
            var data = await HttpBodies.ReadAsync(response.Content, Limit, timeout.Token).ConfigureAwait(false);
            using var compressed = new MemoryStream(data, writable: false);
            var parsed = await ReadAsync(compressed, timeout.Token).ConfigureAwait(false);
            await AtomicFile.WriteAsync(file, data, timeout.Token).ConfigureAwait(false);
            scores = parsed;
        }
        finally { gate.Release(); }
    }

    public static async Task<Dictionary<long, byte>> ReadAsync(Stream compressed, CancellationToken cancellation)
    {
        if (!compressed.CanSeek || compressed.Length - compressed.Position < 18)
            throw new InvalidDataException("IMDb ratings require a complete gzip file.");
        long start = compressed.Position;
        compressed.Seek(-8, SeekOrigin.End);
        var footer = new byte[8];
        await compressed.ReadExactlyAsync(footer, cancellation).ConfigureAwait(false);
        uint expectedSize = BinaryPrimitives.ReadUInt32LittleEndian(footer.AsSpan(4));
        if (expectedSize is 0 or > Limit)
            throw new InvalidDataException("Invalid IMDb dataset size.");
        compressed.Position = start;
        await using var gzip = new GZipStream(compressed, CompressionMode.Decompress, leaveOpen: true);
        using var text = new MemoryStream();
        await HttpBodies.CopyBoundedAsync(gzip, text, Limit, cancellation).ConfigureAwait(false);
        if (text.Length != expectedSize || Crc32(text.GetBuffer().AsSpan(0, (int)text.Length)) != BinaryPrimitives.ReadUInt32LittleEndian(footer))
            throw new InvalidDataException("The IMDb dataset did not pass its checksum.");
        text.Position = 0;
        using var reader = new StreamReader(text, new UTF8Encoding(false, true));
        if (await reader.ReadLineAsync(cancellation).ConfigureAwait(false) != "tconst\taverageRating\tnumVotes")
            throw new InvalidDataException("Invalid IMDb ratings header.");

        var parsed = new Dictionary<long, byte>();
        while (await reader.ReadLineAsync(cancellation).ConfigureAwait(false) is { } line)
        {
            cancellation.ThrowIfCancellationRequested();
            string[] fields = line.Split('\t');
            if (fields.Length == 3 && LibraryBackup.ImdbNumber(fields[0]) is long id
                && double.TryParse(fields[1], NumberStyles.AllowDecimalPoint, CultureInfo.InvariantCulture, out double score)
                && score is >= 1 and <= 10 && long.TryParse(fields[2], CultureInfo.InvariantCulture, out long votes) && votes > 0)
                parsed[id] = (byte)Math.Round(score * 10, MidpointRounding.AwayFromZero);
        }
        return parsed.Count == 0 ? throw new InvalidDataException("IMDb ratings contain no valid records.") : parsed;
    }
    private static readonly uint[] CrcTable = Enumerable.Range(0, 256).Select(value =>
    {
        uint remainder = (uint)value;
        for (int bit = 0; bit < 8; bit++)
            remainder = (remainder >> 1) ^ ((remainder & 1) == 0 ? 0u : 0xedb88320u);
        return remainder;
    }).ToArray();

    private static uint Crc32(ReadOnlySpan<byte> data)
    {
        uint crc = uint.MaxValue;
        foreach (byte value in data)
            crc = CrcTable[(crc ^ value) & 0xff] ^ (crc >> 8);
        return ~crc;
    }
}
