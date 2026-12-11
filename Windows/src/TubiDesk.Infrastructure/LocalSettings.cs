using System.Collections.Immutable;
using System.Text.Json;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public enum Appearance { System, Light, Dark }
public sealed record WindowBounds(int X, int Y, int Width, int Height, bool Maximised);
public sealed record Preferences(bool Autoplay = false, bool AutomaticallyRefreshImdb = true,
    Appearance Appearance = Appearance.Dark, string? Language = null, WindowBounds? Bounds = null);

public sealed class SettingsStore(string path)
{
    public static async Task<Preferences> ReadAsync(string path, CancellationToken cancellation = default)
    {
        if (!File.Exists(path))
            return new();
        await using var file = File.OpenRead(path);
        return await JsonSerializer.DeserializeAsync<Preferences>(file, cancellationToken: cancellation).ConfigureAwait(false) ?? new();
    }

    public Task<Preferences> ReadAsync(CancellationToken cancellation = default) => ReadAsync(path, cancellation);
    public Task SaveAsync(Preferences preferences, CancellationToken cancellation = default) =>
        AtomicFile.WriteAsync(path, JsonSerializer.SerializeToUtf8Bytes(preferences), cancellation);
}

public sealed class PlaybackStore(string path)
{
    private readonly SemaphoreSlim gate = new(1);
    public ImmutableArray<PlaybackPosition> Films { get; private set; } = [];
    public PlaybackPosition? Find(string id) => Films.FirstOrDefault(film => film.Page?.Id == id);

    public async Task LoadAsync(CancellationToken cancellation)
    {
        if (!File.Exists(path))
            return;
        await using var file = File.OpenRead(path);
        var positions = await JsonSerializer.DeserializeAsync<PlaybackPosition[]>(file, cancellationToken: cancellation)
            .ConfigureAwait(false);
        Films = (positions ?? []).Where(f => f is { IsValid: true }).DistinctBy(f => f.Page!.Id).ToImmutableArray();
    }

    public Task RecordAsync(PlaybackPosition film, bool paused, CancellationToken cancellation) => EditAsync(films =>
    {
        if (!film.IsValid)
            return films;
        string id = film.Page!.Id;
        if (films.Length > 0 && films[0].Page?.Id == id
            && (films[0].Seconds == film.Seconds || (!paused && Math.Abs(films[0].Seconds - film.Seconds) < 5)))
            return films;
        return films.RemoveAll(old => old.Page?.Id == id).Insert(0, film);
    }, cancellation);

    public Task ClearAsync(string id, CancellationToken cancellation) =>
        EditAsync(films => films.RemoveAll(film => film.Page?.Id == id), cancellation);

    private async Task EditAsync(Func<ImmutableArray<PlaybackPosition>, ImmutableArray<PlaybackPosition>> edit,
        CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            var updated = edit(Films);
            if (updated == Films)
                return;
            await AtomicFile.WriteAsync(path, JsonSerializer.SerializeToUtf8Bytes(updated), cancellation).ConfigureAwait(false);
            Films = updated;
        }
        finally { gate.Release(); }
    }
}
