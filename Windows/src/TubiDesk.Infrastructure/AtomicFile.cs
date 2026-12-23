namespace TubiDesk.Infrastructure;

public static class AtomicFile
{
    public static Task WriteAsync(string path, ReadOnlyMemory<byte> data, CancellationToken cancellation = default) =>
        WriteAsync(path, stream => stream.WriteAsync(data, cancellation).AsTask(), cancellation, FileAccess.Write);

    internal static async Task WriteAsync(string path, Func<Stream, Task> prepare, CancellationToken cancellation,
        FileAccess access = FileAccess.ReadWrite)
    {
        path = Path.GetFullPath(path);
        string directory = Path.GetDirectoryName(path)!;
        Directory.CreateDirectory(directory);
        string temporary = Path.Combine(directory, $".{Guid.NewGuid():N}.tmp");
        try
        {
            await using (var stream = new FileStream(temporary, FileMode.CreateNew, access, FileShare.None,
                bufferSize: 65_536, FileOptions.Asynchronous | FileOptions.WriteThrough))
            {
                await prepare(stream).ConfigureAwait(false);
                await stream.FlushAsync(cancellation).ConfigureAwait(false);
            }
            cancellation.ThrowIfCancellationRequested();
            File.Move(temporary, path, overwrite: true);
        }
        finally
        {
            if (File.Exists(temporary))
                File.Delete(temporary);
        }
    }
}
