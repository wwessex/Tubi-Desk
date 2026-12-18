using System.Text.Json;
using TubiDesk.Core;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

public sealed class SeriesEpisodeWatchTests : IDisposable
{
    private readonly string directory = Directory.CreateTempSubdirectory("tubi-watched-").FullName;
    private string LibraryPath => Path.Combine(directory, "Library.json");
    private string ProgressPath => Path.Combine(directory, "ContinueWatching.json");
    private static CancellationToken Token => CancellationToken.None;

    [Fact]
    public async Task SharedWatchedStateCasesPreserveEpisodeCheckpoints()
    {
        var fixture = LoadFixture();
        var page = Catalogue.ParseTitle(fixture.Episode.Url)!;
        var episode = Identity(page, fixture.Episode.Details);
        var olderFinish = fixture.Episode.Position(fixture.Episode.Duration, EpisodeCompletion.Finished);
        var sibling = new PlaybackPosition(fixture.Sibling.Url, "Other episode", null, fixture.Sibling.Seconds,
            fixture.Episode.Duration, new(null, fixture.Episode.Season, fixture.Sibling.Number, episode.SeriesId));
        for (int index = 0; index < fixture.Cases.Length; index++)
        {
            var scenario = fixture.Cases[index];
            var folder = Path.Combine(directory, index.ToString(System.Globalization.CultureInfo.InvariantCulture));
            var progressFile = Path.Combine(folder, "ContinueWatching.json");
            var libraryFile = Path.Combine(folder, "Library.json");
            var library = await OpenLibraryAsync(libraryFile);
            var playback = new PlaybackStore(progressFile);
            await playback.RecordAsync(sibling, true, Token);
            await playback.RecordAsync(fixture.Episode.Position(fixture.Episode.InitialSeconds), true, Token);
            if (scenario.Start != "active") await playback.CompleteAsync(olderFinish, Token);
            if (scenario.Start == "dismissed") await playback.DismissSuggestionAsync(episode.EpisodeId, Token);

            foreach (var step in scenario.Steps)
            {
                var before = await File.ReadAllBytesAsync(progressFile, Token);
                switch (step.Action)
                {
                    case "adopt":
                        var entry = playback.Entries.Single(position => position.Page!.Id == episode.EpisodeId);
                        await library.RegisterVerifiedEpisodeWatchAsync(episode, entry, Token);
                        break;
                    case "adoptOlderFinish":
                        await library.RegisterVerifiedEpisodeWatchAsync(episode, olderFinish, Token);
                        break;
                    case "watch":
                        await library.SetEpisodeWatchedAsync(episode, true, Token);
                        break;
                    case "unwatch":
                        await library.SetEpisodeWatchedAsync(episode, false, Token);
                        break;
                    case "save":
                        await library.SaveAsync(page, null, null, null, null);
                        break;
                    case "remove":
                        await library.RemoveAsync(page.Id);
                        break;
                    case "reopen":
                        library = await OpenLibraryAsync(libraryFile);
                        playback = new PlaybackStore(progressFile);
                        await playback.LoadAsync(Token);
                        break;
                    case "rewatch":
                        var position = fixture.Episode.Position(fixture.Episode.RewatchSeconds);
                        await playback.RecordAsync(position, true, Token);
                        Assert.Equal(position, playback.Find(episode.EpisodeId));
                        break;
                    default:
                        throw new InvalidDataException($"Unexpected fixture action {step.Action}.");
                }

                Assert.True(library.EpisodeWatched(episode) == step.Watched, $"{scenario.Name} — {step.Action}");
                var saved = library.Snapshot.Titles.SingleOrDefault(title => title.Id == page.Id);
                Assert.Equal(step.Saved == true ? step.Watched : null, saved?.IsWatched);
                Assert.Empty(library.Snapshot.Diary);
                Assert.Empty(library.Snapshot.Queue);
                Assert.Equal(sibling, playback.Find(sibling.Page!.Id));
                if (step.Action != "rewatch")
                    Assert.Equal(before, await File.ReadAllBytesAsync(progressFile, Token));
            }
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task VerifiedWatchlistFlagSurvivesRemovalWithoutACompletion(bool watchedAtRemoval)
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var playback = new PlaybackStore(ProgressPath);
        var page = Catalogue.ParseTitle(fixture.Episode.Url)!;
        var episode = Identity(page, fixture.Episode.Details);

        await library.RegisterVerifiedEpisodeWatchAsync(episode, playback.FindEpisodeEntry(episode), Token);
        Assert.Null(library.EpisodeWatched(episode));
        await library.SaveAsync(page, null, null, null, null);
        await library.MarkWatchedAsync(page.Id, true);
        Assert.Null(library.GetEpisodeWatchValue(episode).Revision);
        var diaryIds = library.Snapshot.Diary.Select(viewing => viewing.Id).ToArray();

        await library.RegisterVerifiedEpisodeWatchAsync(episode, playback.FindEpisodeEntry(episode), Token);
        Assert.NotNull(library.GetEpisodeWatchValue(episode).Revision);
        if (!watchedAtRemoval) await library.MarkWatchedAsync(page.Id, false);
        var current = library.GetEpisodeWatchValue(episode);
        await library.RegisterVerifiedEpisodeWatchAsync(episode, playback.FindEpisodeEntry(episode), Token);
        Assert.Equal(current, library.GetEpisodeWatchValue(episode));

        await library.RemoveAsync(page.Id);
        var reopened = await OpenLibraryAsync(LibraryPath);
        Assert.Empty(reopened.Snapshot.Titles);
        Assert.Equal(watchedAtRemoval, reopened.EpisodeWatched(episode));
        Assert.Equal(diaryIds, reopened.Snapshot.Diary.Select(viewing => viewing.Id));
        await reopened.SaveAsync(page, null, null, null, null);
        Assert.Equal(watchedAtRemoval, Assert.Single(reopened.Snapshot.Titles).IsWatched);
        Assert.Empty(playback.Entries);
        Assert.False(File.Exists(ProgressPath));
    }

    [Fact]
    public async Task FinishAndUndoRestorePriorWatchedStateUnlessThereIsANewerEdit()
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var playback = new PlaybackStore(ProgressPath, library);
        var checkpoint = fixture.Episode.Position(fixture.Episode.InitialSeconds);
        var episode = Identity(checkpoint.Page!, fixture.Episode.Details);

        await playback.RecordAsync(checkpoint, true, Token);
        foreach (bool? prior in new bool?[] { null, false, true })
        {
            if (prior is { } flag) await library.SetEpisodeWatchedAsync(episode, flag, Token);
            var before = library.GetEpisodeWatchValue(episode);
            await playback.MarkEpisodeFinishedAsync(episode.EpisodeId, Token);
            Assert.True(library.EpisodeWatched(episode));
            Assert.Equal(EpisodeCompletion.Finished, Assert.Single(playback.Entries).Completion);
            Assert.True(await playback.UndoAsync(Assert.IsType<PlaybackStore.UndoAction>(playback.PendingUndo), Token));
            Assert.Equal(before, library.GetEpisodeWatchValue(episode));
            Assert.Equal(checkpoint, Assert.Single(playback.Entries));
        }

        await library.SetEpisodeWatchedAsync(episode, false, Token);
        await playback.MarkEpisodeFinishedAsync(episode.EpisodeId, Token);
        var undo = Assert.IsType<PlaybackStore.UndoAction>(playback.PendingUndo);
        await library.SetEpisodeWatchedAsync(episode, false, Token);
        await library.SetEpisodeWatchedAsync(episode, true, Token);
        var newer = library.GetEpisodeWatchValue(episode);
        Assert.True(await playback.UndoAsync(undo, Token));
        Assert.Equal(newer, library.GetEpisodeWatchValue(episode));
        Assert.Equal(checkpoint, Assert.Single(playback.Entries));

        await library.SetEpisodeWatchedAsync(episode, false, Token);
        await playback.CompleteAsync(fixture.Episode.Position(fixture.Episode.Duration), Token);
        Assert.True((await OpenLibraryAsync(LibraryPath)).EpisodeWatched(episode));
        var rewatch = fixture.Episode.Position(fixture.Episode.RewatchSeconds);
        await playback.RecordAsync(rewatch, true, Token);
        Assert.Equal(rewatch, Assert.Single(playback.Entries));
        Assert.True(library.EpisodeWatched(episode));
        await library.SetEpisodeWatchedAsync(episode, false, Token);
        Assert.Equal(rewatch, Assert.Single(playback.Entries));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task UndoPreservesNewerWatchlistEdits(bool logRewatch)
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var playback = new PlaybackStore(ProgressPath, library);
        var checkpoint = fixture.Episode.Position(fixture.Episode.InitialSeconds);
        var episode = Identity(checkpoint.Page!, fixture.Episode.Details);
        await library.SaveAsync(checkpoint.Page!, null, null, null, null);
        await playback.RecordAsync(checkpoint, true, Token);
        await playback.MarkEpisodeFinishedAsync(episode.EpisodeId, Token);
        var undo = Assert.IsType<PlaybackStore.UndoAction>(playback.PendingUndo);
        var finished = library.GetEpisodeWatchValue(episode);

        if (logRewatch)
        {
            await library.MarkWatchedAsync(episode.EpisodeId, true, rewatch: true);
        }
        else
        {
            await library.MarkWatchedAsync(episode.EpisodeId, false);
            await library.MarkWatchedAsync(episode.EpisodeId, true);
        }
        var newer = library.GetEpisodeWatchValue(episode);
        bool undone = await playback.UndoAsync(undo, Token);

        Assert.True(undone);
        Assert.Equal(checkpoint, Assert.Single(playback.Entries));
        Assert.Equal(newer, library.GetEpisodeWatchValue(episode));
        Assert.NotEqual(finished.Revision, newer.Revision);
        var reopened = await OpenLibraryAsync(LibraryPath);
        Assert.True(reopened.EpisodeWatched(episode));
        Assert.Single(reopened.Snapshot.Diary);
        Assert.True(Assert.Single(LibraryBackup.Decode(LibraryBackup.Encode(reopened.Snapshot)).Titles).IsWatched);
    }

    public enum FinishInterruption
    {
        BeforeProgressWrite,
        BeforeWatchedRecordWrite,
        BeforeLibraryWrite,
        BeforeJournalCleanup,
        SupersededByWatchlistEdit
    }

    [Theory]
    [InlineData(FinishInterruption.BeforeProgressWrite)]
    [InlineData(FinishInterruption.BeforeWatchedRecordWrite)]
    [InlineData(FinishInterruption.BeforeLibraryWrite)]
    [InlineData(FinishInterruption.BeforeJournalCleanup)]
    [InlineData(FinishInterruption.SupersededByWatchlistEdit)]
    public async Task RestartRecoversAnInterruptedEpisodeFinish(FinishInterruption interruption)
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var playback = new PlaybackStore(ProgressPath, library);
        var checkpoint = fixture.Episode.Position(fixture.Episode.InitialSeconds);
        var episode = Identity(checkpoint.Page!, fixture.Episode.Details);
        await library.SaveAsync(checkpoint.Page!, null, null, null, null);
        await library.SetEpisodeWatchedAsync(episode, false, Token);
        await playback.RecordAsync(checkpoint, true, Token);

        string watchPath = LibraryPath + ".episodes.json";
        string journal = ProgressPath + ".completion";
        var before = library.GetEpisodeWatchValue(episode);
        var priorLibrary = await File.ReadAllBytesAsync(LibraryPath, Token);
        var priorWatches = await File.ReadAllBytesAsync(watchPath, Token);
        var priorProgress = await File.ReadAllBytesAsync(ProgressPath, Token);

        await playback.MarkEpisodeFinishedAsync(episode.EpisodeId, Token);
        var after = library.GetEpisodeWatchValue(episode);
        var finished = Assert.Single(playback.Entries);
        await File.WriteAllBytesAsync(journal,
            JsonSerializer.SerializeToUtf8Bytes(new { Before = before, After = after, Checkpoint = finished }), Token);

        // Recreate each durable write boundary with the bytes produced by the real store.
        if (interruption == FinishInterruption.BeforeProgressWrite)
            await File.WriteAllBytesAsync(ProgressPath, priorProgress, Token);
        if (interruption is FinishInterruption.BeforeProgressWrite or FinishInterruption.BeforeWatchedRecordWrite)
            await File.WriteAllBytesAsync(watchPath, priorWatches, Token);
        if (interruption is FinishInterruption.BeforeProgressWrite or FinishInterruption.BeforeWatchedRecordWrite
            or FinishInterruption.BeforeLibraryWrite)
            await File.WriteAllBytesAsync(LibraryPath, priorLibrary, Token);

        var expectedWatch = interruption == FinishInterruption.BeforeProgressWrite ? before : after;
        if (interruption == FinishInterruption.SupersededByWatchlistEdit)
        {
            await library.MarkWatchedAsync(episode.EpisodeId, false);
            expectedWatch = library.GetEpisodeWatchValue(episode);
            Assert.NotEqual(after.Revision, expectedWatch.Revision);
        }
        var expectedCheckpoint = interruption == FinishInterruption.BeforeProgressWrite ? checkpoint : finished;

        var reopened = await OpenLibraryAsync(LibraryPath);
        var recovered = new PlaybackStore(ProgressPath, reopened);
        await recovered.LoadAsync(Token);
        Assert.Equal(expectedWatch, reopened.GetEpisodeWatchValue(episode));
        Assert.Equal(expectedCheckpoint, Assert.Single(recovered.Entries));
        Assert.False(File.Exists(journal));
        Assert.Empty(reopened.Snapshot.Diary);
        var backup = LibraryBackup.Decode(LibraryBackup.Encode(reopened.Snapshot, recovered.Entries));
        Assert.Equal(expectedWatch.Watched, Assert.Single(backup.Titles).IsWatched);
        var exportedCheckpoint = Assert.Single(backup.ContinueWatching!.Value);
        Assert.Equal(expectedCheckpoint.Seconds, exportedCheckpoint.PositionSeconds);
        Assert.Equal(expectedCheckpoint.Completion is null ? BackupPlaybackState.InProgress : BackupPlaybackState.Finished,
            exportedCheckpoint.State);

        var recoveredLibrary = await File.ReadAllBytesAsync(LibraryPath, Token);
        await recovered.LoadAsync(Token);
        Assert.Equal(recoveredLibrary, await File.ReadAllBytesAsync(LibraryPath, Token));
    }

    [Fact]
    public async Task PortableBackupsKeepTheExistingWatchedFlagsAndProgressShape()
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var playback = new PlaybackStore(ProgressPath);
        var episode = Identity(Catalogue.ParseTitle(fixture.Episode.Url)!, fixture.Episode.Details);
        var checkpoint = fixture.Episode.Position(fixture.Episode.InitialSeconds);
        await playback.RecordAsync(checkpoint, true, Token);
        var bytes = await File.ReadAllBytesAsync(ProgressPath, Token);
        var emptyBackup = LibraryBackup.Encode(library.Snapshot);

        await library.SetEpisodeWatchedAsync(episode, true, Token);
        Assert.Equal(emptyBackup, LibraryBackup.Encode(library.Snapshot));
        foreach (string file in fixture.LibraryBackups)
        {
            var backup = ReadBackup(file);
            await library.ApplyImportAsync(LibraryBackup.Preview(library.Snapshot, backup), Token);
            Assert.True(library.Snapshot.Titles.Single(title => title.Id == episode.EpisodeId).IsWatched);
            Assert.Equal(bytes, await File.ReadAllBytesAsync(ProgressPath, Token));
        }

        var progressBackup = ReadBackup(fixture.ProgressBackup);
        var plan = LibraryBackup.PreviewContinueWatching(playback.Entries, progressBackup);
        var incoming = plan.Result.Single(position => position.Page!.Id == fixture.RestoredEpisode);
        var restoredEpisode = Identity(incoming.Page!, fixture.Episode.Details);
        await library.SetEpisodeWatchedAsync(restoredEpisode, false, Token);
        var libraryBytes = await File.ReadAllBytesAsync(LibraryPath, Token);
        await playback.ApplyRestoreAsync(plan, Token);
        var reopened = await OpenLibraryAsync(LibraryPath);
        Assert.False(reopened.EpisodeWatched(restoredEpisode));
        Assert.True(reopened.EpisodeWatched(episode));
        Assert.Equal(libraryBytes, await File.ReadAllBytesAsync(LibraryPath, Token));
        Assert.Equal(checkpoint, playback.Find(episode.EpisodeId));
        Assert.Equal(EpisodeCompletion.Dismissed, playback.Entries.Single(position => position.Page!.Id == restoredEpisode.EpisodeId).Completion);

        var exported = LibraryBackup.Decode(LibraryBackup.Encode(reopened.Snapshot, playback.Entries));
        Assert.Equal(reopened.Snapshot.Titles.ToArray(), exported.Titles.ToArray());
        Assert.Equal(playback.Entries.Length, exported.ContinueWatching!.Value.Length);
        Assert.DoesNotContain(exported.Titles, title => title.Id == restoredEpisode.EpisodeId);
        Assert.False(LibraryBackup.PreviewContinueWatching(playback.Entries, exported).HasChanges);
    }

    [Fact]
    public async Task RejectsAConflictingParentAndRetainsTheExistingFlag()
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var page = Catalogue.ParseTitle(fixture.Episode.Url)!;
        var verified = Identity(page, fixture.Episode.Details);
        var incorrect = Identity(page, new(null, null, null, "337"));
        var wrongKind = Catalogue.ParseTitle("https://tubitv.com/movies/34567/film")! with { Kind = TitleKind.Episode };
        Assert.Null(SeriesEpisodeIdentity.From(new SeriesCatalogue.EpisodeResult.Verified(wrongKind,
            new TitleDetails(wrongKind.DefaultName, null, null, null, null, null, null, fixture.Episode.Details))));
        await library.SetEpisodeWatchedAsync(verified, true, Token);
        Assert.Null(library.EpisodeWatched(incorrect));
        await Assert.ThrowsAsync<ArgumentException>(() => library.SetEpisodeWatchedAsync(incorrect, false, Token));
        Assert.True((await OpenLibraryAsync(LibraryPath)).EpisodeWatched(verified));
    }

    [Fact]
    public async Task SavedFlagRemainsAuthoritativeAfterInterruptedEpisodeWatchEdit()
    {
        var fixture = LoadFixture();
        var library = await OpenLibraryAsync(LibraryPath);
        var page = Catalogue.ParseTitle(fixture.Episode.Url)!;
        var episode = Identity(page, fixture.Episode.Details);
        await library.SaveAsync(page, null, null, null, null);
        var playback = new PlaybackStore(ProgressPath, library);
        var checkpoint = fixture.Episode.Position(fixture.Episode.InitialSeconds);
        await playback.RecordAsync(checkpoint, true, Token);
        var before = await File.ReadAllBytesAsync(ProgressPath, Token);
        var blockedPath = LibraryPath + ".saved";
        File.Move(LibraryPath, blockedPath);
        Directory.CreateDirectory(LibraryPath);
        try
        {
            var error = await Record.ExceptionAsync(() => playback.MarkEpisodeFinishedAsync(episode.EpisodeId, Token));
            Assert.True(error is IOException or UnauthorizedAccessException, error?.ToString());
            Assert.Equal(before, await File.ReadAllBytesAsync(ProgressPath, Token));
            Assert.Equal(checkpoint, Assert.Single(playback.Entries));
            Assert.Null(playback.PendingUndo);
            Assert.False(library.EpisodeWatched(episode));
        }
        finally
        {
            Directory.Delete(LibraryPath);
            File.Move(blockedPath, LibraryPath);
        }
        var reopened = await OpenLibraryAsync(LibraryPath);
        Assert.False(reopened.EpisodeWatched(episode));
        var retry = new PlaybackStore(ProgressPath, reopened);
        await retry.LoadAsync(Token);
        await retry.MarkEpisodeFinishedAsync(episode.EpisodeId, Token);
        Assert.Equal(EpisodeCompletion.Finished, Assert.Single(retry.Entries).Completion);
        Assert.True((await OpenLibraryAsync(LibraryPath)).EpisodeWatched(episode));
    }

    private static async Task<LibraryStore> OpenLibraryAsync(string path)
    {
        var library = new LibraryStore(path);
        await library.LoadAsync(Token);
        return library;
    }

    private static SeriesEpisodeIdentity Identity(TitlePage page, EpisodeDetails details) =>
        SeriesEpisodeIdentity.From(new SeriesCatalogue.EpisodeResult.Verified(page,
            new TitleDetails(page.DefaultName, null, null, null, null, null, null, details)))!;

    private static Fixture LoadFixture() => JsonSerializer.Deserialize<Fixture>(File.ReadAllBytes(
        Path.Combine(AppContext.BaseDirectory, "Fixtures", "Series", "episode-watched-cases.json")),
        new JsonSerializerOptions(JsonSerializerDefaults.Web))!;

    private static BackupDocument ReadBackup(string name) => LibraryBackup.Decode(
        File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", name + ".json")));

    public void Dispose() => Directory.Delete(directory, recursive: true);

    private sealed record EpisodeFixture(string Url, string SeriesId, int Season, int Number,
        int Duration, int InitialSeconds, int RewatchSeconds)
    {
        public EpisodeDetails Details => new("Fixture series", Season, Number, SeriesId);
        public PlaybackPosition Position(int seconds, EpisodeCompletion? completion = null) =>
            new(Url, "Fixture episode", null, seconds, Duration, Details, completion);
    }

    private sealed record SiblingFixture(string Url, int Number, int Seconds);
    private sealed record Step(string Action, bool? Watched, bool? Saved);
    private sealed record Scenario(string Name, string Start, Step[] Steps);
    private sealed record Fixture(EpisodeFixture Episode, SiblingFixture Sibling, string[] LibraryBackups,
        string ProgressBackup, string RestoredEpisode, Scenario[] Cases);
}
