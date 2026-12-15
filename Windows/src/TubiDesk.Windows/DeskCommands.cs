using System.Collections.Immutable;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.ApplicationModel.Resources;
using Microsoft.Windows.Storage.Pickers;
using TubiDesk.Core;
using TubiDesk.Infrastructure;
using global::Windows.Graphics;
using global::Windows.System;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private ResourceManager? resourceManager;
    private ResourceContext? resourceContext;
    private readonly Dictionary<string, string> translations = new(StringComparer.Ordinal);
    private readonly record struct Option<T>(string Label, T Value)
    {
        public override string ToString() => Label;
    }

    private void SetLanguage(string? language)
    {
        var culture = language is not null && Languages.Contains(language) ? CultureInfo.GetCultureInfo(language) : systemUiCulture;
        Root.Language = culture.Name.Length == 0 ? "en-GB" : culture.Name;
        CultureInfo.CurrentCulture = language is null ? systemFormatCulture : culture;
        CultureInfo.CurrentUICulture = culture;
        translations.Clear();
        try
        {
            resourceManager ??= new ResourceManager();
            resourceContext = resourceManager.CreateResourceContext();
            resourceContext.QualifierValues["Language"] = Root.Language;
        }
        catch (Exception ex) when (ex is COMException or FileNotFoundException)
        {
            resourceManager = null;
            resourceContext = null;
        }
    }

    private string T(string text)
    {
        if (translations.TryGetValue(text, out var translated))
            return translated;
        string key = "Resources/" + TextKey(text);
        string value = resourceManager is not null && resourceContext is not null
            ? resourceManager.MainResourceMap.TryGetValue(key, resourceContext)?.ValueAsString ?? text : text;
        translations[text] = value;
        return value;
    }

    private static string TextKey(string text) => "s_" + Convert.ToHexStringLower(
        System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(text)))[..16];
    private string F(string text, params object[] values) => string.Format(CultureInfo.CurrentCulture, T(text), values);

    private async Task RunAsync(Func<Task> action)
    {
        if (closing.IsCancellationRequested)
            return;
        try { await action(); }
        catch (OperationCanceledException) when (closing.IsCancellationRequested) { }
        catch (BackupException ex)
        {
            Notify(T(ex.Reason switch
            {
                BackupFailure.TooLarge => "Tubi Desk library backups must be 16 MB or smaller.",
                BackupFailure.Unsupported => "This backup format is not supported by this version of Tubi Desk.",
                BackupFailure.PreviewChanged => "Your library changed. Preview the backup again before importing.",
                _ => "This file is not a valid Tubi Desk library backup."
            }), InfoBarSeverity.Error);
        }
        catch (ArgumentException) { Notify(T("Enter a valid, unique value."), InfoBarSeverity.Warning); }
        catch (UpdateRateLimitException)
        {
            if (await DialogueAsync(T("Could Not Check for Updates"), Text(T("GitHub has limited update requests. Try again later.")),
                T("View on GitHub")) == ContentDialogResult.Primary)
                await LaunchAsync(GitHubUpdates.Releases);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or HttpRequestException
            or JsonException or COMException or OperationCanceledException or InvalidOperationException)
        {
            Notify(T("The action could not be completed. Try again."), InfoBarSeverity.Error);
        }
    }

    private void Notify(string message, InfoBarSeverity severity)
    {
        var bar = current == Page.Browser ? BrowserStatus : Status;
        bar.Severity = severity;
        bar.ActionButton = null;
        bar.Message = message;
        bar.IsOpen = true;
    }

    private Button Button(string label, Func<Task> action, bool localise = true)
    {
        var button = new Button { Content = localise ? T(label) : label };
        button.Click += async (_, _) => await RunAsync(action);
        return button;
    }

    private AppBarButton AppButton(string label, Symbol icon, Func<Task> action, bool localise = true)
    {
        var button = new AppBarButton { Label = localise ? T(label) : label, Icon = new SymbolIcon(icon) };
        ToolTipService.SetToolTip(button, button.Label);
        button.Click += async (_, _) => await RunAsync(action);
        return button;
    }

    private static AppBarButton ValueButton(string label) => new() { Label = label, IsEnabled = false };
    private static TextBlock Text(string value) => new() { Text = value, TextWrapping = TextWrapping.WrapWholeWords };
    private TextBlock Heading(string value)
    {
        var heading = Text(T(value));
        heading.FontSize = 20;
        heading.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        AutomationProperties.SetHeadingLevel(heading, Microsoft.UI.Xaml.Automation.Peers.AutomationHeadingLevel.Level2);
        return heading;
    }

    private TextBox Input(string header, string value = "") => new()
    {
        Header = T(header), Text = value, MaxLength = 2_048, MinWidth = 180
    };

    private CommandBar Toolbar(params FrameworkElement[] elements)
    {
        var bar = new CommandBar { DefaultLabelPosition = CommandBarDefaultLabelPosition.Right, IsDynamicOverflowEnabled = true };
        foreach (var element in elements)
            bar.PrimaryCommands.Add(new AppBarElementContainer { Content = element });
        return bar;
    }

    private MenuFlyout Menu(params (string Label, Func<Task> Action)[] entries)
    {
        var menu = new MenuFlyout();
        foreach (var (label, action) in entries)
            AddMenu(menu.Items, label, action);
        return menu;
    }

    private void AddMenu(IList<MenuFlyoutItemBase> items, string label, Func<Task> action)
    {
        var entry = new MenuFlyoutItem { Text = label };
        entry.Click += async (_, _) => await RunAsync(action);
        items.Add(entry);
    }

    private ComboBox Choose<T>(string label, IReadOnlyList<(string Label, T Value)> choices, T selected, Action<T> change)
    {
        var options = choices.Select(item => new Option<T>(item.Label, item.Value)).ToArray();
        var box = new ComboBox
        {
            Header = this.T(label), ItemsSource = options, HorizontalAlignment = HorizontalAlignment.Stretch,
            SelectedIndex = Array.FindIndex(options, option => EqualityComparer<T>.Default.Equals(option.Value, selected))
        };
        box.SelectionChanged += (_, _) => { if (box.SelectedItem is Option<T> option) change(option.Value); };
        return box;
    }

    private async Task<ContentDialogResult> DialogueAsync(string title, object content, string? primary = null,
        string? secondary = null, Action<ContentDialog>? prepare = null)
    {
        if (activeDialog is not null || closing.IsCancellationRequested)
            return ContentDialogResult.None;
        var dialog = new ContentDialog
        {
            XamlRoot = Root.XamlRoot, Title = title, Content = content,
            PrimaryButtonText = primary ?? "", SecondaryButtonText = secondary ?? "",
            CloseButtonText = T(primary is null ? "Close" : "Cancel"),
            DefaultButton = primary is null ? ContentDialogButton.Close : ContentDialogButton.Primary,
            RequestedTheme = Root.RequestedTheme
        };
        prepare?.Invoke(dialog);
        activeDialog = dialog;
        try { return await dialog.ShowAsync(); }
        finally { activeDialog = null; }
    }

    private async Task<bool> ConfirmAsync(string title, string description) =>
        await DialogueAsync(title, Text(description), T("Confirm")) == ContentDialogResult.Primary;

    private async Task<string?> TextPromptAsync(string title, string label, string initial = "")
    {
        var input = Input(label, initial);
        return await DialogueAsync(title, input, T("OK"),
            prepare: dialog => dialog.Opened += (_, _) => { input.Focus(FocusState.Programmatic); input.SelectAll(); })
            == ContentDialogResult.Primary ? input.Text.Trim() : null;
    }

    private async Task SearchAsync()
    {
        string? query = await TextPromptAsync(T("Search Tubi"), T("Search"));
        if (!string.IsNullOrWhiteSpace(query))
            await OpenAsync(Catalogue.Search(query));
    }

    private async Task OpenLinkAsync()
    {
        string? value = await TextPromptAsync(T("Open Tubi Link…"), T("Tubi Link"));
        if (value is not null) await OpenAsync(value);
    }

    private Task OpenCurrentExternallyAsync()
    {
        string? address = browser.Address;
        return Uri.TryCreate(address, UriKind.Absolute, out var uri) && Catalogue.CanEmbed(uri)
            ? LaunchAsync(address) : Task.CompletedTask;
    }

    private static async Task LaunchAsync(string address)
    {
        if (Uri.TryCreate(address, UriKind.Absolute, out var uri) && Catalogue.IsHttps(uri))
            _ = await Launcher.LaunchUriAsync(uri);
    }

    private async Task QuickOpenAsync()
    {
        if (!ready) return;
        var library = services.Library.Snapshot;
        var lookup = new Dictionary<string, QuickResult>();
        var query = Input("Search Titles, Collections and Saved Views");
        var list = BuildList(T("Quick Open…"), _ => null, row =>
        {
            listSelection = row;
            activeDialog?.Hide();
            return Task.CompletedTask;
        });
        list.MaxHeight = 340;
        var content = new StackPanel { Spacing = 8 };
        content.Children.Add(query);
        content.Children.Add(list);
        Refilter();
        query.TextChanged += (_, _) => Refilter();
        query.KeyDown += (_, args) =>
        {
            if (args.Key is not (VirtualKey.Up or VirtualKey.Down) || list.Items.Count == 0) return;
            list.SelectedIndex = Math.Clamp(list.SelectedIndex + (args.Key == VirtualKey.Up ? -1 : 1), 0, list.Items.Count - 1);
            list.ScrollIntoView(list.SelectedItem);
            args.Handled = true;
        };
        var result = await DialogueAsync(T("Quick Open…"), content, T("Open"),
            prepare: dialog => dialog.Opened += (_, _) => query.Focus(FocusState.Programmatic));
        var selected = listSelection ?? (result == ContentDialogResult.Primary ? list.SelectedItem as DeskRow : null);
        listSelection = null;
        if (selected is null || !lookup.TryGetValue(selected.Id, out var entry))
            return;
        switch (entry.Group)
        {
            case QuickGroup.Title: await OpenSavedAsync(entry.Id); break;
            case QuickGroup.Collection: OpenCollection(Guid.Parse(entry.Id)); break;
            case QuickGroup.SavedView: RestoreView(Guid.Parse(entry.Id)); break;
        }

        void Refilter()
        {
            lookup.Clear();
            list.ItemsSource = LibraryQueries.QuickOpen(library, query.Text).Select(item =>
            {
                string key = $"{item.Group}/{item.Id}";
                lookup.Add(key, item);
                return new DeskRow(key, item.Label, T(item.Group switch
                {
                    QuickGroup.Collection => "Collection", QuickGroup.SavedView => "Saved View", _ => "Title"
                }));
            }).ToArray();
            list.SelectedIndex = list.Items.Count > 0 ? 0 : -1;
        }
    }

    private DeskRow? listSelection;

    private async Task PickAsync()
    {
        var options = Watchlist().Titles;
        SavedTitle? chosen = LibraryQueries.Pick(options, null);
        while (chosen is not null)
        {
            var result = await DialogueAsync(T("Pick for Me"), Text(chosen.DisplayName), T("Open on Tubi"),
                options.Count > 1 ? T("Pick Again") : null);
            if (result == ContentDialogResult.Primary) { await OpenSavedAsync(chosen.Id); return; }
            if (result != ContentDialogResult.Secondary) return;
            chosen = LibraryQueries.Pick(options, chosen.Id);
        }
        Notify(T("No titles match this view."), InfoBarSeverity.Informational);
    }

    private async Task DoubleFeatureAsync()
    {
        string? input = await TextPromptAsync(T("Pick a Double Feature"), T("Total Time in Minutes"), "165");
        if (input is null) return;
        if (!int.TryParse(input, CultureInfo.CurrentCulture, out int budget) || budget is < 1 or > 1440)
        {
            Notify(T("Enter a time budget from 1 to 1,440 minutes."), InfoBarSeverity.Warning);
            return;
        }
        var eligible = Watchlist().Titles;
        DoubleFeature? pair = LibraryQueries.PickPair(eligible, budget);
        if (pair is null)
        {
            Notify(T("No two unwatched films with known runtimes fit this budget."), InfoBarSeverity.Informational);
            return;
        }

        while (true)
        {
            var body = new StackPanel { Spacing = 12 };
            foreach (var title in new[] { pair.First, pair.Second })
            {
                body.Children.Add(Text($"{title.DisplayName}  ·  {TimeText(title.RuntimeSeconds!.Value)}"));
                var preview = title.Id;
                body.Children.Add(Button("Open on Tubi", async () =>
                {
                    activeDialog?.Hide();
                    await OpenSavedAsync(preview);
                }));
            }
            body.Children.Add(Text(F("Combined runtime {0}", TimeText(pair.TotalSeconds))));
            var result = await DialogueAsync(T("Pick a Double Feature"), body, T("Add Both to Watch Next"), T("Pick Again"));
            if (result == ContentDialogResult.Primary)
            {
                await ModifyAsync(() => services.Library.EnqueueAsync(pair.First.Id, pair.Second.Id));
                return;
            }
            if (result != ContentDialogResult.Secondary) return;
            pair = LibraryQueries.PickPair(eligible, budget) ?? pair;
        }
    }

    private async Task ExportAsync()
    {
        if (!ready) return;
        var includeProgress = new CheckBox
        {
            Content = T("Include Continue Watching"),
            IsEnabled = playbackReady && !services.Playback.Entries.IsEmpty
        };
        AutomationProperties.SetAutomationId(includeProgress, "LibraryBackup.IncludeProgress");
        var options = new StackPanel { Spacing = 8 };
        options.Children.Add(includeProgress);
        options.Children.Add(Text(T(!playbackReady ? "Continue Watching could not be opened."
            : services.Playback.Entries.IsEmpty ? "There is no saved Continue Watching progress."
            : "The backup will include saved titles, playback positions and dismissed suggestions when this option is selected.")));
        if (await DialogueAsync(T("Back Up Library…"), options, T("Continue")) != ContentDialogResult.Primary)
            return;
        var picker = new FileSavePicker(AppWindow.Id) { SuggestedFileName = "Tubi Desk Library" };
        picker.FileTypeChoices.Add(T("Tubi Desk Library Backup"), [".json"]);
        var result = await picker.PickSaveFileAsync();
        if (result is null) return;
        var snapshot = services.Library.Snapshot;
        ImmutableArray<PlaybackPosition>? progress =
            includeProgress.IsChecked == true ? services.Playback.Entries : null;
        var bytes = await Task.Run(() => LibraryBackup.Encode(snapshot, progress), closing.Token);
        await AtomicFile.WriteAsync(result.Path, bytes, closing.Token);
        Notify(T("Library backup saved."), InfoBarSeverity.Success);
    }

    private async Task ImportAsync()
    {
        if (!ready) return;
        var picker = new FileOpenPicker(AppWindow.Id);
        picker.FileTypeFilter.Add(".json");
        var chosen = await picker.PickSingleFileAsync();
        if (chosen is null) return;
        var incoming = await Task.Run(async () =>
        {
            await using var file = File.OpenRead(chosen.Path);
            return await LibraryBackup.ReadAsync(file, closing.Token);
        }, closing.Token);
        var baseline = services.Library.Snapshot;
        var preview = await Task.Run(() => LibraryBackup.Preview(baseline, incoming), closing.Token);
        if (incoming.ContinueWatching is not null)
        {
            await ReviewProgressBackupAsync(Path.GetFileName(chosen.Path), incoming, preview);
            return;
        }
        if (!preview.HasChanges)
        {
            _ = await DialogueAsync(T("Restore Library…"), Text(T("This backup adds no changes to your library.")));
            return;
        }
        if (await DialogueAsync(T("Restore Library…"), new ScrollViewer { Content = BuildLibraryBackupPreview(preview), MaxHeight = 430 },
            T("Merge Library")) != ContentDialogResult.Primary) return;
        await services.Library.ApplyImportAsync(preview, closing.Token);
        RefreshAfterLibraryRestore();
        Notify(T("Library backup merged."), InfoBarSeverity.Success);
    }

    private StackPanel BuildLibraryBackupPreview(MergePreview preview)
    {
        var content = new StackPanel { Spacing = 8 };
        content.Children.Add(Text(F("Watchlist {0} added, {1} updated", preview.NewTitles, preview.UpdatedTitles)));
        content.Children.Add(Text(F("Collections {0} added, {1} updated", preview.NewCollections, preview.UpdatedCollections)));
        content.Children.Add(Text(F("Saved Views {0} added, {1} updated", preview.NewViews, preview.UpdatedViews)));
        content.Children.Add(Text(F("Watch Next {0} appended, {1} already queued", preview.AppendedQueue.Length, preview.AlreadyQueued)));
        if (preview.AppendedQueue.Length > 0)
        {
            var ordered = new ListView
            {
                ItemsSource = preview.AppendedQueue.Select(title => title.DisplayName).ToArray(),
                SelectionMode = ListViewSelectionMode.None, MaxHeight = 180
            };
            AutomationProperties.SetName(ordered, T("Watch Next"));
            content.Children.Add(ordered);
        }
        content.Children.Add(Text(F("Viewing Diary {0} added", preview.NewViewings)));
        return content;
    }

    private void RefreshAfterLibraryRestore()
    {
        BuildNavigation();
        if (current == Page.Browser) ShowTitleCommands(); else RenderPage();
        RestartRatings();
    }

    private static string TimeText(long seconds)
    {
        var span = TimeSpan.FromSeconds(seconds);
        return span.TotalHours >= 1
            ? $"{(long)span.TotalHours}:{span.Minutes:00}:{span.Seconds:00}" : $"{span.Minutes}:{span.Seconds:00}";
    }

    private void RenderDiscover()
    {
        var content = new StackPanel { Spacing = 16, MaxWidth = 1030, HorizontalAlignment = HorizontalAlignment.Stretch };
        var hero = new Grid { Height = 220, CornerRadius = new CornerRadius(12) };
        hero.Children.Add(Artwork("cinema.jpg"));
        var shades = new LinearGradientBrush { StartPoint = new(0, 0), EndPoint = new(1, 0) };
        shades.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(225, 14, 8, 29), Offset = 0 });
        shades.GradientStops.Add(new GradientStop { Color = global::Windows.UI.Color.FromArgb(12, 14, 8, 29), Offset = 1 });
        hero.Children.Add(new Border { Background = shades });
        var message = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(24), Spacing = 12 };
        var title = Heading("Find your next film night.");
        title.FontSize = 32;
        title.Foreground = new SolidColorBrush(Microsoft.UI.Colors.White);
        message.Children.Add(title);
        var browse = Button("Browse Tubi", () => OpenAsync(Catalogue.Home));
        browse.Style = Application.Current.Resources["AccentButtonStyle"] as Style;
        message.Children.Add(browse);
        hero.Children.Add(message);
        content.Children.Add(hero);
        content.Children.Add(Toolbar(Button("Films", () => OpenAsync(Catalogue.Home + "movies")),
            Button("TV Shows", () => OpenAsync(Catalogue.Home + "tv-shows")), Button("Search Tubi", SearchAsync),
            Button("Tubi Account", () => OpenAsync(Catalogue.Home + "account")),
            Button("Tubi List & History", () => OpenAsync(Catalogue.Home + "account/history"))));
        content.Children.Add(Heading("Browse by genre"));
        var tiles = new StackPanel { Spacing = 8 };
        tiles.Children.Add(Toolbar(Genre("Horror", "horror.jpg", "horror"),
            Genre("Cult Classics", "cult-classics.jpg", "cult_favorites"),
            Genre("Thrillers", "thriller.jpg", "thrillers"),
            Genre("Sci-Fi Thrillers", "science-fiction.jpg", "sci_fi_thriller")));
        content.Children.Add(tiles);
        content.Children.Add(Heading("All Categories"));
        content.Children.Add(Toolbar(Button("All Categories on Tubi", () => OpenAsync(Catalogue.Home + "categories")),
            Button("Refresh Categories", () => LoadCategoriesAsync(true))));
        var filter = Input("Filter Categories");
        content.Children.Add(filter);
        var list = BuildList(T("All Categories"), _ => null, row => OpenAsync(row.Id));
        list.MaxHeight = 650;
        content.Children.Add(list);
        var hint = Text("");
        content.Children.Add(hint);
        void RenderLinks()
        {
            string term = filter.Text.Trim();
            list.ItemsSource = categories.Where(item => LibraryQueries.Contains(item.Name, term)
                || LibraryQueries.Contains(item.Section, term)).Select(item => new DeskRow(item.Address, item.Name, item.Section)).ToArray();
            hint.Text = categoryLoading ? T("Loading Tubi categories…") : list.Items.Count == 0 ? T("No categories to show.") : "";
            list.Visibility = list.Items.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        filter.TextChanged += (_, _) => RenderLinks();
        RenderLinks();
        PageBody.Content = new ScrollViewer { Content = content };
    }

    private Button Genre(string label, string image, string route)
    {
        var button = Button(label, () => OpenAsync(Catalogue.Home + "category/" + route));
        var stack = new StackPanel { Width = 128, Spacing = 6 };
        var artwork = Artwork(image);
        artwork.Height = 66;
        stack.Children.Add(artwork);
        stack.Children.Add(Text(T(label)));
        button.Content = stack;
        AutomationProperties.SetName(button, T(label));
        return button;
    }

    private static Image Artwork(string name) => new()
    {
        Source = new BitmapImage(new Uri("ms-appx:///Assets/" + name)) { DecodePixelWidth = name == "cinema.jpg" ? 1000 : 256 },
        Stretch = Stretch.UniformToFill
    };

    private async Task LoadCategoriesAsync(bool refresh)
    {
        if (categoryLoading || (!refresh && DateTimeOffset.UtcNow - categoriesLoadedAt < TimeSpan.FromMinutes(10)))
            return;
        categoryLoading = true;
        if (current == Page.Discover) RenderDiscover();
        try
        {
            categories = await services.Categories.LoadAsync(Root.Language, closing.Token);
            categoriesLoadedAt = DateTimeOffset.UtcNow;
        }
        catch (Exception ex) when (ex is HttpRequestException or IOException or OperationCanceledException)
        {
            if (!closing.IsCancellationRequested && current == Page.Discover)
                Notify(T("Tubi’s category list couldn’t load."), InfoBarSeverity.Warning);
        }
        finally
        {
            categoryLoading = false;
            if (!closing.IsCancellationRequested && current == Page.Discover) RenderDiscover();
        }
    }

    private async Task AboutAsync()
    {
        var section = new StackPanel { Spacing = 10 };
        section.Children.Add(Text(F("Version {0}", typeof(App).Assembly.GetName().Version?.ToString(3) ?? "")));
        section.Children.Add(Text(T("An unofficial native companion for Tubi.")));
        section.Children.Add(Text(T("Tubi provides the catalogue, player and account services.")));
        section.Children.Add(Button("View on GitHub", () => LaunchAsync("https://github.com/wwessex/Tubi-Desk")));
        _ = await DialogueAsync(T("About Tubi Desk"), section);
    }
}
