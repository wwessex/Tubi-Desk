using System.Collections.Immutable;
using System.Text.Json;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed class LibraryStore(string path)
{
    private sealed record EpisodeWatch(string EpisodeId, string SeriesId, bool IsWatched, Guid? Revision = null)
    {
        public bool IsValid() => Catalogue.ParseTitle(Catalogue.Home + EpisodeId) is { Kind: TitleKind.Episode } page
            && page.Id == EpisodeId && SeriesCatalogue.NormaliseSeriesId(SeriesId) is { } id && id == SeriesId;
    }

    private sealed record Completion(string TitleId, int Index, bool WasWatched, Guid ViewingId);
    private sealed record State(LibrarySnapshot Library, ImmutableDictionary<string, EpisodeWatch> EpisodeWatches,
        Completion? Completion = null, Viewing? RemovedViewing = null)
    {
        public State InvalidateCompletion(string titleId) =>
            Completion?.TitleId == titleId ? this with { Completion = null } : this;
    }

    private readonly SemaphoreSlim gate = new(1);
    private readonly string episodeWatchPath = Path.GetFullPath(path) + ".episodes.json";
    private volatile State state = new(LibrarySnapshot.Empty, ImmutableDictionary<string, EpisodeWatch>.Empty);
    private bool loaded;
    public LibrarySnapshot Snapshot => state.Library;
    public bool CanUndoCompletion => state.Completion is not null;
    public bool CanUndoDiaryRemoval => state.RemovedViewing is not null;

    public async Task LoadAsync(CancellationToken cancellation = default)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            if (loaded)
                return;
            var library = LibrarySnapshot.Empty;
            if (File.Exists(path))
            {
                await using var file = File.OpenRead(path);
                var backup = await LibraryBackup.ReadAsync(file, cancellation).ConfigureAwait(false);
                library = backup.Snapshot;
            }
            var episodeWatches = ImmutableDictionary.CreateBuilder<string, EpisodeWatch>(StringComparer.Ordinal);
            if (File.Exists(episodeWatchPath))
            {
                await using var file = File.OpenRead(episodeWatchPath);
                var records = await JsonSerializer.DeserializeAsync<EpisodeWatch[]>(file, cancellationToken: cancellation).ConfigureAwait(false)
                    ?? throw new InvalidDataException("The local episode watched records are invalid.");
                foreach (var record in records)
                    if (record is null || !record.IsValid() || !episodeWatches.TryAdd(record.EpisodeId, record))
                        throw new InvalidDataException("The local episode watched records are invalid.");
            }
            state = new(library, episodeWatches.ToImmutable());
            loaded = true;
        }
        finally { gate.Release(); }
    }

    public Task SaveAsync(TitlePage page, string? name, int? year, string? imdbId, int? runtime, bool enqueue = false) =>
        ChangeAsync(old =>
        {
            var library = old.Library;
            int index = IndexOf(library.Titles, t => t.Id == page.Id);
            if (index < 0)
            {
                var title = new SavedTitle(page.Id, page.Url, string.IsNullOrWhiteSpace(name) ? page.DefaultName : name.Trim(),
                    DateTimeOffset.UtcNow, false, old.EpisodeWatches.GetValueOrDefault(page.Id)?.IsWatched == true,
                    year, imdbId, runtime);
                library = library with { Titles = library.Titles.Add(title) };
            }
            else
            {
                var title = library.Titles[index];
                var updated = title with
                {
                    ReleaseYear = year ?? title.ReleaseYear, ImdbId = imdbId ?? title.ImdbId,
                    RuntimeSeconds = runtime ?? title.RuntimeSeconds
                };
                if (updated != title)
                    library = library with { Titles = library.Titles.SetItem(index, updated) };
            }

            if (enqueue && !library.Queue.Contains(page.Id))
                return old.InvalidateCompletion(page.Id) with { Library = library with { Queue = library.Queue.Add(page.Id) } };
            return old with { Library = library };
        });

    public Task UpdateMetadataAsync(TitlePage page, int? year, string? imdbId, int? runtime) =>
        EditTitleAsync(page.Id, t => t with
        {
            ReleaseYear = year ?? t.ReleaseYear, ImdbId = imdbId ?? t.ImdbId, RuntimeSeconds = runtime ?? t.RuntimeSeconds
        });

    public Task SetFavouriteAsync(string id, bool favourite) => EditTitleAsync(id, t => t with { IsFavourite = favourite });

    private Task EditTitleAsync(string id, Func<SavedTitle, SavedTitle> edit) => ChangeAsync(old =>
    {
        var library = old.Library;
        int index = IndexOf(library.Titles, t => t.Id == id);
        if (index < 0)
            return old;
        var title = library.Titles[index];
        var changed = edit(title);
        return changed == title ? old : old with { Library = library with { Titles = library.Titles.SetItem(index, changed) } };
    });

    public Task RemoveAsync(string id) => ChangeAsync(old =>
    {
        var library = old.Library;
        var saved = library.Titles.FirstOrDefault(t => t.Id == id);
        if (saved is not null && old.EpisodeWatches.TryGetValue(id, out var record))
            old = old with { EpisodeWatches = old.EpisodeWatches.SetItem(id, record with { IsWatched = saved.IsWatched }) };
        return old.InvalidateCompletion(id) with
        {
            Library = library with
            {
                Titles = library.Titles.RemoveAll(t => t.Id == id), Queue = library.Queue.Remove(id),
                Collections = library.Collections.Select(c => c with { TitleIds = c.TitleIds.Remove(id) }).ToImmutableArray()
            }
        };
    });

    public Task EnqueueAsync(params string[] ids) => ChangeAsync(old =>
    {
        var library = old.Library;
        var known = library.Titles.Select(t => t.Id).ToHashSet(StringComparer.Ordinal);
        if (ids.Any(id => !known.Contains(id)))
            return old;
        var queued = library.Queue.ToHashSet(StringComparer.Ordinal);
        var additions = ids.Where(queued.Add).ToArray();
        if (old.Completion is { } completion && additions.Contains(completion.TitleId))
            old = old with { Completion = null };
        return old with { Library = library with { Queue = library.Queue.AddRange(additions) } };
    });

    public Task RemoveFromQueueAsync(string id) =>
        ChangeAsync(old => old with { Library = old.Library with { Queue = old.Library.Queue.Remove(id) } });

    public Task MoveAsync(string id, int offset) => ChangeAsync(old =>
    {
        var queue = old.Library.Queue;
        int index = queue.IndexOf(id), next = index + offset;
        if (index < 0 || next < 0 || next >= queue.Length)
            return old;
        return old with { Library = old.Library with { Queue = queue.SetItem(index, queue[next]).SetItem(next, id) } };
    });

    public Task MarkWatchedAsync(string id, bool watched, bool rewatch = false, bool complete = false) => ChangeAsync(old =>
    {
        var library = old.Library;
        int index = IndexOf(library.Titles, t => t.Id == id);
        int queueIndex = library.Queue.IndexOf(id);
        if (index < 0 || (complete && queueIndex < 0))
            return old;
        var title = library.Titles[index];
        if (title.IsWatched == watched && !rewatch && !complete)
            return old;

        var diary = library.Diary;
        old = AdvanceEpisodeWatchRevision(old.InvalidateCompletion(id), id);
        if (watched)
        {
            var viewing = new Viewing(Guid.NewGuid(), title.Id, title.Name, title.Url, DateTimeOffset.UtcNow, title.ReleaseYear);
            diary = diary.Add(viewing);
            if (complete)
                old = old with { Completion = new(id, queueIndex, title.IsWatched, viewing.Id) };
        }

        return old with
        {
            Library = library with
            {
                Diary = diary, Queue = complete ? library.Queue.RemoveAt(queueIndex) : library.Queue,
                Titles = library.Titles.SetItem(index, title with { IsWatched = watched })
            }
        };
    });

    public bool? EpisodeWatched(SeriesEpisodeIdentity episode)
    {
        var current = state;
        var record = current.EpisodeWatches.GetValueOrDefault(episode.EpisodeId);
        if (record is not null && record.SeriesId != episode.SeriesId)
            return null;
        return current.Library.Titles.FirstOrDefault(title => title.Id == episode.EpisodeId)?.IsWatched ?? record?.IsWatched;
    }

    public EpisodeWatchValue GetEpisodeWatchValue(SeriesEpisodeIdentity episode) => GetEpisodeWatchValue(state, episode);

    private static EpisodeWatchValue GetEpisodeWatchValue(State current, SeriesEpisodeIdentity episode)
    {
        var record = current.EpisodeWatches.GetValueOrDefault(episode.EpisodeId);
        if (record is not null && record.SeriesId != episode.SeriesId) return default;
        return new(current.Library.Titles.FirstOrDefault(title => title.Id == episode.EpisodeId)?.IsWatched ?? record?.IsWatched,
            record?.Revision);
    }

    // Series Progress edits do not create diary entries.
    public Task SetEpisodeWatchedAsync(SeriesEpisodeIdentity episode, bool watched, CancellationToken cancellation) =>
        ChangeAsync(old => WithEpisodeWatched(old, episode, new(watched, Guid.NewGuid())), cancellation);

    public Task ApplyEpisodeWatchAsync(SeriesEpisodeIdentity episode, EpisodeWatchValue value, EpisodeWatchValue expected,
        CancellationToken cancellation, bool recoverInterruptedWrite = false) => ChangeAsync(old =>
    {
        var current = GetEpisodeWatchValue(old, episode);
        if (current == value)
            return old;
        if (current == expected)
            return WithEpisodeWatched(old, episode, value);

        // The sidecar commits first. Its target revision can be present while the saved flag is still the old one.
        if (recoverInterruptedWrite && value.Watched is not null && value.Revision != expected.Revision
            && current == new EpisodeWatchValue(expected.Watched, value.Revision)
            && old.EpisodeWatches.GetValueOrDefault(episode.EpisodeId)?.SeriesId == episode.SeriesId
            && old.Library.Titles.Any(title => title.Id == episode.EpisodeId))
            return WithEpisodeWatched(old, episode, value);
        return old;
    }, cancellation);

    private static State AdvanceEpisodeWatchRevision(State old, string id) =>
        old.EpisodeWatches.TryGetValue(id, out var record)
            ? old with { EpisodeWatches = old.EpisodeWatches.SetItem(id, record with { Revision = Guid.NewGuid() }) }
            : old;

    // Keep the verified episode's watched flag available after Watchlist removal.
    public Task RegisterVerifiedEpisodeWatchAsync(SeriesEpisodeIdentity episode, PlaybackPosition? checkpoint,
        CancellationToken cancellation) => ChangeAsync(old =>
    {
        if (old.EpisodeWatches.ContainsKey(episode.EpisodeId))
            return old;
        var saved = old.Library.Titles.FirstOrDefault(title => title.Id == episode.EpisodeId);
        if (saved is null && (checkpoint is null || !episode.MatchesCompletion(checkpoint)))
            return old;
        return WithEpisodeWatched(old, episode, new(saved?.IsWatched ?? true, Guid.NewGuid()));
    }, cancellation);

    private static State WithEpisodeWatched(State old, SeriesEpisodeIdentity episode, EpisodeWatchValue value)
    {
        string id = episode.EpisodeId;
        var record = old.EpisodeWatches.GetValueOrDefault(id);
        if (record is not null && record.SeriesId != episode.SeriesId)
            throw new ArgumentException("This episode is linked to a different series.", nameof(episode));

        int index = IndexOf(old.Library.Titles, title => title.Id == id);
        if (value.Watched is not { } watched)
            return index < 0 ? old with { EpisodeWatches = old.EpisodeWatches.Remove(id) } : old;

        if (index < 0)
        {
            return old with { EpisodeWatches = old.EpisodeWatches.SetItem(id, new EpisodeWatch(id, episode.SeriesId, watched, value.Revision)) };
        }

        var title = old.Library.Titles[index];
        if (record is null)
        {
            // The saved title is authoritative while present. This copy is refreshed before removal.
            record = new EpisodeWatch(id, episode.SeriesId, title.IsWatched);
        }
        old = old with { EpisodeWatches = old.EpisodeWatches.SetItem(id, record with { Revision = value.Revision }) };
        if (title.IsWatched == watched)
            return old;
        return old.InvalidateCompletion(id) with
        {
            Library = old.Library with { Titles = old.Library.Titles.SetItem(index, title with { IsWatched = watched }) }
        };
    }

    public Task UndoCompletionAsync() => ChangeAsync(old =>
    {
        if (old.Completion is not { } completion)
            return old;
        var library = old.Library;
        int index = IndexOf(library.Titles, t => t.Id == completion.TitleId);
        if (index < 0)
            return old with { Completion = null };
        return AdvanceEpisodeWatchRevision(old, completion.TitleId) with
        {
            Completion = null,
            RemovedViewing = old.RemovedViewing?.Id == completion.ViewingId ? null : old.RemovedViewing,
            Library = library with
            {
                Queue = library.Queue.Contains(completion.TitleId) ? library.Queue
                    : library.Queue.Insert(Math.Min(library.Queue.Length, completion.Index), completion.TitleId),
                Diary = library.Diary.RemoveAll(v => v.Id == completion.ViewingId),
                Titles = library.Titles.SetItem(index, library.Titles[index] with { IsWatched = completion.WasWatched })
            }
        };
    });

    public Task UpdateViewingAsync(Guid id, DateTimeOffset date) => ChangeAsync(old =>
    {
        int index = IndexOf(old.Library.Diary, v => v.Id == id);
        return index < 0 ? old : old with
        {
            Library = old.Library with { Diary = old.Library.Diary.SetItem(index, old.Library.Diary[index] with { WatchedOn = date }) }
        };
    });

    public Task RemoveViewingAsync(Guid id) => ChangeAsync(old =>
    {
        var viewing = old.Library.Diary.FirstOrDefault(v => v.Id == id);
        return viewing is null ? old : old with
        {
            RemovedViewing = viewing,
            Library = old.Library with { Diary = old.Library.Diary.Remove(viewing) }
        };
    });

    public Task UndoViewingRemovalAsync() => ChangeAsync(old =>
    {
        if (old.RemovedViewing is not { } viewing)
            return old;
        return old with
        {
            RemovedViewing = null,
            Library = old.Library.Diary.Any(v => v.Id == viewing.Id) ? old.Library
                : old.Library with { Diary = old.Library.Diary.Add(viewing) }
        };
    });

    public Task SaveCollectionAsync(Guid? id, string name) => ChangeAsync(old =>
    {
        var collections = old.Library.Collections;
        name = ValidateName(name, collections.Where(c => c.Id != id).Select(c => c.Name));
        if (id is null)
            collections = collections.Add(new(Guid.NewGuid(), name, []));
        else
        {
            int index = IndexOf(collections, c => c.Id == id);
            if (index < 0)
                return old;
            collections = collections.SetItem(index, collections[index] with { Name = name });
        }
        return old with { Library = old.Library with { Collections = collections } };
    });

    public Task DeleteCollectionAsync(Guid id) => ChangeAsync(old => old with
    {
        Library = old.Library with
        {
            Collections = old.Library.Collections.RemoveAll(c => c.Id == id),
            SavedViews = old.Library.SavedViews.Select(v => v.Options.CollectionId == id
                ? v with { Options = v.Options with { CollectionId = null } } : v).ToImmutableArray()
        }
    });

    public Task SetMembershipAsync(Guid id, string titleId, bool included) => ChangeAsync(old =>
    {
        var library = old.Library;
        int index = IndexOf(library.Collections, c => c.Id == id);
        if (index < 0 || !library.Titles.Any(t => t.Id == titleId))
            return old;
        var collection = library.Collections[index];
        var ids = collection.TitleIds;
        if (included == ids.Contains(titleId))
            return old;
        return old with { Library = library with
        {
            Collections = library.Collections.SetItem(index, collection with { TitleIds = included ? ids.Add(titleId) : ids.Remove(titleId) })
        } };
    });

    public Task SaveViewAsync(string name, string search, WatchlistOptions options) => ChangeAsync(old =>
    {
        var library = old.Library;
        name = ValidateName(name, library.SavedViews.Select(v => v.Name));
        return old with { Library = library with { SavedViews = library.SavedViews.Add(new(Guid.NewGuid(), name, search, options, false)) } };
    });

    public Task EditViewAsync(Guid id, Func<SavedView, SavedView> edit) => ChangeAsync(old =>
    {
        var views = old.Library.SavedViews;
        int index = IndexOf(views, v => v.Id == id);
        if (index < 0)
            return old;
        var view = edit(views[index]);
        string name = ValidateName(view.Name, views.Where(v => v.Id != id).Select(v => v.Name));
        return old with { Library = old.Library with { SavedViews = views.SetItem(index, view with { Id = id, Name = name }) } };
    });

    public Task DeleteViewAsync(Guid id) =>
        ChangeAsync(old => old with { Library = old.Library with { SavedViews = old.Library.SavedViews.RemoveAll(v => v.Id == id) } });

    public Task ApplyImportAsync(MergePreview preview, CancellationToken cancellation) => ChangeAsync(old =>
    {
        if (old.Library != preview.Local)
            throw new BackupException(BackupFailure.PreviewChanged);
        if (!preview.HasChanges)
            return old;
        var knownIds = old.Library.Titles.Select(title => title.Id).ToHashSet(StringComparer.Ordinal);
        var titles = preview.Result.Titles.Select(title =>
            !knownIds.Contains(title.Id) && old.EpisodeWatches.GetValueOrDefault(title.Id)?.IsWatched == true
                ? title with { IsWatched = true } : title).ToImmutableArray();
        var updated = old with { Library = preview.Result with { Titles = titles } };
        if (updated.RemovedViewing is { } removed && preview.Result.Diary.Any(viewing => viewing.Id == removed.Id))
            updated = updated with { RemovedViewing = null };
        return updated.Completion is { } completion && preview.Result.Queue.Contains(completion.TitleId)
            ? updated with { Completion = null } : updated;
    }, cancellation);

    private async Task ChangeAsync(Func<State, State> edit, CancellationToken cancellation = default)
    {
        await gate.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            if (!loaded)
                throw new InvalidOperationException("Open the library before making changes.");
            var updated = edit(state);
            if (updated.EpisodeWatches != state.EpisodeWatches)
            {
                await AtomicFile.WriteAsync(episodeWatchPath,
                    JsonSerializer.SerializeToUtf8Bytes(updated.EpisodeWatches.Values), cancellation).ConfigureAwait(false);
                // A saved flag still owns reads until the library write commits.
                state = state with { EpisodeWatches = updated.EpisodeWatches };
            }
            if (updated.Library != state.Library)
                await AtomicFile.WriteAsync(path, LibraryBackup.Encode(updated.Library), cancellation).ConfigureAwait(false);
            state = updated;
        }
        finally { gate.Release(); }
    }

    private static int IndexOf<T>(ImmutableArray<T> entries, Func<T, bool> match)
    {
        for (int index = 0; index < entries.Length; index++)
            if (match(entries[index]))
                return index;
        return -1;
    }

    private static string ValidateName(string value, IEnumerable<string> existing)
    {
        string name = value.Trim();
        if (name.Length == 0 || existing.Any(other => StringComparer.CurrentCultureIgnoreCase.Equals(name, other.Trim())))
            throw new ArgumentException("Enter a name that is unique.");
        return name;
    }
}
