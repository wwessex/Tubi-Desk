using System.IO.Compression;
using System.Net;
using System.Text;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

public sealed class ImdbStreamingTests : IDisposable
{
    private const string Header = "tconst\taverageRating\tnumVotes";
    private const string Record = "tt0000001\t8.3\t9";
    private readonly DirectoryInfo directory = Directory.CreateTempSubdirectory("tubi-imdb-stream-");
    private string Cache => Path.Combine(directory.FullName, "ratings.gz");
    public void Dispose() => directory.Delete(true);

    private static byte[] Compress(string text)
    {
        using var output = new MemoryStream();
        using (var gzip = new GZipStream(output, CompressionMode.Compress, leaveOpen: true))
            gzip.Write(Encoding.UTF8.GetBytes(text));
        return output.ToArray();
    }

    private static byte[] Dataset(int count, string score = "8.3") =>
        Compress(Header + "\n" + string.Join("\n", Enumerable.Range(1, count).Select(i => $"tt{i:D7}\t{score}\t9")));

    private static async Task<Dictionary<long, byte>> Parse(byte[] bytes, ImdbRatings.Limits? bounds = null, bool download = true)
    {
        using var input = new MemoryStream(bytes);
        return await ImdbRatings.ParseAsync(input, bounds ?? new(), download, CancellationToken.None);
    }

    [Fact]
    public async Task InclusiveLimitsCountPhysicalRowsAndUniqueIds()
    {
        Assert.Equal(new ImdbRatings.Limits(96 << 20, 96 << 20, 256, 5_000_000, 3_000_000, 1_000_000), new ImdbRatings.Limits());
        string text = $"{Header}\r\n\n{Record}\ntt0000001\t9.25\t1";
        byte[] bytes = Compress(text);
        var exact = new ImdbRatings.Limits(bytes.Length, text.Length, Header.Length, 4, 1);
        Assert.Equal(93, Assert.Single(await Parse(bytes, exact)).Value);
        foreach (var limit in new[] { exact with { SourceBytes = bytes.Length - 1 },
            exact with { ExpandedBytes = text.Length - 1 }, exact with { RowBytes = Header.Length - 1 },
            exact with { Rows = 3 } })
            await Assert.ThrowsAsync<InvalidDataException>(() => Parse(bytes, limit));
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(Dataset(2), new(Entries: 1)));
    }

    [Theory]
    [InlineData("\r\n")]
    [InlineData("\r")]
    [InlineData("\v")]
    [InlineData("\f")]
    [InlineData("\u0085")]
    [InlineData("\u2028")]
    [InlineData("\u2029")]
    public void SplitSeparatorsDoNotUseRowBudget(string separator)
    {
        var parser = new ImdbRatings.Parser(new(Rows: 3), true);
        string full = Record[..^1] + new string('0', 256 - Record.Length) + "9";
        foreach (byte value in Encoding.UTF8.GetBytes(Header + separator + full + separator + Record))
            parser.Consume([value]);
        Assert.Equal(83, Assert.Single(parser.Finish()).Value);
        var invalid = new ImdbRatings.Parser(new(), true);
        Assert.Throws<InvalidDataException>(() => invalid.Consume(Encoding.UTF8.GetBytes(Header + "\n" + full + "0" + separator)));
    }

    [Theory]
    [InlineData("tt0000002\t8.5")]
    [InlineData("tt0000002\t8.5\t\n\n")]
    [InlineData("tt0000002\t8.5\t2\textra")]
    [InlineData("tt0000002\tbad\t99")]
    [InlineData("tt0000002\t8.5\t7\0")]
    [InlineData("tt0001\t8.5\t7")]
    public async Task RejectsIncompleteTailEvenInCache(string tail)
    {
        byte[] data = Compress($"{Header}\n{Record}\n{tail}");
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(data, download: false));
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(data));
    }

    [Fact]
    public async Task OnlyLocalCacheCanSkipMalformedInteriorRecords()
    {
        byte[] data = Compress($"\uFEFF{Header}\npartial\n{Record}");
        Assert.Single(await Parse(data, download: false));
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(data));
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(Compress(Header)));
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(Compress("bad\n" + Record)));
    }

    [Fact]
    public async Task RejectsCorruptOrPartialGzip()
    {
        byte[] data = Dataset(3);
        byte[] crc = [.. data];
        crc[^8] ^= 1;
        byte[] size = [.. data];
        size[^4] = 1;
        foreach (byte[] broken in new byte[][] { data[..^1], data[..^8], data[..20], crc, size, [.. data, 42] })
            await Assert.ThrowsAsync<InvalidDataException>(() => Parse(broken));
    }

    private sealed class Reply(byte[] bytes) : HttpMessageHandler
    {
        public byte[] Data { get; set; } = bytes;
        public int Requests { get; private set; }
        public Action<HttpResponseMessage>? Configure { get; init; }
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Requests++;
            var response = new HttpResponseMessage(HttpStatusCode.OK) { RequestMessage = request, Content = new ByteArrayContent(Data) };
            Configure?.Invoke(response);
            return Task.FromResult(response);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task ProtectsWarmAndColdCacheAndAcceptsExactlyTenPercentDrop(bool warm)
    {
        var cancellation = TestContext.Current.CancellationToken;
        byte[] old = Dataset(10);
        File.WriteAllBytes(Cache, old);
        var handler = new Reply(Dataset(8, "7.2"));
        using var client = new HttpClient(handler);
        var ratings = new ImdbRatings(Cache, client) { Bounds = new(MinimumDownload: 2) };
        if (warm) await ratings.LoadAsync(cancellation);
        foreach (var invalid in new[] { handler.Data, Dataset(9)[..^3], Compress($"{Header}\nbad\n{Record}") })
        {
            handler.Data = invalid;
            await Assert.ThrowsAsync<InvalidDataException>(() => ratings.RefreshAsync(true, cancellation));
            Assert.Equal(old, File.ReadAllBytes(Cache));
            Assert.Single(directory.GetFiles());
            if (warm) Assert.Equal(8.3, ratings.Score("tt0000001"));
        }
        handler.Data = Dataset(9, "7.2");
        await ratings.RefreshAsync(true, cancellation);
        Assert.Equal(7.2, ratings.Score("tt0000001"));
        Assert.Null(ratings.Score("tt0000010"));
        Assert.Equal(handler.Data, File.ReadAllBytes(Cache));
        await ratings.RefreshAsync(false, cancellation);
        Assert.Equal(4, handler.Requests);
        var reopened = new ImdbRatings(Cache, client);
        await reopened.LoadAsync(cancellation);
        Assert.Equal(7.2, reopened.Score("tt0000001"));
    }

    [Fact]
    public async Task MinimumAppliesOnFirstInstallAndCorruptCacheCanRecover()
    {
        var cancellation = TestContext.Current.CancellationToken;
        var handler = new Reply(Dataset(1));
        using var client = new HttpClient(handler);
        await Assert.ThrowsAsync<InvalidDataException>(() => new ImdbRatings(Cache, client).RefreshAsync(true, cancellation));
        Assert.Empty(directory.GetFiles());
        File.WriteAllBytes(Cache, [1, 2, 3]);
        var ratings = new ImdbRatings(Cache, client) { Bounds = new(MinimumDownload: 2) };
        await Assert.ThrowsAsync<InvalidDataException>(() => ratings.RefreshAsync(true, cancellation));
        Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(Cache));
        handler.Data = Dataset(2);
        await ratings.RefreshAsync(true, cancellation);
        Assert.Equal(8.3, ratings.Score("tt0000002"));
    }

    [Theory]
    [InlineData("partial")]
    [InlineData("redirect")]
    [InlineData("length")]
    [InlineData("oversize")]
    [InlineData("unknown")]
    public async Task InvalidResponseCannotReplaceCache(string kind)
    {
        var cancellation = TestContext.Current.CancellationToken;
        byte[] old = Dataset(1);
        File.WriteAllBytes(Cache, old);
        byte[] data = Dataset(4);
        using var client = new HttpClient(new Reply(data) { Configure = r =>
        {
            switch (kind)
            {
                case "partial": r.StatusCode = HttpStatusCode.PartialContent; break;
                case "redirect": r.RequestMessage!.RequestUri = new Uri("https://example.org/"); break;
                case "length": r.Content.Headers.ContentLength = data.Length - 1; break;
                case "unknown": r.Content.Headers.ContentLength = null; break;
            }
        } });
        var ratings = new ImdbRatings(Cache, client)
        {
            Bounds = new(SourceBytes: kind is "oversize" or "unknown" ? data.Length - 1 : data.Length, MinimumDownload: 1)
        };
        await Assert.ThrowsAsync<InvalidDataException>(() => ratings.RefreshAsync(true, cancellation));
        Assert.Equal(old, File.ReadAllBytes(Cache));
        Assert.Single(directory.GetFiles());
    }

    [Fact]
    public async Task MultiBufferDatasetChecksEveryRowAndRejectsLateCorruption()
    {
        byte[] data = Dataset(12_000);
        var parsed = await Parse(data);
        Assert.Equal(12_000, parsed.Count);
        Assert.Equal(83, parsed[12_000]);
        data[^8] ^= 1;
        await Assert.ThrowsAsync<InvalidDataException>(() => Parse(data));
    }

    private sealed class CancelDuringRead(byte[] data, CancellationTokenSource source) : MemoryStream(data)
    {
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            if (Position > 0) source.Cancel();
            return base.ReadAsync(buffer[..Math.Min(buffer.Length, 16)], cancellationToken);
        }
    }

    [Fact]
    public async Task InterruptedRefreshKeepsScoresAndCanBeRetried()
    {
        var testCancellation = TestContext.Current.CancellationToken;
        byte[] old = Dataset(2);
        File.WriteAllBytes(Cache, old);
        using var cancellation = new CancellationTokenSource();
        var handler = new Reply(Dataset(2, "7.2"))
        {
            Configure = response =>
            {
                if (cancellation.IsCancellationRequested) return;
                response.Content.Dispose();
                response.Content = new StreamContent(new CancelDuringRead(Dataset(2, "7.2"), cancellation));
            }
        };
        using var client = new HttpClient(handler);
        var ratings = new ImdbRatings(Cache, client) { Bounds = new(MinimumDownload: 2) };
        await ratings.LoadAsync(testCancellation);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => ratings.RefreshAsync(true, cancellation.Token));
        Assert.Equal(old, File.ReadAllBytes(Cache));
        Assert.Single(directory.GetFiles());
        Assert.Equal(8.3, ratings.Score("tt0000001"));
        await ratings.RefreshAsync(true, testCancellation);
        Assert.Equal(7.2, ratings.Score("tt0000001"));
    }

    [Fact]
    public async Task CancellationBeforeAtomicMovePreservesFile()
    {
        byte[] old = Dataset(1);
        File.WriteAllBytes(Cache, old);
        using var cancellation = new CancellationTokenSource();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => AtomicFile.WriteAsync(Cache, async stream =>
        {
            await stream.WriteAsync(Dataset(2));
            cancellation.Cancel();
        }, cancellation.Token));
        Assert.Equal(old, File.ReadAllBytes(Cache));
        Assert.Single(directory.GetFiles());
    }
}
