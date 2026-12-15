using System.Text;
using System.Text.Json;
using TubiDesk.Core;
using static TubiDesk.Core.ContinueWatchingMergePlan.Outcome;

namespace TubiDesk.Core.Tests;

public sealed class ContinueWatchingBackupTests
{
    [Theory]
    [InlineData("macos-v1")]
    [InlineData("macos-v2")]
    [InlineData("macos-v3")]
    [InlineData("windows-v3")]
    [InlineData("macos-unicode-v3")]
    [InlineData("continue-watching-legacy-v3")]
    public void OlderBackupsProduceNoProgressChanges(string name)
    {
        var backup = Fixture(name);
        var local = LibraryBackup.PreviewContinueWatching([], Fixture("continue-watching-destination-v4")).Result;
        var plan = LibraryBackup.PreviewContinueWatching(local, backup);
        Assert.Null(backup.ContinueWatching);
        Assert.Empty(plan.Entries);
        Assert.Equal(local.ToArray(), plan.Result.ToArray());
        Assert.False(plan.HasChanges);
    }

    [Fact]
    public void V4RoundTripsProgressAndKeepsTheExistingLibraryExportVersions()
    {
        var positions = LibraryBackup.PreviewContinueWatching([], Fixture("continue-watching-v4")).Result;
        Assert.Equal(15, positions.Length);
        Assert.Equal("Épisode 新", positions[0].Name);
        Assert.Equal("https://tubitv.com/en-us/tv-shows/5210/cafe%CC%81", positions[0].Url);
        Assert.Contains(positions, entry => entry.Page!.Id == "movies/5210");
        Assert.Equal(EpisodeCompletion.Dismissed, positions.Single(entry => entry.Page!.Id == "tv-shows/5212").Completion);

        var library = Fixture("macos-v3").Snapshot;
        byte[] bytes = LibraryBackup.Encode(library, positions);
        var roundTrip = LibraryBackup.Decode(bytes);
        Assert.Equal(4, roundTrip.Version);
        Assert.Equal(library.Titles.ToArray(), roundTrip.Titles.ToArray());
        Assert.Equal(library.Diary.ToArray(), roundTrip.Snapshot.Diary.ToArray());
        Assert.Equal(library.Queue.ToArray(), roundTrip.Snapshot.Queue.ToArray());
        Assert.Equal(positions.ToArray(), LibraryBackup.PreviewContinueWatching([], roundTrip).Result.ToArray());

        foreach (var (name, version) in new[] { ("macos-v2", 2), ("macos-v3", 3) })
        {
            using var document = JsonDocument.Parse(LibraryBackup.Encode(Fixture(name).Snapshot));
            Assert.Equal(version, document.RootElement.GetProperty("version").GetInt32());
            Assert.False(document.RootElement.TryGetProperty("continueWatching", out _));
        }

        var empty = LibraryBackup.Decode(LibraryBackup.Encode(Fixture("macos-v2").Snapshot, []));
        Assert.Equal(4, empty.Version);
        Assert.Empty(empty.ContinueWatching!.Value);
        Assert.Empty(empty.Diary!.Value);
        Assert.False(LibraryBackup.PreviewContinueWatching(positions, empty).HasChanges);

        if (Environment.GetEnvironmentVariable("TUBI_DESK_V4_WINDOWS_EXPORT") is { } output)
            File.WriteAllBytes(output, bytes);
        if (Environment.GetEnvironmentVariable("TUBI_DESK_V4_MAC_INPUT") is { } input)
        {
            var mac = LibraryBackup.Decode(File.ReadAllBytes(input));
            Assert.Equal(library.Titles.ToArray(), mac.Titles.ToArray());
            Assert.Equal(library.Diary.ToArray(), mac.Snapshot.Diary.ToArray());
            Assert.Equal(positions.ToArray(), LibraryBackup.PreviewContinueWatching([], mac).Result.ToArray());
        }
    }

    [Fact]
    public void MergeKeepsOrderAndTerminalStatesAndUsesOnlySelectedTimingPairs()
    {
        var backup = Fixture("continue-watching-v4");
        var local = LibraryBackup.PreviewContinueWatching([], Fixture("continue-watching-destination-v4")).Result;
        local = local.SetItem(10, local[10] with { Episode = new("Trusted parent", 2, 10, "300001492") });
        var plan = LibraryBackup.PreviewContinueWatching(local, backup);
        Assert.Equal(new[] { Added, AppliedDismissal, KeptLocal, KeptLocal, KeptLocal, KeptLocal, KeptLocal,
            AlreadyPresent, AlreadyPresent, AlreadyPresent, KeptLocal, KeptLocal, Added, Added, Added },
            plan.Entries.Select(entry => entry.Result));
        Assert.Equal(new[] { "movies/5100", "tv-shows/5109" },
            plan.Entries.Where(entry => entry.CanUseBackupPosition).Select(entry => entry.Backup.Page!.Id));
        Assert.Equal(local.Select(entry => entry.Page!.Id).Concat(["tv-shows/5210", "tv-shows/5211", "tv-shows/5212", "movies/5210"]),
            plan.Result.Select(entry => entry.Page!.Id));
        Assert.Equal(local[0], plan.Result[0]);
        Assert.Equal(EpisodeCompletion.Dismissed, plan.Result[2].Completion);
        Assert.Equal(local[2].Duration, plan.Result[2].Duration);

        var chosen = new HashSet<string>(StringComparer.Ordinal) { "tv-shows/5109", "tv-shows/5103", "tv-shows/5108" };
        var replacement = LibraryBackup.PreviewContinueWatching(local, backup, chosen);
        Assert.Equal(local[0], replacement.Result[0]);
        Assert.Equal(local[4], replacement.Result[4]);
        Assert.Equal(local[9], replacement.Result[9]);
        Assert.Equal(local[10] with { Seconds = 180, Duration = 1889 }, replacement.Result[10]);
        Assert.False(LibraryBackup.PreviewContinueWatching(replacement.Result, backup, chosen).HasChanges);
    }

    [Fact]
    public void ValidatesUntrustedMetadataAndCanonicalisesThePortableUrl()
    {
        var backup = Decode("""
            {"titleID":"tv-shows/5","url":"https://www.tubitv.com/en-gb/tv-shows/5/caf%C3%A9?tracking=1#anchor",
             "name":"Épisode {name: value}","positionSeconds":5,"durationSeconds":8,"state":"inProgress",
             "episode":{"seasonNumber":0,"episodeNumber":9999,"seriesID":"300001492"}}
            """);
        var position = Assert.Single(LibraryBackup.PreviewContinueWatching([], backup).Result);
        Assert.Equal("https://tubitv.com/en-gb/tv-shows/5/caf%C3%A9", position.Url);
        Assert.Null(position.Episode!.SeriesId);
        var withTrustedParent = position with { ReleaseYear = 9999, Episode = position.Episode with { SeriesId = "300001492" } };
        byte[] data = LibraryBackup.Encode(backup.Snapshot, [withTrustedParent]);
        Assert.DoesNotContain("300001492", Encoding.UTF8.GetString(data), StringComparison.Ordinal);
        Assert.Null(Assert.Single(LibraryBackup.PreviewContinueWatching([], LibraryBackup.Decode(data)).Result).Episode!.SeriesId);
    }

    [Theory]
    [InlineData("null")]
    [InlineData("""{"titleID":"movies/1","titleID":"movies/1"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","\u006Eame":"Duplicate","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":6,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5.5,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5.0,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5e0,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress",}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":8,"durationSeconds":8,"state":"finished"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com/movies/2","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"movies/1","url":"https://tubitv.com.example/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}""")]
    [InlineData("""{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress","episode":{"seasonNumber":1000}}""")]
    [InlineData("""{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":5,"durationSeconds":8,"state":"inProgress","episode":{"episodeNumber":0}}""")]
    [InlineData("""{"titleID":"tv-shows/1","url":"https://tubitv.com/tv-shows/1","name":"Episode","positionSeconds":8,"durationSeconds":8,"state":"other","episode":{}}""")]
    public void RejectsInvalidProgress(string entry) =>
        Assert.Equal(BackupFailure.Invalid, Assert.Throws<BackupException>(() => Decode(entry)).Reason);

    [Fact]
    public void RejectsMissingNullAndDuplicateProgress()
    {
        const string prefix = """{"format":"tubi-desk-library","version":4,"titles":[],"collections":[],"savedViews":[],"watchNextTitleIDs":[],"viewingDiary":[]""";
        foreach (string ending in new[] { "}", ""","continueWatching":null}""", ""","continueWatching":[],"continueWatching":[]}""" })
            Assert.Equal(BackupFailure.Invalid,
                Assert.Throws<BackupException>(() => LibraryBackup.Decode(Encoding.UTF8.GetBytes(prefix + ending))).Reason);

        const string film = """{"titleID":"movies/1","url":"https://tubitv.com/movies/1","name":"Film","positionSeconds":5,"durationSeconds":8,"state":"inProgress"}""";
        Assert.Equal(BackupFailure.Invalid, Assert.Throws<BackupException>(() => Decode(film + "," + film)).Reason);
    }

    private static BackupDocument Fixture(string name) => LibraryBackup.Decode(File.ReadAllBytes(
        Path.Combine(AppContext.BaseDirectory, "Fixtures", name + ".json")));

    private static BackupDocument Decode(string entries) => LibraryBackup.Decode(Encoding.UTF8.GetBytes($$"""
        {"format":"tubi-desk-library","version":4,"titles":[],"collections":[],"savedViews":[],
         "watchNextTitleIDs":[],"viewingDiary":[],"continueWatching":[{{entries}}]}
        """));
}
