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

public sealed class PlaybackStore(string path, LibraryStore? library = null)
{
    public enum UndoKind { Removal, EpisodeFinished, SuggestionDismissed }
    public sealed record UndoAction(Guid Id, UndoKind Kind, string TitleId, string DisplayName);
    public readonly record struct PlaybackObservation(string TitleId, long Revision);

    private sealed record UndoRecord(UndoAction Action, PlaybackPosition Before, PlaybackPosition? After,
        ImmutableHashSet<string> OlderIds, WatchedTransition? Watched = null);

    private sealed record WatchedTransition(EpisodeWatchValue Before, EpisodeWatchValue After, PlaybackPosition Checkpoint);

    private sealed record State(ImmutableArray<PlaybackPosition> Entries, UndoRecord? Undo = null)
    {
        public long Revision { get; init; }
        private long RestoreRevision { get; init; }
        private ImmutableDictionary<string, long> UserEdits { get; init; } = ImmutableDictionary<string, long>.Empty;
        public WatchedTransition? Watched { get; init; }

        public State NoteUserEdit(string id) =>
            this with { Revision = Revision + 1, UserEdits = UserEdits.SetItem(id, Revision + 1) };

        public State ResetObservations() =>
            this with { Revision = Revision + 1, RestoreRevision = Revision + 1, UserEdits = UserEdits.Clear() };

        public bool Accepts(PlaybackObservation? observation, string id) =>
            observation is not { } sample || (sample.TitleId == id
                && sample.Revision >= Math.Max(RestoreRevision, UserEdits.GetValueOrDefault(id)));

        public State WithPlaybackChange(ImmutableArray<PlaybackPosition> entries, string id, bool changesRecency = true)
        {
            if (entries == Entries)
                return this;
            var undo = Undo;
            if (undo?.Action.TitleId == id)
                undo = null;
            else if (undo is not null && changesRecency)
                undo = undo with { OlderIds = undo.OlderIds.Remove(id) };
            return this with { Entries = entries, Undo = undo };
        }
    }

    private readonly SemaphoreSlim gate = new(1);
    private readonly string watchedJournal = path + ".completion";
    private volatile State state = new([]);
    public ImmutableArray<PlaybackPosition> Entries => state.Entries;
    public ImmutableArray<PlaybackPosition> Positions => Entries.Where(position => position.Completion is null).ToImmutableArray();
    public ContinueWatchingRow[] Rows => ContinueWatchingRow.Group(Entries);
    public UndoAction? PendingUndo => state.Undo?.Action;
    public PlaybackPosition? Find(string id) => Entries.FirstOrDefault(position => position.Completion is null && position.Page?.Id == id);

    public PlaybackPosition? FindEpisodeEntry(SeriesEpisodeIdentity episode) =>
        Entries.FirstOrDefault(episode.MatchesCheckpoint);

    public async Task LoadAsync(CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            if (File.Exists(path))
            {
                await using var file = File.OpenRead(path);
                var positions = await JsonSerializer.DeserializeAsync<PlaybackPosition[]>(file, cancellationToken: cancellation)
                    .ConfigureAwait(false);
                var entries = (positions ?? []).Where(f => f is { IsValid: true }).DistinctBy(f => f.Page!.Id).ToImmutableArray();
                state = (state with { Entries = entries, Undo = null }).ResetObservations();
            }
            await RecoverWatchedTransitionAsync(cancellation).ConfigureAwait(false);
        }
        finally { gate.Release(); }
    }

    public PlaybackObservation ObservePlayback(string id) => new(id, state.Revision);

    public Task RecordAsync(PlaybackPosition position, bool paused, CancellationToken cancellation,
        PlaybackObservation? observation = null) => EditAsync(old =>
    {
        if (position.Completion is not null || !position.IsValid)
            return old;
        string id = position.Page!.Id;
        if (!old.Accepts(observation, id))
            return old;
        var positions = old.Entries;
        var previous = positions.FirstOrDefault(entry => entry.Page?.Id == id);
        if (positions.Length > 0 && positions[0].Page?.Id == id && positions[0].Completion is null
            && (positions[0].Seconds == position.Seconds || (!paused && Math.Abs(positions[0].Seconds - position.Seconds) < 5)))
            return old;
        var updated = positions.RemoveAll(entry => entry.Page?.Id == id).Insert(0, PreserveSeriesId(position, previous));
        return old.WithPlaybackChange(updated, id);
    }, cancellation);

    public Task CompleteAsync(PlaybackPosition position, CancellationToken cancellation,
        PlaybackObservation? observation = null) => EditAsync(old =>
    {
        if (position.Page is not { Kind: TitleKind.Episode } page || !old.Accepts(observation, page.Id))
            return old;
        var entries = old.Entries;
        var previous = entries.FirstOrDefault(entry => entry.Page?.Id == page.Id);
        if (previous?.Completion is not null || FinishedEpisode(position, previous) is not { } finished)
            return old;
        return old.WithPlaybackChange(entries.RemoveAll(entry => entry.Page?.Id == page.Id).Insert(0, finished), page.Id)
            with { Watched = MarkWatched(finished) };
    }, cancellation);

    private static PlaybackPosition? FinishedEpisode(PlaybackPosition position, PlaybackPosition? previous)
    {
        if (position.Page is not { Kind: TitleKind.Episode })
            return null;
        var finished = PreserveSeriesId(position, previous) with { Seconds = position.Duration, Completion = EpisodeCompletion.Finished };
        return finished.IsValid ? finished : null;
    }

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

    public Task EnrichEpisodeAsync(string id, EpisodeDetails episode, CancellationToken cancellation) => EditAsync(old =>
    {
        if (SeriesCatalogue.NormaliseSeriesId(episode.SeriesId) is not { } seriesId ||
            old.Entries.FirstOrDefault(entry => entry.Page?.Id == id) is not { Episode: { SeriesId: null } prior } position)
            return old;
        var enriched = position with { Episode = prior with { SeriesId = seriesId } };
        var undo = old.Undo;
        if (undo?.Action.TitleId == id)
            undo = undo with { After = enriched };
        return old with { Entries = old.Entries.Replace(position, enriched), Undo = undo };
    }, cancellation);

    public Task DismissAsync(string id, CancellationToken cancellation) => EditAsync(old =>
    {
        var entries = old.Entries;
        var finished = entries.FirstOrDefault(entry => entry.Page?.Id == id && entry.Completion == EpisodeCompletion.Finished);
        return finished is null ? old : old.WithPlaybackChange(
            entries.Replace(finished, finished with { Completion = EpisodeCompletion.Dismissed }), id, changesRecency: false);
    }, cancellation);

    private static PlaybackPosition PreserveSeriesId(PlaybackPosition position, PlaybackPosition? previous) =>
        position is { Episode: { SeriesId: null } episode } && previous?.Episode?.SeriesId is { } seriesId
            ? position with { Episode = episode with { SeriesId = seriesId } } : position;

    public Task ClearAsync(string id, CancellationToken cancellation, PlaybackObservation? observation = null) =>
        EditAsync(old => old.Accepts(observation, id)
            ? old.WithPlaybackChange(old.Entries.RemoveAll(position => position.Page?.Id == id), id) : old, cancellation);

    public Task RemoveFromContinueWatchingAsync(string id, CancellationToken cancellation) =>
        ApplyUserActionAsync(UndoKind.Removal, id, cancellation);

    public Task MarkEpisodeFinishedAsync(string id, CancellationToken cancellation) =>
        ApplyUserActionAsync(UndoKind.EpisodeFinished, id, cancellation);

    public Task DismissSuggestionAsync(string id, CancellationToken cancellation) =>
        ApplyUserActionAsync(UndoKind.SuggestionDismissed, id, cancellation);

    private Task ApplyUserActionAsync(UndoKind kind, string id, CancellationToken cancellation) => EditAsync(old =>
    {
        var entries = old.Entries;
        if (entries.FirstOrDefault(entry => entry.Page?.Id == id) is not { } before)
            return old;
        PlaybackPosition? after;
        ImmutableArray<PlaybackPosition> updated;
        switch (kind)
        {
            case UndoKind.Removal when before.Completion is null:
                after = null;
                updated = entries.Remove(before);
                break;
            case UndoKind.EpisodeFinished when before.Completion is null && FinishedEpisode(before, before) is { } finished:
                after = finished;
                updated = entries.Remove(before).Insert(0, finished);
                break;
            case UndoKind.SuggestionDismissed when before.Completion == EpisodeCompletion.Finished:
                after = before with { Completion = EpisodeCompletion.Dismissed };
                updated = entries.Replace(before, after);
                break;
            default:
                return old;
        }
        var action = new UndoAction(Guid.NewGuid(), kind, id, before.DisplayName);
        var olderIds = entries.Skip(entries.IndexOf(before) + 1).Select(entry => entry.Page!.Id)
            .ToImmutableHashSet(StringComparer.Ordinal);
        var watched = kind == UndoKind.EpisodeFinished ? MarkWatched(after!) : null;
        var undo = new UndoRecord(action, before, after, olderIds, watched);
        return old.NoteUserEdit(id) with { Entries = updated, Undo = undo, Watched = watched };
    }, cancellation);

    public Task<bool> UndoAsync(UndoAction action, CancellationToken cancellation) => EditAsync(old =>
    {
        if (old.Undo is not { } undo || undo.Action != action)
            return old;
        var current = old.Entries.FirstOrDefault(entry => entry.Page?.Id == action.TitleId);
        if (current != undo.After)
            return old with { Undo = null };
        var restored = PreserveSeriesId(undo.Before, current);
        var remaining = old.Entries.RemoveAll(entry => entry.Page?.Id == action.TitleId);
        int index = remaining.TakeWhile(entry => !undo.OlderIds.Contains(entry.Page!.Id)).Count();
        WatchedTransition? watched = null;
        if (undo.Watched is { } original && SeriesEpisodeIdentity.FromCheckpoint(original.Checkpoint) is { } episode
            && library?.GetEpisodeWatchValue(episode) == original.After)
            watched = new(original.After, original.Before, restored);
        return old.NoteUserEdit(action.TitleId) with
        {
            Entries = remaining.Insert(index, restored), Undo = null, Watched = watched
        };
    }, cancellation);

    public Task ApplyRestoreAsync(ContinueWatchingMergePlan plan, CancellationToken cancellation) => EditAsync(old =>
    {
        if (!old.Entries.SequenceEqual(plan.Baseline))
            throw new BackupException(BackupFailure.PreviewChanged);
        return plan.HasChanges ? old.ResetObservations() with { Entries = plan.Result, Undo = null } : old;
    }, cancellation);

    private WatchedTransition? MarkWatched(PlaybackPosition finished)
    {
        if (library is null || SeriesEpisodeIdentity.FromCheckpoint(finished) is not { } episode)
            return null;
        var before = library.GetEpisodeWatchValue(episode);
        return before.Watched is true ? null : new(before, new(true, Guid.NewGuid()), finished);
    }

    private async Task RecoverWatchedTransitionAsync(CancellationToken cancellation)
    {
        if (library is null || !File.Exists(watchedJournal))
            return;
        var contents = await File.ReadAllBytesAsync(watchedJournal, cancellation).ConfigureAwait(false);
        var transition = JsonSerializer.Deserialize<WatchedTransition>(contents);
        if (transition is not null && SeriesEpisodeIdentity.FromCheckpoint(transition.Checkpoint) is { } episode
            && state.Entries.Contains(transition.Checkpoint))
            await library.ApplyEpisodeWatchAsync(episode, transition.After, transition.Before, cancellation,
                recoverInterruptedWrite: true).ConfigureAwait(false);
        File.Delete(watchedJournal);
    }

    private async Task<bool> EditAsync(Func<State, State> edit, CancellationToken cancellation)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            await RecoverWatchedTransitionAsync(cancellation).ConfigureAwait(false);
            var previous = state;
            var updated = edit(previous);
            bool progressChanged = updated.Entries != previous.Entries;
            if (progressChanged)
                await SaveProgressAsync(updated, cancellation).ConfigureAwait(false);
            state = updated with { Watched = null };
            return progressChanged;
        }
        finally { gate.Release(); }
    }

    private async Task SaveProgressAsync(State updated, CancellationToken cancellation)
    {
        var contents = JsonSerializer.SerializeToUtf8Bytes(updated.Entries);
        if (library is null || updated.Watched is not { } watched
            || SeriesEpisodeIdentity.FromCheckpoint(watched.Checkpoint) is not { } episode)
        {
            await AtomicFile.WriteAsync(path, contents, cancellation).ConfigureAwait(false);
            return;
        }

        var priorContents = File.Exists(path) ? await File.ReadAllBytesAsync(path, cancellation).ConfigureAwait(false) : null;
        await AtomicFile.WriteAsync(watchedJournal, JsonSerializer.SerializeToUtf8Bytes(watched), cancellation).ConfigureAwait(false);
        await AtomicFile.WriteAsync(path, contents, cancellation).ConfigureAwait(false);
        try
        {
            await library.ApplyEpisodeWatchAsync(episode, watched.After, watched.Before, CancellationToken.None).ConfigureAwait(false);
        }
        catch
        {
            try
            {
                if (priorContents is null)
                    File.Delete(path);
                else
                    await AtomicFile.WriteAsync(path, priorContents).ConfigureAwait(false);
            }
            catch
            {
                state = updated with { Watched = null };
                throw;
            }
            throw;
        }
        state = updated with { Watched = null };
        File.Delete(watchedJournal);
    }
}
