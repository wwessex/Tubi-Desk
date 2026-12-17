using TubiDesk.Core;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

public sealed class ContinueWatchingUndoTests : IDisposable
{
    private readonly string directory = Directory.CreateTempSubdirectory("tubi-progress-undo-").FullName;
    private string ProgressPath => Path.Combine(directory, "active", "ContinueWatching.json");
    private static CancellationToken Token => CancellationToken.None;

    [Fact]
    public async Task RestoresAnExactCheckpointAndKeepsTheSeriesGrouped()
    {
        var film = Checkpoint(42, seconds: 150);
        var first = Checkpoint(42, seconds: 120, episode: 1);
        var later = Checkpoint(43, seconds: 165, episode: 2);
        var store = await SeedAsync(film, first, later);

        await store.RemoveFromContinueWatchingAsync(film.Page!.Id, Token);
        var filmUndo = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        Assert.Equal(PlaybackStore.UndoKind.Removal, filmUndo.Kind);
        Assert.Equal(film.Page.Id, filmUndo.TitleId);
        Assert.True(await store.UndoAsync(filmUndo, Token));

        await store.RemoveFromContinueWatchingAsync(later.Page!.Id, Token);
        var episodeUndo = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        Assert.Equal(new[] { first }, store.Rows.Single(row => row.Id == "series/300001492").Checkpoints);
        var attempts = await Task.WhenAll(store.UndoAsync(episodeUndo, Token), store.UndoAsync(episodeUndo, Token));
        Assert.Single(attempts, succeeded => succeeded);
        Assert.Equal(new[] { first, later }, store.Rows.Single(row => row.Id == "series/300001492").Checkpoints);

        var reopened = new PlaybackStore(ProgressPath);
        await reopened.LoadAsync(Token);
        Assert.Equal(new[] { film, first, later }, reopened.Entries.ToArray());
        Assert.Null(reopened.PendingUndo);
    }

    [Fact]
    public async Task RestoresFinishedAndDismissedStatesWithoutChangingTheSibling()
    {
        var film = Checkpoint(42, seconds: 150);
        var first = Checkpoint(42, seconds: 120, episode: 1);
        var later = Checkpoint(43, seconds: 165, episode: 2);
        var store = await SeedAsync(film, first, later);

        await store.MarkEpisodeFinishedAsync(first.Page!.Id, Token);
        var finishUndo = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        var finished = Assert.IsType<PlaybackPosition>(store.Rows[0].Anchor);
        Assert.Equal(PlaybackStore.UndoKind.EpisodeFinished, finishUndo.Kind);
        Assert.Equal(first.Duration, finished.Seconds);
        Assert.True(await store.UndoAsync(finishUndo, Token));
        Assert.Equal(new[] { film, first, later }, store.Entries.ToArray());

        await store.MarkEpisodeFinishedAsync(first.Page.Id, Token);
        var replaced = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        await store.DismissSuggestionAsync(first.Page.Id, Token);
        var dismissalUndo = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        Assert.Equal(PlaybackStore.UndoKind.SuggestionDismissed, dismissalUndo.Kind);
        Assert.Equal(EpisodeCompletion.Dismissed, store.Entries[0].Completion);
        Assert.Equal(new[] { later }, store.Rows[0].Checkpoints);
        Assert.False(await store.UndoAsync(replaced, Token));
        Assert.True(await store.UndoAsync(dismissalUndo, Token));
        Assert.Equal(finished, store.Rows[0].Anchor);
        var reopened = new PlaybackStore(ProgressPath);
        await reopened.LoadAsync(Token);
        Assert.Equal(new[] { finished, film, later }, reopened.Entries.ToArray());
    }

    [Fact]
    public async Task PreservesNewerActivityAndRejectsAnObservationFromBeforeTheEdit()
    {
        var newer = Checkpoint(41, seconds: 150);
        var target = Checkpoint(42, seconds: 120, episode: 1);
        var sibling = Checkpoint(43, seconds: 165, episode: 2);
        var older = Checkpoint(44, seconds: 70);
        var advanced = sibling with { Seconds = 190 };
        var replayed = target with { Seconds = 220 };
        var store = await SeedAsync(newer, target, sibling, older);

        var oldSample = store.ObservePlayback(target.Page!.Id);
        var siblingSample = store.ObservePlayback(sibling.Page!.Id);
        await store.RemoveFromContinueWatchingAsync(target.Page.Id, Token);
        var action = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        await store.RecordAsync(replayed, paused: true, Token, oldSample);
        await store.CompleteAsync(target, Token, oldSample);
        Assert.Equal(new[] { newer, sibling, older }, store.Entries.ToArray());
        await store.RecordAsync(advanced, paused: true, Token, siblingSample);
        Assert.True(await store.UndoAsync(action, Token));
        await store.ClearAsync(target.Page.Id, Token, oldSample);
        Assert.Equal(new[] { advanced, newer, target, older }, store.Entries.ToArray());

        await store.RemoveFromContinueWatchingAsync(target.Page.Id, Token);
        var staleUndo = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        await store.RecordAsync(replayed, paused: true, Token, store.ObservePlayback(target.Page.Id));
        Assert.Null(store.PendingUndo);
        Assert.False(await store.UndoAsync(staleUndo, Token));
        var reopened = new PlaybackStore(ProgressPath);
        await reopened.LoadAsync(Token);
        Assert.Equal(new[] { replayed, advanced, newer, older }, reopened.Entries.ToArray());

        await store.RemoveFromContinueWatchingAsync(target.Page.Id, Token);
        var beforeCompletion = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        await store.CompleteAsync(replayed, Token, store.ObservePlayback(target.Page.Id));
        Assert.Null(store.PendingUndo);
        Assert.False(await store.UndoAsync(beforeCompletion, Token));
        Assert.Equal(EpisodeCompletion.Finished, store.Entries[0].Completion);
    }

    [Fact]
    public async Task RetainsSeriesEnrichmentWhenUndoingCompletion()
    {
        var episode = Checkpoint(42, seconds: 120, episode: 1, parent: null);
        var sibling = Checkpoint(43, seconds: 165, episode: 2);
        var store = await SeedAsync(episode, sibling);
        await store.MarkEpisodeFinishedAsync(episode.Page!.Id, Token);
        var action = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        var enriched = Checkpoint(42, seconds: 120, episode: 1);

        await store.EnrichEpisodeAsync(episode.Page.Id, enriched.Episode!, Token);
        Assert.Equal(action, store.PendingUndo);
        Assert.True(await store.UndoAsync(action, Token));
        Assert.Equal(new[] { enriched, sibling }, store.Entries.ToArray());
        Assert.Equal("series/300001492", Assert.Single(store.Rows).Id);
    }

    [Fact]
    public async Task FailedWritesLeaveSavedProgressAndUndoAvailableForRetry()
    {
        var first = Checkpoint(42, seconds: 120, episode: 1);
        var later = Checkpoint(43, seconds: 165, episode: 2);
        var store = await SeedAsync(first, later);
        await store.RemoveFromContinueWatchingAsync(first.Page!.Id, Token);
        var action = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        byte[] saved = await File.ReadAllBytesAsync(ProgressPath, Token);
        string parent = Path.GetDirectoryName(ProgressPath)!;
        string parked = Path.Combine(parent, "parked.json");
        File.Move(ProgressPath, parked);
        Directory.CreateDirectory(ProgressPath);
        string marker = Path.Combine(ProgressPath, "keep");
        await File.WriteAllBytesAsync(marker, new byte[] { 1 }, Token);

        var editFailure = await Record.ExceptionAsync(() => store.MarkEpisodeFinishedAsync(later.Page!.Id, Token));
        var undoFailure = await Record.ExceptionAsync(() => store.UndoAsync(action, Token));
        Assert.True(editFailure is IOException or UnauthorizedAccessException);
        Assert.True(undoFailure is IOException or UnauthorizedAccessException);
        Assert.Equal(new[] { later }, store.Entries.ToArray());
        Assert.Equal(action, store.PendingUndo);
        Assert.Equal(saved, await File.ReadAllBytesAsync(parked, Token));
        Assert.Equal(new byte[] { 1 }, await File.ReadAllBytesAsync(marker, Token));
        Assert.Equal(new[] { "ContinueWatching.json", "parked.json" },
            Directory.GetFileSystemEntries(parent).Select(Path.GetFileName).Order(StringComparer.Ordinal));

        Directory.Delete(ProgressPath, recursive: true);
        File.Move(parked, ProgressPath);
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => store.UndoAsync(action, cancelled.Token));
        Assert.Equal(action, store.PendingUndo);
        Assert.Equal(saved, await File.ReadAllBytesAsync(ProgressPath, Token));
        Assert.True(await store.UndoAsync(action, Token));
        var reopened = new PlaybackStore(ProgressPath);
        await reopened.LoadAsync(Token);
        Assert.Equal(new[] { first, later }, reopened.Entries.ToArray());
    }

    [Fact]
    public async Task AChangedRestoreClearsUndoAndMakesOlderSamplesStale()
    {
        var film = Checkpoint(42, seconds: 150);
        var first = Checkpoint(42, seconds: 120, episode: 1);
        var store = await SeedAsync(film, first);
        await store.RemoveFromContinueWatchingAsync(film.Page!.Id, Token);
        var action = Assert.IsType<PlaybackStore.UndoAction>(store.PendingUndo);
        var unchanged = LibraryBackup.PreviewContinueWatching(store.Entries, Backup());
        await store.ApplyRestoreAsync(unchanged, Token);
        await store.MarkEpisodeFinishedAsync(film.Page.Id, Token);
        Assert.Equal(action, store.PendingUndo);

        var observation = store.ObservePlayback(first.Page!.Id);
        var changed = LibraryBackup.PreviewContinueWatching(store.Entries, Backup(film));
        await store.ApplyRestoreAsync(changed, Token);
        Assert.Null(store.PendingUndo);
        await store.CompleteAsync(first, Token, observation);
        Assert.Equal(new[] { first, film }, store.Entries.ToArray());
        Assert.False(await store.UndoAsync(action, Token));
        await store.CompleteAsync(first, Token);
        await store.DismissAsync(first.Page.Id, Token);
        await store.ClearAsync(film.Page.Id, Token);
        Assert.Null(store.PendingUndo);
    }

    private async Task<PlaybackStore> SeedAsync(params PlaybackPosition[] entries)
    {
        var store = new PlaybackStore(ProgressPath);
        foreach (var entry in entries.Reverse())
            await store.RecordAsync(entry, paused: true, Token);
        return store;
    }

    private static BackupDocument Backup(params PlaybackPosition[] entries) =>
        LibraryBackup.Decode(LibraryBackup.Encode(LibrarySnapshot.Empty, [.. entries]));

    private static PlaybackPosition Checkpoint(int id, int seconds, int? episode = null, string? parent = "300001492")
    {
        string route = episode is null ? "movies" : "tv-shows";
        return new($"https://tubitv.com/en-gb/{route}/{id}/fixture", $"Fixture {id}", 2001,
            seconds, 1800, episode is { } number ? new EpisodeDetails("Fixture Series", 1, number, parent) : null);
    }

    public void Dispose() => Directory.Delete(directory, recursive: true);
}
