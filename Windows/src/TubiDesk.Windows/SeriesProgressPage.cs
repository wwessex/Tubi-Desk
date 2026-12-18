using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using TubiDesk.Core;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private SavedTitle? seriesProgressTitle;
    private CancellationTokenSource? seriesProgressWork;
    private SeriesCatalogue? seriesProgressCatalogue;
    private int? seriesProgressSeason;

    private Task ShowSeriesProgressAsync(SavedTitle title)
    {
        seriesProgressTitle = title;
        seriesProgressCatalogue = null;
        seriesProgressSeason = null;
        ShowPage(Page.SeriesProgress);
        return Task.CompletedTask;
    }

    private void RenderSeriesProgress()
    {
        if (seriesProgressTitle is not { } title) return;
        var actions = new StackPanel { Spacing = 8 };
        PageActions.Content = actions;
        var back = Button("Back to Watchlist", () =>
        {
            ShowPage(Page.Watchlist);
            if (libraryList is { } list && list.Items.OfType<DeskRow>().FirstOrDefault(row => row.Id == title.Id) is { } row)
            {
                list.SelectedItem = row;
                list.ScrollIntoView(row);
                list.Focus(FocusState.Programmatic);
            }
            return Task.CompletedTask;
        });
        AutomationProperties.SetAutomationId(back, "SeriesProgress.Back");
        actions.Children.Add(back);
        actions.Children.Add(Text(title.DisplayName));
        var primary = Button("View Series on Tubi", () => OpenPrimarySeriesActionAsync(title));
        AutomationProperties.SetAutomationId(primary, "SeriesProgress.Primary");
        actions.Children.Add(primary);
        var status = Text(T("Loading episodes…"));
        AutomationProperties.SetAutomationId(status, "SeriesProgress.Status");
        actions.Children.Add(status);
        _ = RunAsync(() => LoadSeriesProgressAsync(title, actions, status, primary));
        back.Focus(FocusState.Programmatic);
    }

    private (TitlePage Page, SeriesEpisodeIdentity Episode, (PlaybackPosition Entry, TitlePage Page)? Anchor)?
        seriesProgressPrimary;

    private async Task LoadSeriesProgressAsync(SavedTitle title, StackPanel actions, TextBlock status, Button primary)
    {
        seriesProgressWork?.Cancel();
        using var work = CancellationTokenSource.CreateLinkedTokenSource(closing.Token);
        seriesProgressWork = work;
        seriesProgressPrimary = null;
        try
        {
            var lookup = services.PublicTitles;
            var result = await lookup.LoadSeriesProgressAsync(title.Url, work.Token);
            if (work.IsCancellationRequested || current != Page.SeriesProgress) return;
            if (result is not SeriesCatalogue.ReadResult.Available(var catalogue))
            {
                SeriesProgressMessage(status, result is SeriesCatalogue.ReadResult.Unavailable
                    ? T("Series unavailable on Tubi.") : T("Couldn’t load episodes."), announce: true);
                var retry = Button("Try Again", () =>
                {
                    RenderSeriesProgress();
                    return Task.CompletedTask;
                });
                actions.Children.Add(retry);
                PageBody.Content = new StackPanel { Children =
                {
                    Text(string.Join(Environment.NewLine, services.Playback.Entries
                        .Where(entry => entry.Episode?.SeriesId == SeriesCatalogue.Listing.Parse(title.Url)?.SeriesId)
                        .Select(entry => entry.DisplayName)))
                } };
                return;
            }
            seriesProgressCatalogue = catalogue;
            int? latest = await SelectSeriesPrimaryAsync(catalogue, primary, work.Token);
            if (work.IsCancellationRequested || current != Page.SeriesProgress) return;
            seriesProgressSeason = catalogue.Seasons.Any(season => season.Number == seriesProgressSeason)
                ? seriesProgressSeason : latest ?? catalogue.Seasons[0].Number;
            var seasons = Choose("Season", catalogue.Seasons.Select(season => (F("Season {0}", season.Number), season.Number)).ToArray(),
                seriesProgressSeason ?? catalogue.Seasons[0].Number, newSeason =>
                {
                    seriesProgressSeason = newSeason;
                    _ = RunAsync(() => RenderSeriesSeasonAsync(title, catalogue, status, primary));
                });
            AutomationProperties.SetAutomationId(seasons, "SeriesProgress.Season");
            actions.Children.Add(seasons);
            await RenderSeriesSeasonAsync(title, catalogue, status, primary);
        }
        catch (OperationCanceledException) when (work.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(seriesProgressWork, work)) seriesProgressWork = null;
        }
    }

    private PlaybackPosition? SeriesResume(SeriesEpisodeIdentity episode) =>
        services.Playback.FindEpisodeEntry(episode) is { Completion: null } entry ? entry : null;

    private bool IsEligibleNextEpisode(SeriesEpisodeIdentity episode) =>
        services.Playback.FindEpisodeEntry(episode) switch
        {
            null => services.Library.EpisodeWatched(episode) != true,
            { Completion: null } => true,
            _ => false
        };

    private async Task<int?> SelectSeriesPrimaryAsync(SeriesCatalogue catalogue, Button primary, CancellationToken cancellation)
    {
        var lookup = services.PublicTitles;
        var candidates = catalogue.CheckpointCandidates(services.Playback.Entries).ToArray();
        int? preferredSeason = null;
        if (candidates.FirstOrDefault() is { Completion: not null, Page: { } finished })
        {
            string id = finished.Id.Split('/')[1];
            var result = await lookup.VerifyListedEpisodeAsync(catalogue, id, cancellation);
            if (result is SeriesCatalogue.EpisodeResult.Verified(var anchorPage, _) &&
                SeriesEpisodeIdentity.From(result) is { } episode &&
                services.Playback.FindEpisodeEntry(episode) is { Completion: not null } anchor)
            {
                await services.Library.AdoptEpisodeCompletionAsync(anchor, episode, cancellation);
                preferredSeason = catalogue.SeasonOfEpisode(id);
                if (anchor.Completion == EpisodeCompletion.Finished && services.Library.EpisodeWatched(episode) == true
                    && catalogue.NextAfter(anchorPage) is { } successor)
                {
                    var next = await lookup.VerifyListedEpisodeAsync(catalogue, successor.EpisodeId, cancellation);
                    if (next is SeriesCatalogue.EpisodeResult.Verified(var page, _) &&
                        SeriesEpisodeIdentity.From(next) is { } identity && IsEligibleNextEpisode(identity))
                    {
                        cancellation.ThrowIfCancellationRequested();
                        seriesProgressPrimary = (page, identity, (anchor, anchorPage));
                        primary.Content = T(SeriesResume(identity) is null ? "Open Next Episode" : "Resume on Tubi");
                        return successor.Season;
                    }
                }
            }
        }
        foreach (var entry in candidates.Where(entry => entry.Completion is null))
        {
            if (entry.Page is not { } target) continue;
            string id = target.Id.Split('/')[1];
            var result = await lookup.VerifyListedEpisodeAsync(catalogue, id, cancellation);
            if (result is not SeriesCatalogue.EpisodeResult.Verified(var page, _) ||
                SeriesEpisodeIdentity.From(result) is not { } episode || SeriesResume(episode) is null) continue;
            cancellation.ThrowIfCancellationRequested();
            seriesProgressPrimary = (page, episode, null);
            primary.Content = T("Resume on Tubi");
            return catalogue.SeasonOfEpisode(id);
        }
        cancellation.ThrowIfCancellationRequested();
        seriesProgressPrimary = null;
        primary.Content = T("View Series on Tubi");
        return preferredSeason;
    }

    private async Task OpenPrimarySeriesActionAsync(SavedTitle title)
    {
        if (seriesProgressPrimary is not { } action)
        {
            await OpenAsync(title.Url);
            return;
        }
        var catalogue = seriesProgressCatalogue;
        var lookup = services.PublicTitles;
        TitlePage? verified;
        var episode = action.Episode;
        if (action.Anchor is { } anchor)
        {
            verified = await lookup.NextEpisodeAsync(anchor.Page, title.Url, closing.Token, recoverMissingLinks: true);
            if (catalogue?.CheckpointCandidates(services.Playback.Entries).FirstOrDefault() != anchor.Entry ||
                !IsEligibleNextEpisode(episode))
                verified = null;
        }
        else
        {
            var result = await lookup.VerifySeriesEpisodeAsync(title.Url, action.Page.Id.Split('/')[1], closing.Token);
            verified = result is SeriesCatalogue.EpisodeResult.Verified(var page, _) &&
                SeriesEpisodeIdentity.From(result) is { } identity && identity.EpisodeId == episode.EpisodeId &&
                identity.SeriesId == episode.SeriesId ? page : null;
        }
        if (current != Page.SeriesProgress || !ReferenceEquals(seriesProgressCatalogue, catalogue)
            || seriesProgressPrimary != action) return;
        if (verified?.Id == episode.EpisodeId)
            await OpenAsync(verified.Url, SeriesResume(episode));
        else if (PageActions.Content is StackPanel actions && actions.Children.OfType<TextBlock>().LastOrDefault() is { } status)
            SeriesProgressMessage(status, T("Episode unavailable. Your progress is saved."), announce: true);
    }

    private async Task RenderSeriesSeasonAsync(SavedTitle title, SeriesCatalogue catalogue, TextBlock status, Button primary)
    {
        if (catalogue.Seasons.FirstOrDefault(season => season.Number == seriesProgressSeason) is not { } selected) return;
        seriesProgressWork?.Cancel();
        using var work = CancellationTokenSource.CreateLinkedTokenSource(closing.Token);
        seriesProgressWork = work;
        var lookup = services.PublicTitles;
        var rows = new StackPanel { Spacing = 10 };
        var scroll = new ScrollViewer { Content = rows };
        PageBody.Content = scroll;
        var known = new List<SeriesEpisodeIdentity>();
        SetCount();
        try
        {
            foreach (string id in selected.EpisodeIds)
            {
                var result = await lookup.VerifyListedEpisodeAsync(catalogue, id, work.Token);
                if (!StillHere()) return;
                if (result is not SeriesCatalogue.EpisodeResult.Verified(var page, var details) ||
                    SeriesEpisodeIdentity.From(result) is not { } episode)
                {
                    rows.Children.Add(Text(T("Episode details unavailable")));
                    continue;
                }

                known.Add(episode);
                if (services.Playback.FindEpisodeEntry(episode) is { Completion: not null } saved)
                    await services.Library.AdoptEpisodeCompletionAsync(saved, episode, work.Token);
                if (!StillHere()) return;
                string name = details.Episode?.DisplayName(details.Name ?? page.DefaultName) ?? details.Name ?? page.DefaultName;
                var label = Text(name);
                var state = Text("");
                var open = Button("Open on Tubi", async () =>
                {
                    var verified = await lookup.VerifySeriesEpisodeAsync(title.Url, id, closing.Token);
                    if (current != Page.SeriesProgress || !ReferenceEquals(seriesProgressCatalogue, catalogue)
                        || seriesProgressSeason != selected.Number || !ReferenceEquals(PageBody.Content, scroll)) return;
                    if (verified is SeriesCatalogue.EpisodeResult.Verified(var currentPage, _) &&
                        SeriesEpisodeIdentity.From(verified) is { } identity)
                        await OpenAsync(currentPage.Url, SeriesResume(identity));
                    else
                        SeriesProgressMessage(status, T("Episode unavailable. Your progress is saved."), announce: true);
                });
                Button? markButton = null;
                var mark = markButton = Button("Mark Watched", async () =>
                {
                    bool watched = services.Library.EpisodeWatched(episode) != true;
                    await services.Library.SetEpisodeWatchedAsync(episode, watched, closing.Token);
                    UpdateRow();
                    SetCount();
                    string message = watched ? F("Marked {0} watched.", name) : F("Marked {0} unwatched.", name);
                    FrameworkElementAutomationPeer.CreatePeerForElement(markButton!)?.RaiseNotificationEvent(
                        AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.All, message, "SeriesProgress");
                    if (current == Page.SeriesProgress && ReferenceEquals(seriesProgressCatalogue, catalogue))
                        await SelectSeriesPrimaryAsync(catalogue, primary, closing.Token);
                });
                AutomationProperties.SetAutomationId(open, $"SeriesProgress.Open.{id}");
                AutomationProperties.SetAutomationId(mark, $"SeriesProgress.Watched.{id}");
                var commands = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
                commands.Children.Add(open);
                commands.Children.Add(mark);
                var row = new StackPanel { Spacing = 4 };
                row.Children.Add(label);
                row.Children.Add(state);
                row.Children.Add(commands);
                rows.Children.Add(row);
                UpdateRow();
                SetCount();

                void UpdateRow()
                {
                    bool watched = services.Library.EpisodeWatched(episode) == true;
                    var checkpoint = SeriesResume(episode);
                    state.Text = T(watched ? "Watched" : "Unwatched") +
                        (checkpoint is null ? "" : " · " + F("Saved at {0}", TimeText(checkpoint.Seconds)));
                    open.Content = T(checkpoint is not null ? "Resume on Tubi" : watched ? "Rewatch on Tubi" : "Open on Tubi");
                    markButton!.Content = T(watched ? "Mark Unwatched" : "Mark Watched");
                    AutomationProperties.SetName(open, $"{open.Content}, {name}, {state.Text}");
                    AutomationProperties.SetName(markButton, $"{markButton.Content}, {name}, {state.Text}");
                }
            }
        }
        catch (OperationCanceledException) when (work.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(seriesProgressWork, work)) seriesProgressWork = null;
        }

        void SetCount() => status.Text = F("{0} watched", known.Count(episode => services.Library.EpisodeWatched(episode) == true));
        bool StillHere() => !work.IsCancellationRequested && current == Page.SeriesProgress && seriesProgressTitle?.Id == title.Id
            && ReferenceEquals(seriesProgressCatalogue, catalogue) && seriesProgressSeason == selected.Number;
    }

    private static void SeriesProgressMessage(TextBlock status, string message, bool announce)
    {
        status.Text = message;
        if (announce)
            FrameworkElementAutomationPeer.CreatePeerForElement(status)?.RaiseNotificationEvent(
                AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.All, message, "SeriesProgress");
    }
}
