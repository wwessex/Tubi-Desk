using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using TubiDesk.Core;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private bool playbackReady;

    private async Task ReviewProgressBackupAsync(string filename, BackupDocument backup, MergePreview library)
    {
        var progress = playbackReady ? LibraryBackup.PreviewContinueWatching(services.Playback.Entries, backup) : null;
        bool applying = false;
        bool mergedLibrary = false;
        bool restoredProgress = false;
        var choices = new HashSet<string>(StringComparer.Ordinal);
        var file = Text(filename);
        var libraryContent = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        var progressSummary = Text("");
        var conflictsPanel = new StackPanel { Spacing = 12, Padding = new Thickness(0, 8, 0, 2) };
        var conflictsExpander = new Expander
        {
            Header = T("Review checkpoint conflicts"), Content = conflictsPanel,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch
        };
        AutomationProperties.SetAutomationId(conflictsExpander, "LibraryBackup.ProgressConflicts");
        var status = Text("");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var mergeButton = new Button { Content = T("Merge Library") };
        var restoreButton = new Button { Content = T("Restore Continue Watching") };
        AutomationProperties.SetAutomationId(restoreButton, "LibraryBackup.RestoreProgress");
        var sections = new StackPanel { Spacing = 12 };
        sections.Children.Add(libraryContent);
        sections.Children.Add(Heading(T("Continue Watching")));
        sections.Children.Add(progressSummary);
        sections.Children.Add(conflictsExpander);
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(file);
        body.Children.Add(new ScrollViewer
        {
            Content = sections, MaxHeight = 330, VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        });
        body.Children.Add(status);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actions.Children.Add(mergeButton);
        actions.Children.Add(restoreButton);
        body.Children.Add(actions);
        ContentDialog? dialog = null;

        void UpdateButtons()
        {
            mergeButton.Visibility = library.HasChanges && !mergedLibrary ? Visibility.Visible : Visibility.Collapsed;
            mergeButton.IsEnabled = !applying;
            restoreButton.Visibility = !restoredProgress && (progress?.HasChanges == true ||
                progress?.Entries.Any(entry => entry.CanUseBackupPosition) == true) ? Visibility.Visible : Visibility.Collapsed;
            restoreButton.IsEnabled = !applying && (progress?.HasChanges == true || choices.Count > 0);
            if (dialog is not null)
                dialog.CloseButtonText = T(mergedLibrary || restoredProgress ||
                    (mergeButton.Visibility == Visibility.Collapsed && !restoreButton.IsEnabled) ? "Done" : "Cancel");
        }

        void UpdateLibrary()
        {
            libraryContent.Content = mergedLibrary ? Text(T("The backup has been merged into your library."))
                : library.HasChanges ? BuildLibraryBackupPreview(library) : Text(T("This backup adds no changes to your library."));
        }

        void UpdateProgressSummary()
        {
            if (restoredProgress || progress is null)
            {
                progressSummary.Text = T(restoredProgress ? "Continue Watching restored." : "Continue Watching could not be opened.");
                return;
            }
            var added = progress.Entries.Where(entry => entry.Result == ContinueWatchingMergePlan.Outcome.Added)
                .Select(entry => entry.Backup).ToArray();
            int films = added.Count(entry => entry.Completion is null && entry.Episode is null);
            int episodes = added.Count(entry => entry.Completion is null && entry.Episode is not null);
            int finished = added.Count(entry => entry.Completion == EpisodeCompletion.Finished);
            int dismissals = added.Count(entry => entry.Completion == EpisodeCompletion.Dismissed) +
                progress.Entries.Count(entry => entry.Result == ContinueWatchingMergePlan.Outcome.AppliedDismissal);
            int existing = progress.Entries.Count(entry => entry.Result == ContinueWatchingMergePlan.Outcome.AlreadyPresent);
            int kept = progress.Entries.Count(entry => entry.Result == ContinueWatchingMergePlan.Outcome.KeptLocal) - choices.Count;
            progressSummary.Text = string.Join(Environment.NewLine,
                F("{0} film positions to add. {1} episode positions to add.", films, episodes),
                F("{0} finished episodes to add. {1} dismissals to apply.", finished, dismissals),
                F("{0} already present. {1} conflicts kept. {2} backup positions chosen.", existing, kept, choices.Count));
        }

        void RebuildProgress()
        {
            conflictsPanel.Children.Clear();
            UpdateProgressSummary();
            foreach (var entry in progress?.Entries ?? [])
            {
                if (restoredProgress || entry.Result != ContinueWatchingMergePlan.Outcome.KeptLocal || entry.Local is not { } local)
                    continue;
                var details = new StackPanel { Spacing = 4 };
                details.Children.Add(Text(local.DisplayName));
                string localPosition = DescribeBackupCheckpoint(local);
                string backupPosition = DescribeBackupCheckpoint(entry.Backup);
                details.Children.Add(Text(F("On this device · {0}", localPosition)));
                details.Children.Add(Text(F("In the backup · {0}", backupPosition)));
                if (entry.CanUseBackupPosition)
                {
                    string id = entry.Backup.Page!.Id;
                    string label = F("Position for {0}", local.DisplayName);
                    var choice = Choose(label, [(F("Keep This Device’s Position ({0})", localPosition), false),
                        (F("Use Backup Position ({0})", backupPosition), true)],
                        choices.Contains(id), selected =>
                        {
                            if (selected) choices.Add(id);
                            else choices.Remove(id);
                            UpdateProgressSummary();
                            UpdateButtons();
                        });
                    AutomationProperties.SetName(choice, label);
                    AutomationProperties.SetAutomationId(choice, "LibraryBackup.Position." + id);
                    details.Children.Add(choice);
                }
                conflictsPanel.Children.Add(details);
            }
            conflictsExpander.Visibility = conflictsPanel.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            UpdateButtons();
        }

        void Report(string message, bool moveFocus)
        {
            status.Text = message;
            if (AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
                FrameworkElementAutomationPeer.CreatePeerForElement(status)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
            if (!moveFocus) return;
            if (mergeButton.Visibility == Visibility.Visible && mergeButton.IsEnabled)
                mergeButton.Focus(FocusState.Programmatic);
            else if (restoreButton.Visibility == Visibility.Visible && restoreButton.IsEnabled)
                restoreButton.Focus(FocusState.Programmatic);
            else if (dialog is not null)
                FindBackupCloseButton(dialog)?.Focus(FocusState.Programmatic);
        }

        async Task ApplyAsync(bool applyProgress)
        {
            if (applying || (applyProgress && progress is null)) return;
            applying = true;
            UpdateButtons();
            string message;
            bool completed = false;
            try
            {
                if (applyProgress && progress is not null)
                {
                    var selected = LibraryBackup.PreviewContinueWatching(progress.Baseline, backup, choices);
                    await services.Playback.ApplyRestoreAsync(selected, closing.Token);
                    restoredProgress = true;
                    CancelContinueWatchingLookup();
                    if (current == Page.Continue) RenderPage();
                    else if (current == Page.Browser) ShowTitleCommands();
                    else RefreshRows();
                    choices.Clear();
                    RebuildProgress();
                    message = T("Continue Watching restored.");
                }
                else
                {
                    await services.Library.ApplyImportAsync(library, closing.Token);
                    mergedLibrary = true;
                    RefreshAfterLibraryRestore();
                    UpdateLibrary();
                    message = T("Library backup merged.");
                }
                completed = true;
            }
            catch (BackupException error) when (error.Reason == BackupFailure.PreviewChanged)
            {
                if (applyProgress)
                {
                    var reviewed = (progress?.Entries ?? []).Where(entry => choices.Contains(entry.Backup.Page!.Id))
                        .ToDictionary(entry => entry.Backup.Page!.Id, StringComparer.Ordinal);
                    progress = LibraryBackup.PreviewContinueWatching(services.Playback.Entries, backup);
                    choices.IntersectWith(progress.Entries.Where(entry => entry.CanUseBackupPosition &&
                        reviewed.GetValueOrDefault(entry.Backup.Page!.Id) == entry).Select(entry => entry.Backup.Page!.Id));
                    RebuildProgress();
                    message = T("Your Continue Watching progress changed. Review the updated preview.");
                }
                else
                {
                    library = LibraryBackup.Preview(services.Library.Snapshot, backup);
                    UpdateLibrary();
                    message = T("Your library changed. Review the updated preview.");
                }
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                message = T(applyProgress ? "Could not restore Continue Watching." : "Could not merge the library backup.");
            }
            finally
            {
                applying = false;
                UpdateButtons();
            }
            Report(message, completed);
        }

        mergeButton.Click += async (_, _) => await RunAsync(() => ApplyAsync(false));
        restoreButton.Click += async (_, _) => await RunAsync(() => ApplyAsync(true));
        UpdateLibrary();
        RebuildProgress();
        _ = await DialogueAsync(T("Review Library Backup"), body, prepare: opened =>
        {
            dialog = opened;
            opened.DefaultButton = ContentDialogButton.None;
            opened.Closing += (_, args) => { if (applying) args.Cancel = true; };
            UpdateButtons();
        });
    }

    private string DescribeBackupCheckpoint(PlaybackPosition position) => position.Completion switch
    {
        EpisodeCompletion.Finished => T("Finished"),
        EpisodeCompletion.Dismissed => T("Suggestion dismissed"),
        _ => F("{0} of {1}", TimeText(position.Seconds), TimeText(position.Duration))
    };

    private static Button? FindBackupCloseButton(DependencyObject element)
    {
        if (element is Button { Name: "CloseButton" } button) return button;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(element); i++)
            if (FindBackupCloseButton(VisualTreeHelper.GetChild(element, i)) is { } child) return child;
        return null;
    }
}
