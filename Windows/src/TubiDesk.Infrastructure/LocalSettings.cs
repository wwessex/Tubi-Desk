using System.Collections.Immutable;
using System.Runtime.CompilerServices;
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
    public ImmutableArray<PlaybackPosition> Entries { get; private set; } = [];
    public ImmutableArray<PlaybackPosition> Positions => Entries.Where(position => position.Completion is null).ToImmutableArray();
    public ContinueWatchingRow[] Rows => ContinueWatchingRow.Group(Entries);
    public PlaybackPosition? Find(string id) => Entries.FirstOrDefault(position => position.Completion is null && position.Page?.Id == id);

    public async Task LoadAsync(CancellationToken cancellation)
    {
        if (!File.Exists(path))
            return;
        await using var file = File.OpenRead(path);
        var positions = await JsonSerializer.DeserializeAsync<PlaybackPosition[]>(file, cancellationToken: cancellation)
            .ConfigureAwait(false);
        Entries = (positions ?? []).Where(f => f is { IsValid: true }).DistinctBy(f => f.Page!.Id).ToImmutableArray();
    }

    public Task RecordAsync(PlaybackPosition position, bool paused, CancellationToken cancellation) => EditAsync(positions =>
    {
        if (position.Completion is not null || !position.IsValid)
            return positions;
        string id = position.Page!.Id;
        var previous = positions.FirstOrDefault(old => old.Page?.Id == id);
        if (positions.Length > 0 && positions[0].Page?.Id == id && positions[0].Completion is null
            && (positions[0].Seconds == position.Seconds || (!paused && Math.Abs(positions[0].Seconds - position.Seconds) < 5)))
            return positions;
        return positions.RemoveAll(old => old.Page?.Id == id).Insert(0, PreserveSeriesId(position, previous));
    }, cancellation);

    public Task CompleteAsync(PlaybackPosition position, CancellationToken cancellation) => EditAsync(entries =>
    {
        if (position.Page is not { Kind: TitleKind.Episode } page)
            return entries;
        var previous = entries.FirstOrDefault(old => old.Page?.Id == page.Id);
        if (previous?.Completion is not null)
            return entries;
        var finished = PreserveSeriesId(position, previous) with { Seconds = position.Duration, Completion = EpisodeCompletion.Finished };
        return finished.IsValid ? entries.RemoveAll(old => old.Page?.Id == page.Id).Insert(0, finished) : entries;
    }, cancellation);

    public async IAsyncEnumerable<int> EnrichMissingSeriesIdsAsync(
        Func<TitlePage, CancellationToken, Task<EpisodeDetails?>> lookup, [EnumeratorCancellation] CancellationToken cancellation)
    {
        var missing = Entries.Where(position => position.Episode is { SeriesId: null })
            .Select(position => position.Page).OfType<TitlePage>();
        foreach (var batch in missing.Chunk(3))
        {
            cancellation.ThrowIfCancellationRequested();
            var details = await Task.WhenAll(batch.Select(async page =>
                (Page: page, Episode: await lookup(page, cancellation).ConfigureAwait(false)))).ConfigureAwait(false);
            cancellation.ThrowIfCancellationRequested();
            int resolved = 0;
            foreach (var (page, episode) in details)
            {
                if (episode is not { SeriesId: not null }) continue;
                await EnrichEpisodeAsync(page.Id, episode, cancellation).ConfigureAwait(false);
                cancellation.ThrowIfCancellationRequested();
                resolved++;
            }
            yield return resolved;
        }
    }

    public Task EnrichEpisodeAsync(string id, EpisodeDetails episode, CancellationToken cancellation) => EditAsync(entries =>
    {
        if (SeriesCatalogue.NormaliseSeriesId(episode.SeriesId) is not { } seriesId ||
            entries.FirstOrDefault(entry => entry.Page?.Id == id) is not { Episode: { SeriesId: null } prior } position)
            return entries;
        return entries.Replace(position, position with { Episode = prior with { SeriesId = seriesId } });
    }, cancellation);

    public Task DismissAsync(string id, CancellationToken cancellation) => EditAsync(entries =>
    {
        var finished = entries.FirstOrDefault(entry => entry.Page?.Id == id && entry.Completion == EpisodeCompletion.Finished);
        return finished is null ? entries : entries.Replace(finished, finished with { Completion = EpisodeCompletion.Dismissed });
    }, cancellation);

    private static PlaybackPosition PreserveSeriesId(PlaybackPosition position, PlaybackPosition? previous) =>
        position is { Episode: { SeriesId: null } episode } && previous?.Episode?.SeriesId is { } seriesId
            ? position with { Episode = episode with { SeriesId = seriesId } } : position;

    public Task ClearAsync(string id, CancellationToken cancellation) =>
        EditAsync(positions => positions.RemoveAll(position => position.Page?.Id == id), cancellation);

    public Task ApplyRestoreAsync(ContinueWatchingMergePlan plan, CancellationToken cancellation) => EditAsync(entries =>
    {
        if (!entries.SequenceEqual(plan.Baseline))
            throw new BackupException(BackupFailure.PreviewChanged);
        return plan.HasChanges ? plan.Result : entries;
    }, cancellation);

    private async Task EditAsync(Func<ImmutableArray<PlaybackPosition>, ImmutableArray<PlaybackPosition>> edit,
        CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            var updated = edit(Entries);
            if (updated == Entries)
                return;
            await AtomicFile.WriteAsync(path, JsonSerializer.SerializeToUtf8Bytes(updated), cancellation).ConfigureAwait(false);
            Entries = updated;
        }
        finally { gate.Release(); }
    }
}
