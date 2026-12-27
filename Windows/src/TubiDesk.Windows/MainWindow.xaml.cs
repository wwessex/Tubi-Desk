using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using TubiDesk.Core;
using TubiDesk.Infrastructure;
using global::Windows.Foundation;
using global::Windows.Graphics;
using global::Windows.System;

namespace TubiDesk.Windows;

public sealed partial class MainWindow : Window
{
    private sealed record CollectionDestination(Guid Id);
    private enum Page { Discover, Browser, Watchlist, Favourites, Queue, Continue, Diary, Settings, SeriesProgress }
    private enum Presentation { Standard, Theatre, FullScreen, Floating }
    private readonly DeskServices services;
    private WebSession browser;
    private readonly CancellationTokenSource closing = new();
    private readonly Dictionary<string, Scores> scores = new(StringComparer.Ordinal);
    private readonly Dictionary<string, TmdbScore> tmdbLinks = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> imdbIds = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> artwork = new(StringComparer.Ordinal);
    private readonly Dictionary<RatingTitle, (Scores Scores, string? ImdbId, TmdbScore? Tmdb, DateTimeOffset Expires)> ratingCache = [];
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer tick;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer saveBounds;
    private readonly SemaphoreSlim preferenceWrites = new(1);
    private Preferences settings = new();
    private Page current = Page.Discover;
    private Presentation presentation;
    private Presentation beforeFullscreen;
    private TitlePage? currentTitle;
    private TitleDetails? details;
    private TitleDetails? publicDetails;
    private string? metadataKey;
    private string? detailState;
    private ListView? libraryList;
    private TextBlock? librarySummary;
    private WatchlistOptions filters = WatchlistOptions.Default;
    private string search = "";
    private Guid? activeView;
    private Guid? sidebarCollection;
    private ContentDialog? activeDialog;
    private bool ready;
    private bool openedBrowser;
    private bool readingBrowser;
    private bool playedThisVisit;
    private bool attemptedPublicDetails;
    private bool categoryLoading;
    private bool credentialBusy;
    private long ratingRevision;
    private string? lastFocusedRow;
    private CancellationTokenSource? ratingWork;
    private bool settingWindowBounds;
    private bool fromSiteFullscreen;
    private RectInt32? normalBounds;
    private IReadOnlyList<CategoryLink> categories = [];
    private DateTimeOffset categoriesLoadedAt;
    private DateTimeOffset nextDetails;
    private string? playerMessage;
    private string? outsideAddress;

    internal MainWindow(DeskServices services)
    {
        this.services = services;
        InitializeComponent();
        SystemBackdrop = new MicaBackdrop();
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "TubiDesk.ico"));
        browser = CreateBrowser();

        tick = DispatcherQueue.CreateTimer();
        tick.Interval = TimeSpan.FromSeconds(3);
        tick.Tick += async (_, _) => await ReadBrowserAsync();
        saveBounds = DispatcherQueue.CreateTimer();
        saveBounds.IsRepeating = false;
        saveBounds.Interval = TimeSpan.FromMilliseconds(700);
        saveBounds.Tick += async (_, _) => await RunAsync(SavePreferencesAsync);
        AppWindow.Changed += BoundsChanged;
        Closed += (_, _) =>
        {
            closing.Cancel();
            seriesProgressWork?.Cancel();
            ratingWork?.Cancel();
            tick.Stop();
            saveBounds.Stop();
            browser.Close();
            services.Dispose();
        };
    }

    private WebSession CreateBrowser()
    {
        var session = new WebSession(BrowserHost, services.BrowserProfile);
        session.Changed += BrowserChanged;
        session.Failed += (message, address) =>
        {
            playerMessage = message;
            outsideAddress = address;
            UpdateBrowserStatus();
        };
        session.PlayerFullscreen += HandleSiteFullscreen;
        session.AddedToMyList += page => RunAsync(async () =>
        {
            var metadata = await session.DetailsAsync(page);
            if (ReferenceEquals(browser, session) && session.Page?.Url == page.Url)
                await SaveTitleAsync(page, metadata, enqueue: false);
        });

        return session;
    }

    private async void Start(object sender, RoutedEventArgs args)
    {
        Root.Loaded -= Start;
        try
        {
            settings = await services.Settings.ReadAsync(closing.Token);
        }
        catch (OperationCanceledException) when (closing.IsCancellationRequested) { return; }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        {
            Notify(T("Could not read settings."), InfoBarSeverity.Warning);
        }

        if (closing.IsCancellationRequested) return;
        SetLanguage(settings.Language);
        ApplyAppearance();
        RestoreBounds();
        try
        {
            await services.Library.LoadAsync(closing.Token);
            ready = true;
        }
        catch (OperationCanceledException) when (closing.IsCancellationRequested) { return; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            Notify(T("Could not open the local library. Its file has been preserved."), InfoBarSeverity.Error);
        }

        if (closing.IsCancellationRequested) return;
        BuildMenus();
        BuildNavigation();
        RenderPage();

        // Let WinUI lay out the initial view before optional data can rebuild it.
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, async () =>
        {
            if (!closing.IsCancellationRequested)
                await Task.WhenAll(LoadOptionalDataAsync(), LoadCategoriesAsync(false));
        });
    }

    private async Task LoadOptionalDataAsync()
    {
        try
        {
            await services.Playback.LoadAsync(closing.Token);
            playbackReady = true;
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        { Notify(T("Could not read Continue Watching."), InfoBarSeverity.Warning); }
        try
        {
            if (File.Exists(services.ArtworkPath) && new FileInfo(services.ArtworkPath).Length <= 2_000_000)
            {
                var bytes = await File.ReadAllBytesAsync(services.ArtworkPath, closing.Token);
                var cached = JsonSerializer.Deserialize<Dictionary<string, string>>(bytes);
                foreach (var (id, address) in cached ?? [])
                    if (address is not null && TitleDetails.AllowedArtwork(address))
                        artwork[id] = address;
            }
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException) { }
        try { await services.LoadCredentialAsync(closing.Token); }
        catch (Exception ex) when (ex is IOException or COMException or UnauthorizedAccessException)
        { Notify(T("Could not read the saved TMDB token."), InfoBarSeverity.Warning); }

        await RefreshImdbAsync(false);
        RestartRatings();
        if (current is Page.Settings or Page.Continue)
            RenderPage();
    }

    private void BuildNavigation()
    {
        Navigation.MenuItems.Clear();
        Navigation.MenuItems.Add(new NavigationViewItemHeader { Content = T("Browse") });
        Nav(Page.Discover, "Discover", Symbol.Home);
        Nav(Page.Browser, "Tubi Website", Symbol.Play);
        var accountList = new NavigationViewItem { Content = T("Tubi List & History"), Tag = "history", Icon = new SymbolIcon(Symbol.List) };
        AutomationProperties.SetName(accountList, T("Tubi List & History"));
        Navigation.MenuItems.Add(accountList);
        Navigation.MenuItems.Add(new NavigationViewItemHeader { Content = T("On This PC") });
        Nav(Page.Watchlist, "Watchlist", Symbol.Library);
        Nav(Page.Favourites, "Favourites", Symbol.Favorite);
        Nav(Page.Queue, "Watch Next", Symbol.List);
        Nav(Page.Continue, "Continue Watching", Symbol.Play);
        Nav(Page.Diary, "Viewing Diary", Symbol.Calendar);
        var snapshot = services.Library.Snapshot;
        if (snapshot.SavedViews.Any(v => v.IsPinned))
            Navigation.MenuItems.Add(new NavigationViewItemHeader { Content = T("Pinned Views") });
        foreach (var view in snapshot.SavedViews.Where(v => v.IsPinned)
            .OrderBy(v => v.Name, StringComparer.CurrentCultureIgnoreCase))
        {
            var item = new NavigationViewItem { Content = view.Name, Tag = view.Id, Icon = new SymbolIcon(Symbol.Pin) };
            item.ContextFlyout = Menu(
                (T("Rename"), () => RenameViewAsync(view)),
                (T("Update from Current Filters"), () => ChangeViewAsync(view.Id, v => v with { Search = search, Options = filters })),
                (T("Unpin from Sidebar"), () => ChangeViewAsync(view.Id, v => v with { IsPinned = false })),
                (T("Delete"), () => DeleteViewAsync(view)));
            Navigation.MenuItems.Add(item);
        }
        if (ready)
        {
            Navigation.MenuItems.Add(new NavigationViewItemHeader { Content = T("Collections") });
            Navigation.MenuItems.Add(new NavigationViewItem { Content = T("New Collection…"), Tag = "new-collection", Icon = new SymbolIcon(Symbol.Add) });
            foreach (var collection in snapshot.Collections.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase))
            {
                var item = new NavigationViewItem
                {
                    Content = collection.Name, Icon = new SymbolIcon(Symbol.Folder), Tag = new CollectionDestination(collection.Id),
                    ContextFlyout = Menu((T("Rename"), () => RenameCollectionAsync(collection)),
                        (T("Delete"), () => DeleteCollectionAsync(collection)))
                };
                Navigation.MenuItems.Add(item);
            }
        }
        Navigation.FooterMenuItems.Clear();
        Navigation.FooterMenuItems.Add(new NavigationViewItem { Content = T("Settings"), Tag = Page.Settings, Icon = new SymbolIcon(Symbol.Setting) });
        SelectSidebar();
    }

    private void Nav(Page page, string label, Symbol symbol)
    {
        var item = new NavigationViewItem { Content = T(label), Tag = page, Icon = new SymbolIcon(symbol) };
        AutomationProperties.SetAutomationId(item, $"Navigation.{page}");
        Navigation.MenuItems.Add(item);
    }

    private void SelectSidebar()
    {
        object selection = current == Page.SeriesProgress ? Page.Watchlist
            : current == Page.Watchlist && activeView is Guid viewId ? viewId
            : current == Page.Watchlist && sidebarCollection is Guid collectionId ? new CollectionDestination(collectionId) : current;
        Navigation.SelectedItem = Navigation.MenuItems.Concat(Navigation.FooterMenuItems).OfType<NavigationViewItem>()
            .FirstOrDefault(item => Equals(item.Tag, selection));
    }

    private async void Navigate(NavigationView sender, NavigationViewItemInvokedEventArgs args)
    {
        await RunAsync(async () =>
        {
            switch (args.InvokedItemContainer?.Tag)
            {
                case Guid id: RestoreView(id); break;
                case CollectionDestination collection: OpenCollection(collection.Id); break;
                case "history": await OpenAsync(Catalogue.Home + "account/history"); break;
                case "new-collection": await NewCollectionAsync(); SelectSidebar(); break;
                case Page.Browser when !openedBrowser: await OpenAsync(Catalogue.Home); break;
                case Page page:
                    if (page == Page.Watchlist && (activeView is not null || sidebarCollection is not null))
                        ResetFilters();
                    ShowPage(page);
                    break;
            }
        });
    }

    private void BuildMenus()
    {
        Root.KeyboardAccelerators.Clear();
        MainMenu.Items.Clear();
        var file = new MenuBarItem { Title = T("File") };
        Command(file, "Quick Open…", QuickOpenAsync, VirtualKey.K, VirtualKeyModifiers.Control);
        Command(file, "Open Tubi Link…", OpenLinkAsync, VirtualKey.L, VirtualKeyModifiers.Control);
        file.Items.Add(new MenuFlyoutSeparator());
        Command(file, "Back Up Library…", ExportAsync);
        Command(file, "Restore Library…", ImportAsync);
        Command(file, "Settings", () => ShowAsync(Page.Settings), (VirtualKey)188, VirtualKeyModifiers.Control);

        var browse = new MenuBarItem { Title = T("Browse") };
        Command(browse, "Discover", () => ShowAsync(Page.Discover), VirtualKey.Number1, VirtualKeyModifiers.Control);
        Command(browse, "Watchlist", () => ShowAsync(Page.Watchlist), VirtualKey.Number2, VirtualKeyModifiers.Control);
        Command(browse, "Favourites", () => ShowAsync(Page.Favourites), VirtualKey.Number3, VirtualKeyModifiers.Control);
        browse.Items.Add(new MenuFlyoutSeparator());
        Command(browse, "Home", () => OpenAsync(Catalogue.Home));
        Command(browse, "Films", () => OpenAsync(Catalogue.Home + "movies"));
        Command(browse, "TV Shows", () => OpenAsync(Catalogue.Home + "tv-shows"));
        Command(browse, "Search Tubi", SearchAsync, VirtualKey.F, VirtualKeyModifiers.Control);
        Command(browse, "Back", () => BrowserAction(browser.Back), VirtualKey.Left, VirtualKeyModifiers.Menu);
        Command(browse, "Forward", () => BrowserAction(browser.Forward), VirtualKey.Right, VirtualKeyModifiers.Menu);
        Command(browse, "Reload Tubi Page", ReloadBrowserAsync, VirtualKey.R, VirtualKeyModifiers.Control);
        Command(browse, "Open in Browser", OpenCurrentExternallyAsync);
        Command(browse, "Tubi Account", () => OpenAsync(Catalogue.Home + "account"));
        Command(browse, "Tubi List & History", () => OpenAsync(Catalogue.Home + "account/history"));

        var player = new MenuBarItem { Title = T("Playback") };
        Command(player, "Theatre Mode", () => TogglePresentationAsync(Presentation.Theatre), VirtualKey.T,
            VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Command(player, "Full Screen Video", () => TogglePresentationAsync(Presentation.FullScreen), VirtualKey.F11);
        Command(player, "Floating Player", () => TogglePresentationAsync(Presentation.Floating), VirtualKey.P,
            VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift);
        Command(player, "Picture in Picture", PictureInPictureAsync);
        Command(player, "Restore Window", RestoreAsync);
        Accelerator(VirtualKey.Escape, VirtualKeyModifiers.None, RestoreAsync, () => presentation != Presentation.Standard && activeDialog is null);
        Accelerator(VirtualKey.Z, VirtualKeyModifiers.Control, () => UndoContinueAsync(fromButton: false),
            () => current == Page.Continue && activeDialog is null && services.Playback.PendingUndo is not null);

        var help = new MenuBarItem { Title = T("Help") };
        Command(help, "Check for Updates…", CheckUpdatesAsync);
        Command(help, "About Tubi Desk", AboutAsync);
        foreach (var item in new[] { file, browse, player, help })
            MainMenu.Items.Add(item);

        BrowserCommands.PrimaryCommands.Clear();
        BrowserCommands.SecondaryCommands.Clear();
        BrowserCommands.PrimaryCommands.Add(AppButton("Back", Symbol.Back, () => BrowserAction(browser.Back)));
        BrowserCommands.PrimaryCommands.Add(AppButton("Forward", Symbol.Forward, () => BrowserAction(browser.Forward)));
        BrowserCommands.PrimaryCommands.Add(AppButton("Reload Tubi Page", Symbol.Refresh, ReloadBrowserAsync));
        BrowserCommands.PrimaryCommands.Add(AppButton("Search Tubi", Symbol.Find, SearchAsync));
        BrowserCommands.SecondaryCommands.Add(AppButton("Open in Browser", Symbol.OpenFile, OpenCurrentExternallyAsync));
        BrowserCommands.SecondaryCommands.Add(AppButton("Theatre Mode", Symbol.View, () => TogglePresentationAsync(Presentation.Theatre)));
        BrowserCommands.SecondaryCommands.Add(AppButton("Full Screen Video", Symbol.FullScreen, () => TogglePresentationAsync(Presentation.FullScreen)));
        BrowserCommands.SecondaryCommands.Add(AppButton("Floating Player", Symbol.Preview, () => TogglePresentationAsync(Presentation.Floating)));
        BrowserCommands.SecondaryCommands.Add(AppButton("Picture in Picture", Symbol.Play, PictureInPictureAsync));
        RestorePlayer.Content = T("Restore Window");
    }

    private void Command(MenuBarItem menu, string label, Func<Task> action, VirtualKey? key = null,
        VirtualKeyModifiers modifiers = VirtualKeyModifiers.None)
    {
        var item = new MenuFlyoutItem { Text = T(label) };
        item.Click += async (_, _) => await RunAsync(action);
        if (key is { } virtualKey)
        {
            Accelerator(virtualKey, modifiers, action, () => activeDialog is null);
            item.KeyboardAcceleratorTextOverride = ShortcutText(virtualKey, modifiers);
        }
        menu.Items.Add(item);
    }

    private static string ShortcutText(VirtualKey key, VirtualKeyModifiers modifiers)
    {
        string prefix = modifiers.HasFlag(VirtualKeyModifiers.Control) ? "Ctrl+" : "";
        if (modifiers.HasFlag(VirtualKeyModifiers.Menu)) prefix += "Alt+";
        if (modifiers.HasFlag(VirtualKeyModifiers.Shift)) prefix += "Shift+";
        return prefix + (key switch
        {
            VirtualKey.Number1 => "1", VirtualKey.Number2 => "2", VirtualKey.Number3 => "3", (VirtualKey)188 => ",",
            _ => key.ToString()
        });
    }

    private KeyboardAccelerator Accelerator(VirtualKey key, VirtualKeyModifiers modifiers, Func<Task> action, Func<bool> enabled)
    {
        var accelerator = new KeyboardAccelerator { Key = key, Modifiers = modifiers };
        accelerator.Invoked += async (_, args) =>
        {
            if (!enabled()) return;
            args.Handled = true;
            await RunAsync(action);
        };
        Root.KeyboardAccelerators.Add(accelerator);
        return accelerator;
    }

    private Task ShowAsync(Page page) { ShowPage(page); return Task.CompletedTask; }

    private int browserOpenIntent;

    private void ShowPage(Page page)
    {
        if (current == Page.SeriesProgress && page != Page.SeriesProgress)
            seriesProgressWork?.Cancel();
        if (current == Page.Continue && page != Page.Continue)
            CancelContinueWatchingLookup();
        if (current == Page.Browser && page != Page.Browser)
        {
            _ = RunAsync(RestoreAsync);
            _ = browser.SetVisibleAsync(false);
        }
        if (page != current)
        {
            Status.IsOpen = false;
            lastFocusedRow = null;
        }
        current = page;
        SelectSidebar();
        NativePage.Visibility = page == Page.Browser ? Visibility.Collapsed : Visibility.Visible;
        BrowserPage.Visibility = page == Page.Browser ? Visibility.Visible : Visibility.Collapsed;
        if (page == Page.Browser)
            _ = browser.SetVisibleAsync(true);
        else
            RenderPage();
        RestartRatings();
    }

    private void RenderPage()
    {
        libraryList = null;
        librarySummary = null;
        PageActions.Content = null;
        PageBody.Content = null;
        PageTitle.Text = T(current switch
        {
            Page.Watchlist => "Watchlist", Page.Favourites => "Favourites", Page.Queue => "Watch Next",
            Page.Continue => "Continue Watching", Page.Diary => "Viewing Diary", Page.Settings => "Settings",
            Page.SeriesProgress => "Series Progress", _ => "Discover"
        });
        switch (current)
        {
            case Page.Discover: RenderDiscover(); break;
            case Page.Watchlist:
            case Page.Favourites:
            case Page.Queue:
            case Page.Continue:
            case Page.Diary: RenderLibrary(); break;
            case Page.Settings: RenderSettings(); break;
            case Page.SeriesProgress: RenderSeriesProgress(); break;
        }
    }

    private async Task OpenAsync(string address, PlaybackPosition? resume = null, bool trailer = false)
    {
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri) || !Catalogue.IsTubi(uri))
        {
            Notify(T("Enter an HTTPS link from tubitv.com."), InfoBarSeverity.Warning);
            return;
        }
        if (current != Page.Browser)
            ShowPage(Page.Browser);
        int intent = ++browserOpenIntent;
        if (presentation != Presentation.Standard)
            await RestoreAsync();
        if (current != Page.Browser || intent != browserOpenIntent || closing.IsCancellationRequested)
            return;
        var session = browser;
        playerMessage = null;
        outsideAddress = null;
        UpdateBrowserStatus();
        try
        {
            await session.InitialiseAsync(settings.Autoplay);
            if (current != Page.Browser || intent != browserOpenIntent || browser != session || closing.IsCancellationRequested)
                return;
            await session.SetVisibleAsync(true);
            if (current != Page.Browser || intent != browserOpenIntent || browser != session || closing.IsCancellationRequested)
                return;
            session.Open(address, resume, trailer);
            openedBrowser = true;
            tick.Start();
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or FileNotFoundException)
        {
            playerMessage = "RuntimeRequired";
            outsideAddress = "https://developer.microsoft.com/microsoft-edge/webview2/";
            UpdateBrowserStatus();
        }
    }

    private async Task ReloadBrowserAsync()
    {
        if (!browser.NeedsNewControl)
        {
            await BrowserAction(browser.Reload);
            return;
        }

        string address = browser.RetryAddress;
        var resume = browser.RetryPosition;
        browser.Close();
        openedBrowser = false;
        browser = CreateBrowser();
        await OpenAsync(address, resume);
    }

    private Task BrowserAction(Action action)
    {
        if (openedBrowser)
        {
            ShowPage(Page.Browser);
            playerMessage = null;
            outsideAddress = null;
            action();
            UpdateBrowserStatus();
        }
        return Task.CompletedTask;
    }

    private void BrowserChanged()
    {
        if (BrowserCommands.PrimaryCommands[0] is AppBarButton back) back.IsEnabled = browser.CanBack;
        if (BrowserCommands.PrimaryCommands[1] is AppBarButton forward) forward.IsEnabled = browser.CanForward;
        var page = browser.Page;
        if (page?.Url != currentTitle?.Url)
        {
            if (!browser.IsLoading && page is not null)
            {
                playerMessage = null;
                outsideAddress = null;
            }
            currentTitle = page;
            details = null;
            publicDetails = null;
            playedThisVisit = false;
            attemptedPublicDetails = false;
            metadataKey = null;
            detailState = null;
            nextDetails = DateTimeOffset.MinValue;
            ShowTitleCommands();
            if (page is null && presentation != Presentation.Standard && !fromSiteFullscreen)
                _ = RunAsync(RestoreAsync);
        }
        UpdateBrowserStatus();
        if (!browser.IsLoading && page is not null)
            _ = ReadBrowserAsync();
    }

    private async Task ReadBrowserAsync()
    {
        if (current != Page.Browser || readingBrowser || closing.IsCancellationRequested)
            return;
        var page = browser.Page;
        if (page is null && presentation != Presentation.Theatre)
            return;
        readingBrowser = true;
        try
        {
            if (presentation == Presentation.Theatre && !changingPresentation)
            {
                var presentationSession = browser;
                var address = presentationSession.Address;
                if (await presentationSession.TheatreStageTimedOutAsync() && ReferenceEquals(browser, presentationSession)
                    && presentationSession.Address == address && current == Page.Browser
                    && presentation == Presentation.Theatre && !changingPresentation)
                    await RestoreAsync();
            }
            if (page is null)
                return;
            if (await browser.CheckTrailerAvailabilityAsync(page))
                UpdateBrowserStatus();
            if (DateTimeOffset.UtcNow >= nextDetails)
            {
                var fresh = await browser.DetailsAsync(page);
                if (browser.Page?.Url != page.Url)
                    return;
                if (!attemptedPublicDetails && (fresh is null || fresh.Year is null
                    || (page.Kind == TitleKind.Film && (fresh.IsFeature is null || fresh.Runtime is null))
                    || (page.Kind == TitleKind.Episode
                        ? fresh.PlaybackDuration(page.Kind) is null || fresh.Episode?.SeriesId is null
                        : fresh.Trailer is null)))
                {
                    attemptedPublicDetails = true;
                    _ = FillPublicDetailsAsync(browser, page);
                }
                nextDetails = DateTimeOffset.UtcNow.AddSeconds(fresh?.PlaybackDuration(page.Kind) is not null ? 30 : 5);
                if (fresh is not null)
                {
                    details = fresh.FillMissing(publicDetails);
                    await ApplyMetadataAsync(page, details);
                }
            }
            var session = browser;
            var observation = services.Playback.ObservePlayback(page.Id);
            if (details is { } metadata && await session.SampleAsync(page, metadata) is { } sample
                && ReferenceEquals(browser, session) && current == Page.Browser && session.Page?.Url == page.Url)
            {
                if (!sample.Paused) playedThisVisit = true;
                if (sample.Ended)
                {
                    if (page.Kind == TitleKind.Episode)
                    {
                        if (playedThisVisit)
                            await services.Playback.CompleteAsync(sample.Position, closing.Token, observation);
                        playedThisVisit = false;
                    }
                    else
                        await services.Playback.ClearAsync(page.Id, closing.Token, observation);
                }
                else if (playedThisVisit && !sample.Resumed)
                    await services.Playback.RecordAsync(sample.Position, sample.Paused, closing.Token, observation);
            }
        }
        catch (OperationCanceledException) when (closing.IsCancellationRequested) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        {
            playerMessage = "ProgressWriteFailed";
            UpdateBrowserStatus();
        }
        finally { readingBrowser = false; }
    }

    private async Task FillPublicDetailsAsync(WebSession session, TitlePage page)
    {
        try
        {
            var fresh = await services.PublicTitles.LoadAsync(page, closing.Token);
            if (fresh is null || !ReferenceEquals(browser, session) || session.Page?.Url != page.Url
                || currentTitle?.Url != page.Url || current != Page.Browser)
                return;
            publicDetails = fresh;
            details = details?.FillMissing(fresh) ?? fresh;
            await ApplyMetadataAsync(page, details);
        }
        catch (Exception ex) when (ex is HttpRequestException or IOException or JsonException or
                                      UnauthorizedAccessException or OperationCanceledException) { }
    }

    private async Task ApplyMetadataAsync(TitlePage page, TitleDetails fresh)
    {
        if (fresh.Episode is { SeriesId: not null } episode)
            await services.Playback.EnrichEpisodeAsync(page.Id, episode, closing.Token);
        if (fresh.Artwork is { } image && artwork.GetValueOrDefault(page.Id) != image && artwork.Count < 4_000)
        {
            artwork[page.Id] = image;
            await AtomicFile.WriteAsync(services.ArtworkPath, JsonSerializer.SerializeToUtf8Bytes(artwork), closing.Token);
        }
        if (browser.Page?.Url != page.Url) return;
        string key = $"{page.Id}/{fresh.Year}/{fresh.ImdbId}/{fresh.Runtime}";
        if (key != metadataKey && ready)
        {
            await services.Library.UpdateMetadataAsync(page, fresh.Year, fresh.ImdbId, page.Kind == TitleKind.Film ? fresh.Runtime : null);
            if (browser.Page?.Url != page.Url) return;
            metadataKey = key;
        }
        if (detailState != fresh.ToString())
        {
            detailState = fresh.ToString();
            ShowTitleCommands();
            RestartRatings();
        }
    }

    private void ShowTitleCommands()
    {
        var page = browser.Page;
        TitleCommands.PrimaryCommands.Clear();
        TitleCommands.SecondaryCommands.Clear();
        TitleCommands.Visibility = page is not null && presentation == Presentation.Standard
            ? Visibility.Visible : Visibility.Collapsed;
        if (page is null)
            return;
        var data = details;
        var library = services.Library.Snapshot;
        var saved = library.Titles.Any(t => t.Id == page.Id);
        var queued = library.Queue.Contains(page.Id);
        if (ready)
        {
            var save = AppButton(saved ? "In Local Watchlist" : "Add to Local Watchlist", Symbol.Add,
                () => SaveTitleAsync(page, data, false));
            save.IsEnabled = !saved;
            TitleCommands.PrimaryCommands.Add(save);
            var queue = AppButton(queued ? "In Watch Next" : saved ? "Add to Watch Next" : "Save and Add to Watch Next",
                Symbol.List, () => SaveTitleAsync(page, data, true));
            queue.IsEnabled = !queued;
            TitleCommands.PrimaryCommands.Add(queue);
        }
        if (data?.Trailer is { } trailer)
            TitleCommands.PrimaryCommands.Add(AppButton("Trailer", Symbol.Play, () => OpenAsync(trailer, trailer: true)));
        if (data?.Year is int year)
            TitleCommands.SecondaryCommands.Add(ValueButton(year.ToString(CultureInfo.CurrentCulture)));
        if (page.Kind == TitleKind.Film && data?.Runtime is int runtime)
            TitleCommands.SecondaryCommands.Add(ValueButton(TimeText(runtime)));
        AddRatingCommands(page.Id, TitleCommands.SecondaryCommands);
    }

    private void AddRatingCommands(string id, System.Collections.Generic.IList<ICommandBarElement> commands)
    {
        var values = scores.GetValueOrDefault(id);
        if (values.Imdb is double imdb && imdbIds.TryGetValue(id, out var identifier))
            commands.Add(AppButton(string.Format(CultureInfo.CurrentCulture, "IMDb {0:0.0}", imdb), Symbol.Link,
                () => LaunchAsync($"https://www.imdb.com/title/{identifier}/"), localise: false));
        if (tmdbLinks.TryGetValue(id, out var tmdb))
            commands.Add(AppButton(string.Format(CultureInfo.CurrentCulture, "TMDB {0:0.0}", tmdb.Value), Symbol.Link,
                () => LaunchAsync(tmdb.Url), localise: false));
    }

    private async Task SaveTitleAsync(TitlePage page, TitleDetails? metadata, bool enqueue)
    {
        if (!ready)
            return;
        await services.Library.SaveAsync(page, metadata?.Name, metadata?.Year, metadata?.ImdbId,
            page.Kind == TitleKind.Film ? metadata?.Runtime : null, enqueue);
        if (current == Page.Browser)
            ShowTitleCommands();
        else
            RefreshRows();
        RestartRatings();
    }

    private void UpdateBrowserStatus()
    {
        string? message = playerMessage ?? (browser.TrailerUnavailable ? "TrailerUnavailable" : null);
        BrowserStatus.Severity = message is null ? InfoBarSeverity.Informational : InfoBarSeverity.Warning;
        BrowserStatus.Message = T(message switch
        {
            "PlayerStopped" => "The web player stopped responding. Reload the page to continue.",
            "PageFailed" => "Could not load this page on Tubi.",
            "TrailerUnavailable" => "This trailer is currently unavailable on Tubi.",
            "ExternalPage" => "This link opens in your browser.",
            "ExternalRedirect" => "This Tubi page redirected outside the web player.",
            "ResumeFailed" => browser.FailedResume?.Page?.Kind == TitleKind.Episode
                ? "Retry to open this episode on Tubi and resume from your saved position."
                : "Retry to open this film on Tubi and resume from your saved position.",
            "RuntimeRequired" => "The Microsoft Edge WebView2 Evergreen Runtime is required.",
            "ProgressWriteFailed" => "Could not save playback progress.",
            "PresentationUnavailable" => "Open a Tubi video to use this playback mode.",
            "PiPUnavailable" => "Use the Picture in Picture control in Tubi’s player when available, or choose Floating Player.",
            _ => "Loading Tubi…"
        });
        BrowserStatus.ActionButton = outsideAddress is { } address ? Button("Open in Browser", () => LaunchAsync(address))
            : browser.FailedResume is not null ? Button("Retry Resume", ReloadBrowserAsync)
            : playerMessage is "PlayerStopped" or "PageFailed" ? Button("Reload Tubi Page", ReloadBrowserAsync) : null;
        BrowserStatus.IsOpen = message is not null || browser.IsLoading;
    }
}
