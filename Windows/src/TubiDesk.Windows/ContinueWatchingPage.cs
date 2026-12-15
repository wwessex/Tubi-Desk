using System.Text.Json;
using Microsoft.UI.Xaml.Controls;
using TubiDesk.Core;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private readonly Dictionary<string, (PlaybackPosition Anchor, TitlePage? Target)> continueSuccessors = new();
    private CancellationTokenSource? continueLookup;
    private int continueIntent;

    private ContinueWatchingRow? FindContinuingSeries(string id) =>
        services.Playback.Rows.FirstOrDefault(row => row.Id == id);

    private ContinueWatchingAction? ContinueAction(ContinueWatchingRow row)
    {
        var known = continueSuccessors.GetValueOrDefault(row.Id);
        return row.Action(known.Anchor == row.Anchor ? known.Target : null, services.Playback.Entries);
    }

    private static string ContinueActionLabel(ContinueWatchingAction action) => action switch
    {
        ContinueWatchingAction.Next => "Open Next Episode",
        ContinueWatchingAction.ViewSeries => "View Series",
        _ => "Resume on Tubi"
    };

    private DeskRow ContinueRow(ContinueWatchingRow row)
    {
        var action = ContinueAction(row);
        string detail = action switch
        {
            ContinueWatchingAction.Resume(var position) => F("{0} remaining · {1:P0} watched",
                TimeText(position.Remaining), (double)position.Seconds / position.Duration),
            ContinueWatchingAction.Next(var target) => T("Open Next Episode") + " · " + target.DefaultName,
            _ => T("View Series")
        };
        if (row.Id.StartsWith("series/", StringComparison.Ordinal) &&
            action is ContinueWatchingAction.Resume(var resume) && resume.DisplayName != row.Label)
            detail = resume.DisplayName + " · " + detail;
        return new(row.Id, row.Label, detail);
    }

    private MenuFlyout? ContinueMenu(string id, MenuFlyout menu)
    {
        if (FindContinuingSeries(id) is not { } row || ContinueAction(row) is not { } action)
            return null;
        AddMenu(menu.Items, T(ContinueActionLabel(action)), () => OpenContinueRowAsync(id));
        var primary = (action as ContinueWatchingAction.Resume)?.Position;
        if (primary?.Page is { } primaryPage)
        {
            AddMenu(menu.Items, T("Remove from Continue Watching"), () => ClearCheckpointAsync(primary));
            if (primaryPage.Kind == TitleKind.Episode)
            {
                AddMenu(menu.Items, T("Mark Episode Finished"), async () =>
                {
                    if (services.Playback.Find(primaryPage.Id) is not { } latest) return;
                    await services.Playback.CompleteAsync(latest, closing.Token);
                    RefreshRows();
                    StartContinueWatchingLookup();
                });
            }
        }
        if (row.Anchor is { } anchor)
        {
            AddMenu(menu.Items, T("Dismiss Suggestion"), async () =>
            {
                await services.Playback.DismissAsync(anchor.Page!.Id, closing.Token);
                RefreshRows();
            });
        }
        var others = row.Checkpoints.Where(item => item.Page?.Id != primary?.Page?.Id).ToArray();
        if (others.Length > 0)
        {
            var episodes = new MenuFlyoutSubItem { Text = T("Other episodes in progress") };
            foreach (var position in others)
            {
                var episode = new MenuFlyoutSubItem { Text = position.DisplayName };
                AddMenu(episode.Items, T("Resume on Tubi"), () => ResumeCheckpointAsync(position.Page!.Id));
                AddMenu(episode.Items, T("Remove from Continue Watching"), () => ClearCheckpointAsync(position));
                episodes.Items.Add(episode);
            }
            menu.Items.Add(episodes);
        }
        return menu;
    }

    private async Task ClearCheckpointAsync(PlaybackPosition position)
    {
        if (services.Playback.Find(position.Page!.Id) is not null)
            await services.Playback.ClearAsync(position.Page.Id, closing.Token);
        RefreshRows();
    }

    private Task ResumeCheckpointAsync(string id) => services.Playback.Find(id) is { } position
        ? OpenAsync(position.Url, position) : Task.CompletedTask;

    private async Task OpenContinueRowAsync(string id)
    {
        int intent = ++continueIntent;
        if (FindContinuingSeries(id) is not { } row) return;
        switch (ContinueAction(row))
        {
            case ContinueWatchingAction.Resume(var position):
                await ResumeCheckpointAsync(position.Page!.Id);
                break;
            case ContinueWatchingAction.ViewSeries(var url):
                await OpenAsync(url);
                break;
            case ContinueWatchingAction.Next(var shown) when row.Anchor is { } anchor:
                var token = continueLookup?.Token ?? closing.Token;
                var target = await services.PublicTitles.NextEpisodeAsync(anchor, token);
                if (token.IsCancellationRequested || current != Page.Continue || intent != continueIntent ||
                    FindContinuingSeries(id) is not { } latest || latest.Anchor != anchor) return;
                if (target != shown)
                {
                    continueSuccessors.Remove(id);
                    RefreshRows();
                    Notify(T("The next episode could not be verified. Your progress is saved."), InfoBarSeverity.Warning);
                    return;
                }
                switch (latest.Action(target, services.Playback.Entries))
                {
                    case ContinueWatchingAction.Next(var episode): await OpenAsync(episode.Url); break;
                    case ContinueWatchingAction.Resume(var saved): await ResumeCheckpointAsync(saved.Page!.Id); break;
                }
                break;
        }
    }

    private void CancelContinueWatchingLookup()
    {
        ++continueIntent;
        continueLookup?.Cancel();
        continueLookup = null;
        continueSuccessors.Clear();
        updateContinueActions = null;
    }

    private void StartContinueWatchingLookup()
    {
        continueLookup?.Cancel();
        var source = CancellationTokenSource.CreateLinkedTokenSource(closing.Token);
        continueLookup = source;
        _ = RunAsync(() => ReadContinueWatchingAsync(source));
    }

    private async Task ReadContinueWatchingAsync(CancellationTokenSource source)
    {
        var token = source.Token;
        try
        {
            var missing = services.Playback.Entries.Where(position => position.Episode is { SeriesId: null }).Take(12).ToArray();
            await Task.WhenAll(ResolveContinueRowsAsync(token), EnrichAsync(missing));
            if (missing.Length > 0) await ResolveContinueRowsAsync(token);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(continueLookup, source))
                continueLookup = null;
            source.Dispose();
        }

        async Task EnrichAsync(PlaybackPosition[] missing)
        {
            foreach (var batch in missing.Chunk(3))
            {
                var details = await Task.WhenAll(batch.Select(ReadEpisodeParentAsync));
                token.ThrowIfCancellationRequested();
                var changed = false;
                foreach (var (page, episode) in details)
                {
                    if (page is null || episode is not { SeriesId: not null }) continue;
                    await services.Playback.EnrichEpisodeAsync(page.Id, episode, token);
                    token.ThrowIfCancellationRequested();
                    changed = true;
                }
                if (changed) RefreshRows();
            }
        }

        async Task<(TitlePage? Page, EpisodeDetails? Episode)> ReadEpisodeParentAsync(PlaybackPosition position)
        {
            if (position.Page is not { } page) return default;
            try { return (page, (await services.PublicTitles.LoadAsync(page, token))?.Episode); }
            catch (OperationCanceledException) when (!token.IsCancellationRequested) { return default; }
            catch (Exception error) when (error is HttpRequestException or IOException or JsonException) { return default; }
        }
    }

    private async Task ResolveContinueRowsAsync(CancellationToken token)
    {
        foreach (var batch in services.Playback.Rows.Where(row => row.Anchor is not null &&
            continueSuccessors.GetValueOrDefault(row.Id).Anchor != row.Anchor).Take(12).Chunk(3))
        {
            var results = await Task.WhenAll(batch.Select(async row =>
                (row, Target: await services.PublicTitles.NextEpisodeAsync(row.Anchor!, token))));
            token.ThrowIfCancellationRequested();
            foreach (var (row, target) in results)
                if (FindContinuingSeries(row.Id)?.Anchor == row.Anchor)
                    continueSuccessors[row.Id] = (row.Anchor!, target);
            if (results.Any(item => item.Target is not null))
                RefreshRows();
        }
    }
}
