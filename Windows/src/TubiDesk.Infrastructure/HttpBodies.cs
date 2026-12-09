namespace TubiDesk.Infrastructure;

internal static class HttpBodies
{
    public static async Task<byte[]> ReadAsync(HttpContent content, int limit, CancellationToken cancellation)
    {
        if (content.Headers.ContentLength > limit)
            throw new InvalidDataException("The service response is too large.");
        await using var body = await content.ReadAsStreamAsync(cancellation).ConfigureAwait(false);
        using var buffer = new MemoryStream();
        await CopyBoundedAsync(body, buffer, limit, cancellation).ConfigureAwait(false);
        return buffer.ToArray();
    }

    public static async Task CopyBoundedAsync(Stream source, Stream destination, int limit, CancellationToken cancellation)
    {
        byte[] block = new byte[65_536];
        int total = 0;
        while (true)
        {
            int size = await source.ReadAsync(block.AsMemory(0, Math.Min(block.Length, limit - total + 1)), cancellation)
                .ConfigureAwait(false);
            if (size == 0)
                return;
            total += size;
            if (total > limit)
                throw new InvalidDataException("The service response is too large.");
            await destination.WriteAsync(block.AsMemory(0, size), cancellation).ConfigureAwait(false);
        }
    }
}
