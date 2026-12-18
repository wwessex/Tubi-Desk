using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Globalization;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using TubiDesk.Core;
using global::Windows.System;

namespace TubiDesk.Windows;

public sealed class DeskRow(string id, string label, string detail) : INotifyPropertyChanged
{
    public string Id { get; } = id;
    public string Label { get; private set; } = label;
    public string Detail { get; private set; } = detail;
    public string AutomationLabel => Detail.Length > 0 ? $"{Label}, {Detail}" : Label;
    public event PropertyChangedEventHandler? PropertyChanged;

    internal void Update(DeskRow row)
    {
        if (Label != row.Label)
        {
            Label = row.Label;
            PropertyChanged?.Invoke(this, new(nameof(Label)));
        }
        if (Detail != row.Detail)
        {
            Detail = row.Detail;
            PropertyChanged?.Invoke(this, new(nameof(Detail)));
        }
    }
}

public sealed partial class MainWindow
{
    private Action? updateContinueActions;

    private void RenderLibrary()
    {
        if (!ready)
        {
            PageBody.Content = Text(T("The local library is unavailable."));
            return;
        }

        var library = services.Library.Snapshot;
        var actions = new StackPanel { Spacing = 8 };
        PageActions.Content = actions;
        if (current == Page.Watchlist || current == Page.Favourites)
        {
            var field = Input("Filter Titles", search);
            field.TextChanged += (_, _) =>
            {
                search = field.Text;
                RefreshRows();
                RestartRatings(TimeSpan.FromMilliseconds(250));
            };
            actions.Children.Add(field);
            var options = new StackPanel { Spacing = 6 };
            var settingsPane = new Expander
            {
                Header = T("Filters and Sorting"),
                Content = new ScrollViewer { Content = options, MaxHeight = 260 },
                HorizontalAlignment = HorizontalAlignment.Stretch,
                HorizontalContentAlignment = HorizontalAlignment.Stretch
            };
            actions.Children.Add(settingsPane);
            var unwatched = new CheckBox { Content = T("Unwatched Only"), IsChecked = filters.UnwatchedOnly };
            unwatched.Click += (_, _) => SetFilter(filters with { UnwatchedOnly = unwatched.IsChecked == true });
            options.Children.Add(unwatched);

            ComboBox? maximumRuntime = null;
            var kind = Choose("Title Type", new (string, TitleKind?)[]
            {
                (T("All Types"), null), (T("Films"), TitleKind.Film), (T("TV Series"), TitleKind.Series), (T("Episodes"), TitleKind.Episode)
            }, filters.Kind, value =>
            {
                SetFilter(filters with { Kind = value, MaximumRuntimeMinutes = value == TitleKind.Film ? filters.MaximumRuntimeMinutes : null });
                if (value != TitleKind.Film && maximumRuntime is not null) maximumRuntime.SelectedIndex = 0;
            });
            options.Children.Add(kind);

            var collections = new List<(string, Guid?)> { (T("All Titles"), null) };
            collections.AddRange(library.Collections.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase)
                .Select(c => (c.Name, (Guid?)c.Id)));
            options.Children.Add(Choose("Collection", collections, filters.CollectionId, value => SetFilter(filters with { CollectionId = value })));
            var decades = library.Titles.Select(t => t.ReleaseYear / 10 * 10).Append(filters.ReleaseDecade)
                .OfType<int>().Distinct().OrderDescending();
            options.Children.Add(Choose("Release Decade", new List<(string, int?)> { (T("All Decades"), null) }
                .Concat(decades.Select(year => (F("{0}s", year), (int?)year))).ToArray(), filters.ReleaseDecade,
                value => SetFilter(filters with { ReleaseDecade = value })));
            options.Children.Add(Choose("Minimum IMDb Score", new List<(string, int?)> { (T("No Minimum"), null) }
                .Concat(Enumerable.Range(1, 10).Select(score => (F("{0}/10", score), (int?)score))).ToArray(),
                filters.MinimumImdbScore, value => SetFilter(filters with { MinimumImdbScore = value })));
            var limits = new[] { 45, 60, 75, 90, 105, 120, 150, 180 }.Concat(filters.MaximumRuntimeMinutes is int extra ? [extra] : [])
                .Distinct().Order();
            var runtime = new List<(string, int?)> { (T("No Limit"), null) };
            runtime.AddRange(limits.Select(minutes => (F("{0} min", minutes), (int?)minutes)));
            maximumRuntime = Choose("Maximum Runtime", runtime, filters.MaximumRuntimeMinutes, value =>
            {
                SetFilter(filters with { MaximumRuntimeMinutes = value, Kind = value is null ? filters.Kind : TitleKind.Film });
                if (value is not null) kind.SelectedIndex = 1;
            });
            options.Children.Add(maximumRuntime);
            options.Children.Add(Choose("Sort by", new[]
            {
                (T("Date Added"), WatchlistSort.DateAdded), (T("Release Year"), WatchlistSort.ReleaseYear),
                (T("Shortest First"), WatchlistSort.ShortestFirst), (T("IMDb Score"), WatchlistSort.ImdbScore),
                (T("TMDB Score"), WatchlistSort.TmdbScore)
            }, filters.Sort, value => SetFilter(filters with { Sort = value })));

            var viewMenu = new DropDownButton { Content = T("Saved Views") };
            var viewItems = Menu((T("Save Current View…"), SaveViewAsync));
            foreach (var view in library.SavedViews.OrderBy(v => v.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                var submenu = new MenuFlyoutSubItem { Text = view.Name };
                AddMenu(submenu.Items, T("Open"), () => { RestoreView(view.Id); return Task.CompletedTask; });
                AddMenu(submenu.Items, T("Rename"), () => RenameViewAsync(view));
                AddMenu(submenu.Items, T("Update from Current Filters"), () =>
                    ChangeViewAsync(view.Id, item => item with { Search = search, Options = filters }));
                AddMenu(submenu.Items, T(view.IsPinned ? "Unpin from Sidebar" : "Pin to Sidebar"), () =>
                    ChangeViewAsync(view.Id, item => item with { IsPinned = !item.IsPinned }));
                AddMenu(submenu.Items, T("Delete"), () => DeleteViewAsync(view));
                viewItems.Items.Add(submenu);
            }
            viewMenu.Flyout = viewItems;
            var collectionMenu = new DropDownButton { Content = T("Collections") };
            var collectionItems = Menu((T("New Collection…"), NewCollectionAsync));
            foreach (var collection in library.Collections.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                var submenu = new MenuFlyoutSubItem { Text = collection.Name };
                AddMenu(submenu.Items, T("Open"), () => { OpenCollection(collection.Id); return Task.CompletedTask; });
                AddMenu(submenu.Items, T("Rename"), () => RenameCollectionAsync(collection));
                AddMenu(submenu.Items, T("Delete"), () => DeleteCollectionAsync(collection));
                collectionItems.Items.Add(submenu);
            }
            collectionMenu.Flyout = collectionItems;
            actions.Children.Add(Toolbar(viewMenu, collectionMenu, Button("Pick for Me", PickAsync), Button("Pick a Double Feature", DoubleFeatureAsync)));
        }
        else if (current == Page.Queue)
        {
            var next = Button("Open Next", () => library.Queue.FirstOrDefault() is { } id ? OpenSavedAsync(id) : Task.CompletedTask);
            next.IsEnabled = library.Queue.Length > 0;
            var undo = Button("Undo Completion", () => ModifyAsync(services.Library.UndoCompletionAsync, rebuild: true));
            undo.IsEnabled = services.Library.CanUndoCompletion;
            actions.Children.Add(Toolbar(next, undo));
        }
        else if (current == Page.Diary)
        {
            var undo = Button("Undo Removal", () => ModifyAsync(services.Library.UndoViewingRemovalAsync, rebuild: true));
            undo.IsEnabled = services.Library.CanUndoDiaryRemoval;
            actions.Children.Add(undo);
        }
        else if (current == Page.Continue)
        {
            var undo = Button("Undo", () => UndoContinueAsync(fromButton: true));
            AutomationProperties.SetAutomationId(undo, "ContinueWatching.Undo");
            continueUndoButton = undo;
            var undoStatus = Text(services.Playback.PendingUndo is { } action ? ContinueChangeMessage(action) : "");
            continueStatus = undoStatus;
            actions.Children.Add(Toolbar(undoStatus, undo));
            UpdateContinueUndo();
        }

        librarySummary = Text("");
        actions.Children.Add(librarySummary);
        AutomationProperties.SetLiveSetting(librarySummary, AutomationLiveSetting.Polite);
        var list = BuildList(PageTitle.Text, RowMenu, OpenRowAsync);
        var primaryAction = current == Page.Continue
            ? Button("Resume on Tubi", () => list.SelectedItem is DeskRow selected ? OpenRowAsync(selected) : Task.CompletedTask)
            : null;
        if (primaryAction is not null)
        {
            primaryAction.IsEnabled = false;
            AutomationProperties.SetAutomationId(primaryAction, "ContinueWatching.Primary");
            actions.Children.Add(primaryAction);
        }
        var viewport = new Grid();
        viewport.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        viewport.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        viewport.Children.Add(list);
        var rowActions = new DropDownButton
        {
            Content = T("Actions"), HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(8, 0, 0, 0), IsEnabled = false
        };
        Grid.SetColumn(rowActions, 1);
        viewport.Children.Add(rowActions);
        if (primaryAction is not null)
        {
            AutomationProperties.SetAutomationId(rowActions, "ContinueWatching.Actions");
            var flyout = new MenuFlyout();
            flyout.Opening += (_, _) =>
            {
                flyout.Items.Clear();
                if (list.SelectedItem is DeskRow selected) ContinueMenu(selected.Id, flyout);
            };
            rowActions.Flyout = flyout;
            focusContinueActions = id =>
            {
                var row = list.Items.OfType<DeskRow>().FirstOrDefault(item => item.Id == id);
                if (row is null) return;
                list.SelectedItem = row;
                rowActions.Focus(FocusState.Programmatic);
            };
            focusRestoredContinueRow = id =>
            {
                var row = list.Items.OfType<DeskRow>().FirstOrDefault(item => item.Id == id)
                    ?? list.Items.OfType<DeskRow>().FirstOrDefault();
                if (row is not null)
                {
                    list.SelectedItem = row;
                    list.ScrollIntoView(row);
                    primaryAction.Focus(FocusState.Programmatic);
                }
                else if (Navigation.SelectedItem is NavigationViewItem navigation)
                    navigation.Focus(FocusState.Programmatic);
            };
        }

        void UpdateRowActions()
        {
            if (list.SelectedItem is not DeskRow row || row.Id.Length == 0)
            {
                rowActions.IsEnabled = false;
                if (primaryAction is not null) primaryAction.IsEnabled = false;
                return;
            }
            lastFocusedRow = row.Id;
            rowActions.IsEnabled = true;
            if (primaryAction is not null)
            {
                AutomationProperties.SetName(rowActions, F("Actions for {0}", row.Label));
                var action = FindContinuingSeries(row.Id) is { } series ? ContinueAction(series) : null;
                primaryAction.IsEnabled = action is not null;
                if (action is not null)
                {
                    primaryAction.Content = T(ContinueActionLabel(action));
                    AutomationProperties.SetHelpText(primaryAction, row.Label);
                }
            }
            else rowActions.Flyout = RowMenu(row);
        }
        updateContinueActions = primaryAction is null ? null : UpdateRowActions;
        list.SelectionChanged += (_, _) => UpdateRowActions();
        PageBody.Content = viewport;
        libraryList = list;
        RefreshRows();
        if (current == Page.Continue)
        {
            list.SelectedIndex = list.SelectedIndex < 0 && list.Items.Count > 0 ? 0 : list.SelectedIndex;
            StartContinueWatchingLookup();
        }
    }

    private void SetFilter(WatchlistOptions options)
    {
        filters = options;
        RefreshRows();
        RestartRatings();
    }

    private WatchlistResult Watchlist() => LibraryQueries.Watchlist(services.Library.Snapshot, filters, search, scores,
        favourites: current == Page.Favourites);

    private void RefreshRows()
    {
        if (libraryList is null || librarySummary is null)
            return;
        var library = services.Library.Snapshot;
        string? selected = lastFocusedRow;
        DeskRow[] rows;
        string? summary = null;
        switch (current)
        {
            case Page.Queue:
                var byId = library.Titles.ToDictionary(title => title.Id);
                var queued = library.Queue.Select(id => byId[id]).ToArray();
                rows = queued.Select(TitleRow).ToArray();
                summary = rows.Length > 0 ? F("Known film runtime {0}", TimeText(queued.Sum(t => (long)(t.RuntimeSeconds ?? 0)))) : null;
                break;
            case Page.Continue:
                rows = services.Playback.Rows.Select(ContinueRow).ToArray();
                break;
            case Page.Diary:
                var items = new List<DeskRow>();
                string? month = null;
                foreach (var viewing in library.Diary.OrderByDescending(v => v.WatchedOn).ThenBy(v => v.Id))
                {
                    var local = viewing.WatchedOn.ToLocalTime();
                    string group = local.ToString("Y", CultureInfo.CurrentCulture);
                    if (group != month)
                    {
                        items.Add(new("", group, ""));
                        month = group;
                    }
                    items.Add(new(viewing.Id.ToString(), viewing.DisplayName, local.ToString("f", CultureInfo.CurrentCulture)));
                }
                rows = items.ToArray();
                break;
            default:
                var result = Watchlist();
                rows = result.Titles.Select(TitleRow).ToArray();
                var notes = new List<string>();
                if (result.HasUnknownRuntime) notes.Add(T("Films without a known runtime are hidden."));
                if (result.HasUnknownImdb) notes.Add(T("Titles without an IMDb score are hidden."));
                summary = notes.Count == 0 ? null : string.Join(" ", notes);
                break;
        }
        if (current == Page.Continue)
        {
            RefreshContinueRows(libraryList, rows, selected);
            UpdateContinueUndo();
        }
        else
            libraryList.ItemsSource = rows;
        librarySummary.Text = summary ?? (rows.Length == 0 ? T(current switch
        {
            Page.Continue => "Films and episodes with verified playback progress will appear here.",
            Page.Diary => "Mark a title as watched or log a rewatch to start your diary.",
            Page.Queue => "Add titles to Watch Next to plan what to watch.",
            Page.Favourites => "Add a saved title to Favourites to find it here.", _ => "No titles match this view."
        }) : F("{0:N0} results", rows.Count(row => row.Id.Length > 0)));
        if (selected is not null && current != Page.Continue)
            libraryList.SelectedItem = rows.FirstOrDefault(row => row.Id == selected);
    }

    private void RefreshContinueRows(ListView list, DeskRow[] rows, string? selected)
    {
        if (list.ItemsSource is not ObservableCollection<DeskRow> items)
        {
            list.ItemsSource = new ObservableCollection<DeskRow>(rows);
            return;
        }

        // Keep the realised item and action controls alive while catalogue results update their labels.
        var existing = items.ToDictionary(item => item.Id, StringComparer.Ordinal);
        var remaining = rows.Select(row => row.Id).ToHashSet(StringComparer.Ordinal);
        for (int index = items.Count - 1; index >= 0; index--)
            if (!remaining.Contains(items[index].Id)) items.RemoveAt(index);

        for (int index = 0; index < rows.Length; index++)
        {
            var row = rows[index];
            if (!existing.TryGetValue(row.Id, out var item))
            {
                items.Insert(index, row);
                continue;
            }
            if (!ReferenceEquals(items[index], item)) items.Move(items.IndexOf(item), index);
            item.Update(row);
            if (list.ContainerFromItem(item) is ListViewItem container &&
                AutomationProperties.GetName(container) != item.AutomationLabel)
                AutomationProperties.SetName(container, item.AutomationLabel);
        }

        if (selected is not null && (list.SelectedItem as DeskRow)?.Id != selected)
            list.SelectedItem = items.FirstOrDefault(row => row.Id == selected);
        updateContinueActions?.Invoke();
    }

    private DeskRow TitleRow(SavedTitle title)
    {
        var parts = new List<string>
        {
            T(title.Kind switch { TitleKind.Film => "Film", TitleKind.Series => "TV Series", _ => "Episode" })
        };
        if (title.RuntimeSeconds is int runtime) parts.Add(TimeText(runtime));
        if (title.IsFavourite) parts.Add(T("Favourite"));
        if (title.IsWatched) parts.Add(T("Watched"));
        if (current != Page.Queue && services.Library.Snapshot.Queue.Contains(title.Id)) parts.Add(T("In Watch Next"));
        var rating = scores.GetValueOrDefault(title.Id);
        if (rating.Imdb is double imdb) parts.Add(F("IMDb {0:0.0}", imdb));
        if (rating.Tmdb is double tmdb) parts.Add(F("TMDB {0:0.0}", tmdb));
        if (services.Playback.Find(title.Id) is { } film) parts.Add(F("{0} remaining", TimeText(film.Remaining)));
        return new(title.Id, title.DisplayName, string.Join("  ·  ", parts));
    }

    private ListView BuildList(string label, Func<DeskRow, MenuFlyout?> menu, Func<DeskRow, Task> open)
    {
        var list = new ListView
        {
            ItemTemplate = (DataTemplate)Root.Resources["DeskRowTemplate"],
            SelectionMode = ListViewSelectionMode.Single, IsItemClickEnabled = true
        };
        AutomationProperties.SetName(list, label);
        list.ItemClick += async (_, args) =>
        {
            if (args.ClickedItem is DeskRow { Id.Length: > 0 } row)
                await RunAsync(() => open(row));
        };
        list.ContainerContentChanging += (_, args) =>
        {
            var item = args.ItemContainer;
            var row = args.Item as DeskRow;
            AutomationProperties.SetAutomationId(item, row is { Id.Length: > 0 } ? $"DeskRow.{row.Id}" : "");
            item.ContextFlyout = null;
            item.IsEnabled = row?.Id.Length > 0;
            if (row is not null)
            {
                AutomationProperties.SetName(item, row.AutomationLabel);
                item.ContextRequested -= ShowRowContext;
                item.ContextRequested += ShowRowContext;
                item.Tag = row;
            }
            else
                item.Tag = null;
        };
        return list;

        void ShowRowContext(UIElement sender, ContextRequestedEventArgs args)
        {
            if (sender is not ListViewItem { Tag: DeskRow { Id.Length: > 0 } row } item || menu(row) is not { } flyout)
                return;
            if (args.TryGetPosition(item, out var point))
                flyout.ShowAt(item, new Microsoft.UI.Xaml.Controls.Primitives.FlyoutShowOptions { Position = point });
            else
                flyout.ShowAt(item);
            args.Handled = true;
        }
    }

    private Task OpenRowAsync(DeskRow row) => current switch
    {
        Page.Continue => OpenContinueRowAsync(row.Id),
        Page.Diary => services.Library.Snapshot.Diary.FirstOrDefault(v => v.Id.ToString() == row.Id) is { } viewing
            ? OpenAsync(Catalogue.ParseTitle(viewing.Url)!.Url) : Task.CompletedTask,
        _ => OpenSavedAsync(row.Id)
    };

    private Task OpenSavedAsync(string id)
    {
        var title = services.Library.Snapshot.Titles.FirstOrDefault(t => t.Id == id);
        return title is null ? Task.CompletedTask : OpenAsync(title.Url, services.Playback.Find(id));
    }

    private MenuFlyout? RowMenu(DeskRow row)
    {
        var library = services.Library.Snapshot;
        var menu = new MenuFlyout();
        var items = menu.Items;
        if (current == Page.Continue)
            return ContinueMenu(row.Id, menu);
        if (current == Page.Diary)
        {
            var viewing = library.Diary.FirstOrDefault(v => v.Id.ToString() == row.Id);
            if (viewing is null) return null;
            AddMenu(items, T("Open on Tubi"), () => OpenAsync(Catalogue.ParseTitle(viewing.Url)!.Url));
            AddMenu(items, T("Edit Viewing Date…"), () => EditViewingAsync(viewing));
            AddMenu(items, T("Remove Entry"), () => ModifyAsync(() => services.Library.RemoveViewingAsync(viewing.Id), rebuild: true));
            return menu;
        }

        var title = library.Titles.FirstOrDefault(t => t.Id == row.Id);
        if (title is null)
            return null;
        AddMenu(items, T("Open on Tubi"), () => OpenAsync(title.Url));
        if (current == Page.Watchlist && Catalogue.ParseTitle(title.Url)?.Kind == TitleKind.Series)
            AddMenu(items, T("Series Progress"), () => ShowSeriesProgressAsync(title));
        if (services.Playback.Find(title.Id) is { } resume)
            AddMenu(items, T("Resume on Tubi"), () => OpenAsync(resume.Url, resume));
        if (artwork.ContainsKey(title.Id))
            AddMenu(items, T("Title Details"), () => TitleInfoAsync(title));
        if (imdbIds.TryGetValue(title.Id, out var imdbId))
            AddMenu(items, T("Open IMDb"), () => LaunchAsync($"https://www.imdb.com/title/{imdbId}/"));
        if (tmdbLinks.TryGetValue(title.Id, out var tmdb))
            AddMenu(items, T("Open TMDB"), () => LaunchAsync(tmdb.Url));
        bool queued = library.Queue.Contains(title.Id);
        AddMenu(items, T(queued ? "Remove from Watch Next" : "Add to Watch Next"), () =>
            ModifyAsync(() => queued ? services.Library.RemoveFromQueueAsync(title.Id) : services.Library.EnqueueAsync(title.Id),
                rebuild: current == Page.Queue));
        if (current == Page.Queue)
        {
            int index = library.Queue.IndexOf(title.Id);
            if (index > 0) AddMenu(items, T("Move Up"), () => ModifyAsync(() => services.Library.MoveAsync(title.Id, -1), rebuild: true));
            if (index + 1 < library.Queue.Length) AddMenu(items, T("Move Down"), () => ModifyAsync(() => services.Library.MoveAsync(title.Id, 1), rebuild: true));
            AddMenu(items, T("Mark Watched and Remove"), () =>
                ModifyAsync(() => services.Library.MarkWatchedAsync(title.Id, true, complete: true), rebuild: true));
        }

        AddMenu(items, T(title.IsFavourite ? "Remove from Favourites" : "Add to Favourites"),
            () => ModifyAsync(() => services.Library.SetFavouriteAsync(title.Id, !title.IsFavourite)));
        AddMenu(items, T(title.IsWatched ? "Mark Unwatched" : "Mark Watched"),
            () => ModifyAsync(() => services.Library.MarkWatchedAsync(title.Id, !title.IsWatched)));
        if (title.IsWatched)
            AddMenu(items, T("Log Rewatch"), () => ModifyAsync(() => services.Library.MarkWatchedAsync(title.Id, true, rewatch: true)));

        if (library.Collections.Length > 0)
        {
            var submenu = new MenuFlyoutSubItem { Text = T("Collections") };
            foreach (var collection in library.Collections.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                bool included = collection.TitleIds.Contains(title.Id);
                var toggle = new ToggleMenuFlyoutItem { Text = collection.Name, IsChecked = included };
                toggle.Click += async (_, _) => await RunAsync(() =>
                    ModifyAsync(() => services.Library.SetMembershipAsync(collection.Id, title.Id, toggle.IsChecked)));
                submenu.Items.Add(toggle);
            }
            items.Add(submenu);
        }
        AddMenu(items, T("Remove from Watchlist"), async () =>
        {
            if (await ConfirmAsync(T("Remove from Watchlist"), F("Remove {0} from your Watchlist and its Collections?", title.DisplayName)))
                await ModifyAsync(() => services.Library.RemoveAsync(title.Id), rebuild: current == Page.Queue);
        });
        return menu;
    }

    private async Task TitleInfoAsync(SavedTitle title)
    {
        var section = new StackPanel { Spacing = 12 };
        if (artwork.GetValueOrDefault(title.Id) is { } image && TitleDetails.AllowedArtwork(image))
        {
            var poster = new Image { Source = new BitmapImage(new Uri(image)) { DecodePixelWidth = 360 }, MaxHeight = 220 };
            AutomationProperties.SetName(poster, F("Artwork for {0}", title.DisplayName));
            section.Children.Add(poster);
        }
        section.Children.Add(Text(TitleRow(title).Detail));
        _ = await DialogueAsync(title.DisplayName, section);
    }

    private async Task EditViewingAsync(Viewing viewing)
    {
        var local = viewing.WatchedOn.ToLocalTime();
        var date = new DatePicker { Date = local, Header = T("Viewing Date") };
        var time = new TimePicker { Time = local.TimeOfDay, Header = T("Viewing Time") };
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(date);
        body.Children.Add(time);
        if (await DialogueAsync(T("Edit Viewing Date…"), body, T("Save")) != ContentDialogResult.Primary)
            return;
        var wall = DateTime.SpecifyKind(date.Date.Date + time.Time, DateTimeKind.Unspecified);
        var zone = TimeZoneInfo.Local;
        if (zone.IsInvalidTime(wall))
        {
            Notify(T("Choose a time outside the daylight-saving clock change."), InfoBarSeverity.Warning);
            return;
        }
        TimeSpan offset = zone.IsAmbiguousTime(wall) && zone.GetAmbiguousTimeOffsets(wall).Contains(local.Offset)
            ? local.Offset : zone.GetUtcOffset(wall);
        var value = new DateTimeOffset(wall, offset).ToUniversalTime();
        await ModifyAsync(() => services.Library.UpdateViewingAsync(viewing.Id, value));
    }

    private async Task ModifyAsync(Func<Task> change, bool rebuild = false)
    {
        await change();
        if (rebuild)
        {
            BuildNavigation();
            if (current != Page.Browser) RenderPage();
        }
        else
            RefreshRows();
    }

    private void ResetFilters()
    {
        filters = WatchlistOptions.Default;
        search = "";
        activeView = null;
        sidebarCollection = null;
    }

    private void RestoreView(Guid id)
    {
        if (services.Library.Snapshot.SavedViews.FirstOrDefault(v => v.Id == id) is not { } view) return;
        activeView = id;
        sidebarCollection = null;
        search = view.Search;
        filters = view.Options;
        ShowPage(Page.Watchlist);
    }

    private void OpenCollection(Guid id)
    {
        ResetFilters();
        filters = filters with { CollectionId = id };
        sidebarCollection = id;
        ShowPage(Page.Watchlist);
    }

    private async Task NewCollectionAsync()
    {
        string? name = await TextPromptAsync(T("New Collection…"), T("Name"));
        if (name is not null) await ModifyAsync(() => services.Library.SaveCollectionAsync(null, name), rebuild: true);
    }

    private async Task RenameCollectionAsync(Collection collection)
    {
        string? name = await TextPromptAsync(T("Rename Collection"), T("Name"), collection.Name);
        if (name is not null) await ModifyAsync(() => services.Library.SaveCollectionAsync(collection.Id, name), rebuild: true);
    }

    private async Task DeleteCollectionAsync(Collection collection)
    {
        if (!await ConfirmAsync(T("Delete Collection"), F("Delete the collection {0}?", collection.Name))) return;
        await services.Library.DeleteCollectionAsync(collection.Id);
        bool clearedCollectionFilter = filters.CollectionId == collection.Id;
        if (clearedCollectionFilter) filters = filters with { CollectionId = null };
        if (sidebarCollection == collection.Id) sidebarCollection = null;
        BuildNavigation();
        if (current != Page.Browser) RenderPage();
        if (clearedCollectionFilter && current is (Page.Watchlist or Page.Favourites))
            RestartRatings();
    }

    private async Task SaveViewAsync()
    {
        string? name = await TextPromptAsync(T("Save Current View…"), T("Name"));
        if (name is not null) await ModifyAsync(() => services.Library.SaveViewAsync(name, search, filters), rebuild: true);
    }

    private async Task RenameViewAsync(SavedView view)
    {
        string? name = await TextPromptAsync(T("Rename Saved View"), T("Name"), view.Name);
        if (name is not null) await ChangeViewAsync(view.Id, value => value with { Name = name });
    }

    private Task ChangeViewAsync(Guid id, Func<SavedView, SavedView> edit) =>
        ModifyAsync(() => services.Library.EditViewAsync(id, edit), rebuild: true);

    private async Task DeleteViewAsync(SavedView view)
    {
        if (!await ConfirmAsync(T("Delete Saved View"), F("Delete the saved view {0}?", view.Name))) return;
        if (activeView == view.Id) activeView = null;
        await ModifyAsync(() => services.Library.DeleteViewAsync(view.Id), rebuild: true);
    }
}
