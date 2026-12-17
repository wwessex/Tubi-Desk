using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using TubiDesk.Core;
using TubiDesk.Infrastructure;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private readonly Dictionary<string, (PlaybackPosition Anchor, TitlePage? Target)> continueSuccessors = new();
    private CancellationTokenSource? continueLookup;
    private int continueIntent;
    private Button? continueUndoButton;
    private TextBlock? continueStatus;
    private Action<string>? focusContinueActions;
    private Action<string>? focusRestoredContinueRow;
    private bool continueEditPending;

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
            AddMenu(menu.Items, T("Remove from Continue Watching"), () => ChangeContinueAsync(id, menu,
                () => services.Playback.RemoveFromContinueWatchingAsync(primaryPage.Id, closing.Token)));
            if (primaryPage.Kind == TitleKind.Episode)
            {
                AddMenu(menu.Items, T("Mark Episode Finished"), () => ChangeContinueAsync(id, menu,
                    () => services.Playback.MarkEpisodeFinishedAsync(primaryPage.Id, closing.Token)));
            }
        }
        if (row.Anchor is { } anchor)
        {
            AddMenu(menu.Items, T("Dismiss Suggestion"), () => ChangeContinueAsync(id, menu,
                () => services.Playback.DismissSuggestionAsync(anchor.Page!.Id, closing.Token)));
        }
        var others = row.Checkpoints.Where(item => item.Page?.Id != primary?.Page?.Id).ToArray();
        if (others.Length > 0)
        {
            var episodes = new MenuFlyoutSubItem { Text = T("Other episodes in progress") };
            foreach (var position in others)
            {
                var episode = new MenuFlyoutSubItem { Text = position.DisplayName };
                AddMenu(episode.Items, T("Resume on Tubi"), () => ResumeCheckpointAsync(position.Page!.Id));
                AddMenu(episode.Items, T("Remove from Continue Watching"), () => ChangeContinueAsync(id, menu,
                    () => services.Playback.RemoveFromContinueWatchingAsync(position.Page!.Id, closing.Token)));
                episodes.Items.Add(episode);
            }
            menu.Items.Add(episodes);
        }
        return menu;
    }

    private string ContinueChangeMessage(PlaybackStore.UndoAction action) => action.Kind switch
    {
        PlaybackStore.UndoKind.Removal => F("Removed {0} from Continue Watching.", action.DisplayName),
        PlaybackStore.UndoKind.EpisodeFinished => F("Marked {0} finished.", action.DisplayName),
        _ => F("Dismissed the suggestion after {0}.", action.DisplayName)
    };

    private void UpdateContinueUndo()
    {
        if (continueUndoButton is not { } button) return;
        var action = services.Playback.PendingUndo;
        button.Visibility = action is null ? Visibility.Collapsed : Visibility.Visible;
        if (action is not null)
        {
            string label = F("Undo: {0}", ContinueChangeMessage(action));
            if (AutomationProperties.GetName(button) != label)
                AutomationProperties.SetName(button, label);
        }
    }

    private void ShowContinueStatus(string message, bool announce)
    {
        if (continueStatus is not { } status) return;
        status.Text = message;
        if (announce)
            FrameworkElementAutomationPeer.CreatePeerForElement(status)?.RaiseNotificationEvent(
                AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.All, message, "ContinueWatching");
    }

    private void UpdateContinueAfterEdit(string titleID)
    {
        ++continueIntent;
        foreach (string key in continueSuccessors.Where(item => item.Value.Anchor.Page?.Id == titleID)
                     .Select(item => item.Key).ToArray())
            continueSuccessors.Remove(key);
        RefreshRows();
        if (current == Page.Continue) StartContinueWatchingLookup();
    }

    private async Task ChangeContinueAsync(string rowID, MenuFlyout menu, Func<Task> edit)
    {
        if (continueEditPending) return;
        continueEditPending = true;
        try
        {
            var previous = services.Playback.PendingUndo;
            var list = libraryList;
            menu.Hide();
            await edit();
            if (services.Playback.PendingUndo is not { } action || action == previous) return;
            UpdateContinueAfterEdit(action.TitleId);
            if (current != Page.Continue || !ReferenceEquals(list, libraryList)) return;
            bool rowRemains = FindContinuingSeries(rowID) is not null;
            if (rowRemains) focusContinueActions?.Invoke(rowID);
            else continueUndoButton?.Focus(FocusState.Programmatic);
            ShowContinueStatus(F("{0} Undo available.", ContinueChangeMessage(action)), announce: rowRemains);
        }
        finally { continueEditPending = false; }
    }

    private async Task UndoContinueAsync(bool fromButton)
    {
        if (continueEditPending || services.Playback.PendingUndo is not { } action) return;
        continueEditPending = true;
        try
        {
            var list = libraryList;
            bool restoreFocus = fromButton ||
                ReferenceEquals(FocusManager.GetFocusedElement(Root.XamlRoot), continueUndoButton);
            bool restored = await services.Playback.UndoAsync(action, closing.Token);
            if (restored) UpdateContinueAfterEdit(action.TitleId);
            else UpdateContinueUndo();
            if (current != Page.Continue || !ReferenceEquals(list, libraryList)) return;

            if (restoreFocus || list?.SelectedItem is null)
            {
                var row = services.Playback.Rows.FirstOrDefault(candidate =>
                    candidate.Entries.Any(entry => entry.Page?.Id == action.TitleId));
                focusRestoredContinueRow?.Invoke(row?.Id ?? string.Empty);
            }
            ShowContinueStatus(restored
                ? F("Restored Continue Watching for {0}.", action.DisplayName)
                : T("Could not undo. Your current progress was kept."), announce: true);
        }
        finally { continueEditPending = false; }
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
        continueUndoButton = null;
        continueStatus = null;
        focusContinueActions = null;
        focusRestoredContinueRow = null;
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
            var successors = ResolveContinueRowsAsync(token);
            var enrichment = EnrichAsync();
            await Task.WhenAll(successors, enrichment);
            if (await enrichment) await ResolveContinueRowsAsync(token);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(continueLookup, source))
                continueLookup = null;
            source.Dispose();
        }

        async Task<bool> EnrichAsync()
        {
            bool attempted = false;
            await foreach (int resolved in services.Playback.EnrichMissingSeriesIdsAsync(services.PublicTitles.LoadEpisodeDetailsAsync, token))
            {
                token.ThrowIfCancellationRequested();
                attempted = true;
                if (resolved > 0) RefreshRows();
            }
            return attempted;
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
