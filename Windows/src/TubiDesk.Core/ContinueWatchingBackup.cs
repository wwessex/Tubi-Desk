using System.Collections.Immutable;
using System.Text.Json.Serialization;

namespace TubiDesk.Core;

public enum BackupPlaybackState { InProgress, Finished, Dismissed }

public sealed record BackupEpisodeDetails(string? SeriesName = null, int? SeasonNumber = null, int? EpisodeNumber = null)
{
    [JsonIgnore] internal bool IsValid => (SeriesName is null || !string.IsNullOrWhiteSpace(SeriesName))
        && (SeasonNumber is null or >= 0 and <= 999)
        && (EpisodeNumber is null or >= 1 and <= 9_999);
}

public sealed record ContinueWatchingBackupEntry(
    [property: JsonPropertyName("titleID")] string TitleId, string Url, string Name,
    int PositionSeconds, int DurationSeconds, BackupPlaybackState State,
    int? ReleaseYear = null, BackupEpisodeDetails? Episode = null)
{
    internal static ContinueWatchingBackupEntry FromPosition(PlaybackPosition position)
    {
        var page = position.Page ?? throw new BackupException(BackupFailure.Invalid);
        var episode = position.Episode is { } details
            ? new BackupEpisodeDetails(details.SeriesName, details.SeasonNumber, details.EpisodeNumber) : null;
        var state = position.Completion switch
        {
            null => BackupPlaybackState.InProgress,
            EpisodeCompletion.Finished => BackupPlaybackState.Finished,
            EpisodeCompletion.Dismissed => BackupPlaybackState.Dismissed,
            _ => throw new BackupException(BackupFailure.Invalid)
        };
        return new(page.Id, page.Url, position.Name, position.Seconds, position.Duration, state, position.ReleaseYear, episode);
    }

    private PlaybackPosition ToPosition()
    {
        if (Catalogue.ParseTitle(Url) is not { } page || page.Id != TitleId ||
            ReleaseYear is < 1 or > 9_999 || Episode?.IsValid == false)
            throw new BackupException(BackupFailure.Invalid);

        EpisodeCompletion? completion = State switch
        {
            BackupPlaybackState.InProgress => null,
            BackupPlaybackState.Finished => EpisodeCompletion.Finished,
            BackupPlaybackState.Dismissed => EpisodeCompletion.Dismissed,
            _ => throw new BackupException(BackupFailure.Invalid)
        };
        var details = Episode is { } episode
            ? new EpisodeDetails(episode.SeriesName?.Trim(), episode.SeasonNumber, episode.EpisodeNumber) : null;
        var position = new PlaybackPosition(page.Url, Name, ReleaseYear, PositionSeconds, DurationSeconds, details, completion);
        return position.IsValid ? position : throw new BackupException(BackupFailure.Invalid);
    }

    internal static ImmutableArray<PlaybackPosition> Positions(ImmutableArray<ContinueWatchingBackupEntry> entries)
    {
        if (entries.IsDefault)
            throw new BackupException(BackupFailure.Invalid);
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var positions = ImmutableArray.CreateBuilder<PlaybackPosition>(entries.Length);
        foreach (var entry in entries)
        {
            if (entry is null || !ids.Add(entry.TitleId))
                throw new BackupException(BackupFailure.Invalid);
            positions.Add(entry.ToPosition());
        }
        return positions.MoveToImmutable();
    }
}

public sealed class ContinueWatchingMergePlan
{
    public enum Outcome { Added, AlreadyPresent, KeptLocal, ReplacedPosition, AppliedDismissal }

    public sealed record Entry(PlaybackPosition Backup, PlaybackPosition? Local, Outcome Result)
    {
        public bool CanUseBackupPosition => Local is { Completion: null } local && Backup.Completion is null
            && (local.Seconds != Backup.Seconds || local.Duration != Backup.Duration);
    }

    public ImmutableArray<PlaybackPosition> Baseline { get; }
    public ImmutableArray<PlaybackPosition> Result { get; }
    public ImmutableArray<Entry> Entries { get; }
    public bool HasChanges => !Result.SequenceEqual(Baseline);

    internal ContinueWatchingMergePlan(ImmutableArray<PlaybackPosition> local, ImmutableArray<PlaybackPosition> incoming,
        IReadOnlySet<string>? useBackupPositions)
    {
        var indices = new Dictionary<string, int>(StringComparer.Ordinal);
        for (int index = 0; index < local.Length; index++)
        {
            if (local[index].Page is not { } page || !indices.TryAdd(page.Id, index))
                throw new BackupException(BackupFailure.Invalid);
        }

        var merged = local.ToBuilder();
        var entries = ImmutableArray.CreateBuilder<Entry>(incoming.Length);
        foreach (var backup in incoming)
        {
            string id = backup.Page!.Id;
            if (!indices.TryGetValue(id, out int index))
            {
                merged.Add(backup);
                entries.Add(new(backup, null, Outcome.Added));
                continue;
            }

            var destination = local[index];
            Outcome outcome;
            switch (destination.Completion, backup.Completion)
            {
                case (null, null) when destination.Seconds == backup.Seconds && destination.Duration == backup.Duration:
                    outcome = Outcome.AlreadyPresent;
                    break;
                case (null, null) when useBackupPositions?.Contains(id) == true:
                    merged[index] = destination with { Seconds = backup.Seconds, Duration = backup.Duration };
                    outcome = Outcome.ReplacedPosition;
                    break;
                case (EpisodeCompletion.Finished, EpisodeCompletion.Dismissed):
                    merged[index] = destination with { Completion = EpisodeCompletion.Dismissed };
                    outcome = Outcome.AppliedDismissal;
                    break;
                case (EpisodeCompletion.Finished, EpisodeCompletion.Finished) or (EpisodeCompletion.Dismissed, EpisodeCompletion.Dismissed):
                    outcome = Outcome.AlreadyPresent;
                    break;
                default:
                    outcome = Outcome.KeptLocal;
                    break;
            }
            entries.Add(new(backup, destination, outcome));
        }

        Baseline = local;
        Result = merged.ToImmutable();
        Entries = entries.MoveToImmutable();
    }
}
