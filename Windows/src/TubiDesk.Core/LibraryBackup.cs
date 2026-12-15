using System.Collections.Immutable;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace TubiDesk.Core;

public enum BackupFailure { Invalid, Unsupported, TooLarge, PreviewChanged }
public sealed class BackupException(BackupFailure reason) : IOException
{
    public BackupFailure Reason { get; } = reason;
}

public sealed record BackupDocument(
    string Format, int Version, ImmutableArray<SavedTitle> Titles,
    ImmutableArray<Collection> Collections, ImmutableArray<SavedView> SavedViews,
    [property: JsonPropertyName("watchNextTitleIDs")] ImmutableArray<string>? Queue,
    [property: JsonPropertyName("viewingDiary")] ImmutableArray<Viewing>? Diary,
    ImmutableArray<ContinueWatchingBackupEntry>? ContinueWatching = null)
{
    [JsonIgnore] public LibrarySnapshot Snapshot => new(Titles, Collections, SavedViews, Queue ?? [], Diary ?? []);
}

public sealed record MergePreview(LibrarySnapshot Local, LibrarySnapshot Result, int NewTitles, int UpdatedTitles,
    int NewCollections, int UpdatedCollections, int NewViews, int UpdatedViews,
    ImmutableArray<SavedTitle> AppendedQueue, int AlreadyQueued, int NewViewings)
{
    public bool HasChanges => NewTitles + UpdatedTitles + NewCollections + UpdatedCollections
        + NewViews + UpdatedViews + AppendedQueue.Length + NewViewings > 0;
}

public static class LibraryBackup
{
    public const int MaximumBytes = 16_000_000;
    public const string Format = "tubi-desk-library";
    private static readonly DateTimeOffset SwiftEpoch = new(2001, 1, 1, 0, 0, 0, TimeSpan.Zero);
    private static readonly JsonSerializerOptions Json = CreateOptions();

    private static JsonSerializerOptions CreateOptions()
    {
        var options = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            RespectNullableAnnotations = true,
            RespectRequiredConstructorParameters = true,
            AllowDuplicateProperties = false,
            WriteIndented = true,
            Converters = { new SwiftDateConverter(), new BackupEnumConverter<TitleKind>(),
                new BackupEnumConverter<WatchlistSort>(), new BackupEnumConverter<BackupPlaybackState>() }
        };
        return options;
    }

    public static async Task<BackupDocument> ReadAsync(Stream stream, CancellationToken cancellation)
    {
        using var buffer = new MemoryStream();
        var block = new byte[65_536];
        while (true)
        {
            int read = await stream.ReadAsync(block.AsMemory(0, (int)Math.Min(block.Length, MaximumBytes + 1 - buffer.Length)),
                cancellation).ConfigureAwait(false);
            if (read == 0)
                break;
            buffer.Write(block, 0, read);
            if (buffer.Length > MaximumBytes)
                throw new BackupException(BackupFailure.TooLarge);
        }
        cancellation.ThrowIfCancellationRequested();
        return Decode(buffer.GetBuffer().AsMemory(0, (int)buffer.Length));
    }

    public static BackupDocument Decode(ReadOnlyMemory<byte> json)
    {
        if (json.Length > MaximumBytes)
            throw new BackupException(BackupFailure.TooLarge);
        try
        {
            using var document = JsonDocument.Parse(json, new() { AllowDuplicateProperties = false });
            var root = document.RootElement;
            if (root.GetProperty("format").GetString() != Format)
                throw new BackupException(BackupFailure.Invalid);
            int version = root.GetProperty("version").GetInt32();
            if (version is < 1 or > 4)
                throw new BackupException(BackupFailure.Unsupported);
            ImmutableArray<T> Read<T>(string key)
            {
                var array = root.GetProperty(key);
                return array.ValueKind == JsonValueKind.Array ? array.Deserialize<ImmutableArray<T>>(Json)
                    : throw new BackupException(BackupFailure.Invalid);
            }
            var backup = new BackupDocument(Format, version, Read<SavedTitle>("titles"), Read<Collection>("collections"),
                Read<SavedView>("savedViews"), version >= 2 ? Read<string>("watchNextTitleIDs") : null,
                version >= 3 ? Read<Viewing>("viewingDiary") : null,
                version == 4 ? ContinueWatchingBackupEntry.Positions(Read<ContinueWatchingBackupEntry>("continueWatching"))
                    .Select(ContinueWatchingBackupEntry.FromPosition).ToImmutableArray() : null);
            Validate(backup.Snapshot);
            return backup;
        }
        catch (Exception ex) when (ex is JsonException or InvalidOperationException or FormatException or
                                   KeyNotFoundException or ArgumentException or OverflowException)
        {
            throw new BackupException(BackupFailure.Invalid);
        }
    }

    public static byte[] Encode(LibrarySnapshot library, ImmutableArray<PlaybackPosition>? continueWatching = null)
    {
        Validate(library);
        ImmutableArray<ContinueWatchingBackupEntry>? progress = null;
        if (continueWatching is { } positions)
        {
            if (positions.IsDefault)
                throw new BackupException(BackupFailure.Invalid);
            var entries = positions.Select(ContinueWatchingBackupEntry.FromPosition).ToImmutableArray();
            _ = ContinueWatchingBackupEntry.Positions(entries);
            progress = entries;
        }
        int version = progress is not null ? 4 : (library.Diary.IsEmpty ? 2 : 3);
        var backup = new BackupDocument(Format, version, library.Titles,
            library.Collections, library.SavedViews, library.Queue, version >= 3 ? library.Diary : null, progress);
        var data = JsonSerializer.SerializeToUtf8Bytes(backup, Json);
        if (data.Length > MaximumBytes)
            throw new BackupException(BackupFailure.TooLarge);
        return data;
    }

    public static bool IsImdbId(string? id) => ImdbNumber(id) is not null;

    public static long? ImdbNumber(string? id) =>
        id is { Length: >= 9 } && id.StartsWith("tt", StringComparison.Ordinal)
        && id.AsSpan(2).IndexOfAnyExceptInRange('0', '9') < 0
        && long.TryParse(id.AsSpan(2), System.Globalization.NumberStyles.None,
            System.Globalization.CultureInfo.InvariantCulture, out long result) && result > 0 ? result : null;

    private static void Validate(LibrarySnapshot library)
    {
        if (library.Titles.Any(title => title is null || string.IsNullOrWhiteSpace(title.Name)
                || Catalogue.ParseTitle(title.Url) is not { } page || page.Id != title.Id
                || title.ReleaseYear is < 1 or > 9999 || (title.ImdbId is not null && !IsImdbId(title.ImdbId))
                || (title.RuntimeSeconds is int seconds && (page.Kind != TitleKind.Film || seconds is < 1 or > 86_400)))
            || library.Collections.Any(c => c is null || string.IsNullOrWhiteSpace(c.Name))
            || library.SavedViews.Any(v => v is null || v.Options is null || string.IsNullOrWhiteSpace(v.Name) || v.Search is null)
            || library.Diary.Any(v => v is null || string.IsNullOrWhiteSpace(v.Name) || v.ReleaseYear is < 1 or > 9999
                || Catalogue.ParseTitle(v.Url)?.Id != v.TitleId || v.TitleId is null))
            throw new BackupException(BackupFailure.Invalid);

        var titles = library.Titles.Select(t => t.Id).ToHashSet(StringComparer.Ordinal);
        var collections = library.Collections.Select(c => c.Id).ToHashSet();
        if (titles.Count != library.Titles.Length || collections.Count != library.Collections.Length
            || library.SavedViews.Select(v => v.Id).Distinct().Count() != library.SavedViews.Length
            || library.Diary.Select(v => v.Id).Distinct().Count() != library.Diary.Length
            || !ValidReferences(library.Queue, titles)
            || library.Collections.Any(c => !ValidReferences(c.TitleIds, titles))
            || library.SavedViews.Any(v =>
                (v.Options.CollectionId is Guid id && !collections.Contains(id))
                || (v.Options.ReleaseDecade is int decade && (decade is < 0 or >= 10_000 || decade % 10 != 0))
                || v.Options.MinimumImdbScore is < 1 or > 10
                || v.Options.MaximumRuntimeMinutes is < 1 or > 1440))
            throw new BackupException(BackupFailure.Invalid);
    }

    private static bool ValidReferences(ImmutableArray<string> ids, HashSet<string> known) =>
        !ids.IsDefault && ids.Distinct(StringComparer.Ordinal).Count() == ids.Length && ids.All(known.Contains);

    public static ContinueWatchingMergePlan PreviewContinueWatching(ImmutableArray<PlaybackPosition> local,
        BackupDocument backup, IReadOnlySet<string>? useBackupPositions = null)
    {
        var incoming = backup.Version == 4
            ? ContinueWatchingBackupEntry.Positions(backup.ContinueWatching ?? throw new BackupException(BackupFailure.Invalid))
            : [];
        return new ContinueWatchingMergePlan(local, incoming, useBackupPositions);
    }

    public static MergePreview Preview(LibrarySnapshot local, BackupDocument incoming)
    {
        Validate(incoming.Snapshot);
        var titles = local.Titles.ToDictionary(t => t.Id, StringComparer.Ordinal);
        int newTitles = 0, updatedTitles = 0;
        foreach (var title in incoming.Titles)
        {
            if (!titles.TryGetValue(title.Id, out var existing))
            {
                titles.Add(title.Id, title with { Url = Catalogue.ParseTitle(title.Url)!.Url });
                newTitles++;
                continue;
            }

            var merged = existing with
            {
                IsFavourite = existing.IsFavourite || title.IsFavourite,
                IsWatched = existing.IsWatched || title.IsWatched,
                ReleaseYear = existing.ReleaseYear ?? title.ReleaseYear,
                ImdbId = existing.ImdbId ?? title.ImdbId,
                RuntimeSeconds = existing.RuntimeSeconds ?? title.RuntimeSeconds
            };
            if (merged != existing)
            {
                titles[title.Id] = merged;
                updatedTitles++;
            }
        }

        var original = local.Collections.ToDictionary(c => c.Id);
        var collections = new Dictionary<Guid, Collection>(original);
        var nameComparer = StringComparer.CurrentCultureIgnoreCase;
        var names = new Dictionary<string, Guid>(nameComparer);
        foreach (var collection in local.Collections)
            names[collection.Name.Trim()] = collection.Id;
        var remapped = new Dictionary<Guid, Guid>();
        foreach (var collection in incoming.Collections)
        {
            string name = collection.Name.Trim();
            Guid id = original.ContainsKey(collection.Id) ? collection.Id : names.GetValueOrDefault(name, collection.Id);
            remapped.Add(collection.Id, id);
            if (collections.TryGetValue(id, out var existing))
            {
                var members = existing.TitleIds.Union(collection.TitleIds).Order(StringComparer.Ordinal).ToImmutableArray();
                if (!members.SequenceEqual(existing.TitleIds))
                    collections[id] = existing with { TitleIds = members };
                continue;
            }
            collections.Add(id, collection with { TitleIds = [.. collection.TitleIds.Order(StringComparer.Ordinal)] });
            names[name] = id;
        }

        var views = local.SavedViews.ToDictionary(v => v.Id);
        var usedNames = local.SavedViews.Select(v => v.Name.Trim()).ToHashSet(nameComparer);
        var reservedNames = usedNames.Union(incoming.SavedViews.Select(v => v.Name.Trim())).ToHashSet(nameComparer);
        int newViews = 0, updatedViews = 0;
        foreach (var view in incoming.SavedViews)
        {
            if (views.TryGetValue(view.Id, out var existing))
            {
                if (view.IsPinned && !existing.IsPinned)
                {
                    views[view.Id] = existing with { IsPinned = true };
                    updatedViews++;
                }
                continue;
            }

            string name = view.Name;
            if (usedNames.Contains(name.Trim()))
            {
                int suffix = 2;
                do { name = $"{view.Name} ({suffix++})"; } while (reservedNames.Contains(name.Trim()));
            }
            usedNames.Add(name.Trim());
            reservedNames.Add(name.Trim());
            var options = view.Options with { CollectionId = view.Options.CollectionId is Guid id ? remapped[id] : null };
            views.Add(view.Id, view with { Name = name, Options = options });
            newViews++;
        }

        var queued = local.Queue.ToHashSet(StringComparer.Ordinal);
        var appended = (incoming.Queue ?? []).Where(queued.Add).Select(id => titles[id]).ToImmutableArray();
        var viewingIds = local.Diary.Select(v => v.Id).ToHashSet();
        var viewings = (incoming.Diary ?? []).Where(v => viewingIds.Add(v.Id)).ToArray();
        var mergedLibrary = new LibrarySnapshot([.. titles.Values], [.. collections.Values], [.. views.Values],
            local.Queue.AddRange(appended.Select(t => t.Id)), local.Diary.AddRange(viewings));
        return new(local, mergedLibrary, newTitles, updatedTitles, collections.Count - original.Count,
            original.Count(pair => pair.Value != collections[pair.Key]), newViews, updatedViews, appended,
            (incoming.Queue?.Length ?? 0) - appended.Length, viewings.Length);
    }

    private sealed class SwiftDateConverter : JsonConverter<DateTimeOffset>
    {
        public override DateTimeOffset Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        {
            double seconds = reader.GetDouble();
            if (!double.IsFinite(seconds))
                throw new JsonException();
            return SwiftEpoch.AddTicks(checked((long)Math.Round(seconds * TimeSpan.TicksPerSecond)));
        }

        public override void Write(Utf8JsonWriter writer, DateTimeOffset value, JsonSerializerOptions options) =>
            writer.WriteNumberValue((value - SwiftEpoch).Ticks / (double)TimeSpan.TicksPerSecond);
    }

    private sealed class BackupEnumConverter<T> : JsonConverter<T> where T : struct, Enum
    {
        private static readonly Dictionary<string, T> Values = Enum.GetValues<T>()
            .ToDictionary(value => JsonNamingPolicy.CamelCase.ConvertName(value.ToString()), StringComparer.Ordinal);

        public override T Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
            reader.TokenType == JsonTokenType.String && Values.TryGetValue(reader.GetString()!, out T result)
                ? result : throw new JsonException();

        public override void Write(Utf8JsonWriter writer, T value, JsonSerializerOptions options) =>
            writer.WriteStringValue(JsonNamingPolicy.CamelCase.ConvertName(value.ToString()));
    }

}
