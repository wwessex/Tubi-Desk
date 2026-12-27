using System.Globalization;
using System.Text.Json;
using System.Net;
using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TubiDesk.Core;
using TubiDesk.Infrastructure;
using global::Windows.Graphics;

namespace TubiDesk.Windows;

public sealed partial class MainWindow
{
    private static readonly string[] Languages = ["en-GB", "en-US", "en-CA", "fr", "es"];
    private readonly CultureInfo systemUiCulture = CultureInfo.CurrentUICulture;
    private readonly CultureInfo systemFormatCulture = CultureInfo.CurrentCulture;
    private bool changingPresentation;

    private void RenderSettings()
    {
        var list = new StackPanel { Spacing = 12, MaxWidth = 720, HorizontalAlignment = HorizontalAlignment.Stretch };
        list.Children.Add(Heading("Playback"));
        var autoplay = new ToggleSwitch { Header = T("Autoplay"), IsOn = settings.Autoplay };
        autoplay.Toggled += async (_, _) => await RunAsync(async () =>
        {
            settings = settings with { Autoplay = autoplay.IsOn };
            await SavePreferencesAsync();
            await browser.ConfigureAutoplayAsync(settings.Autoplay, openedBrowser);
        });
        list.Children.Add(autoplay);

        list.Children.Add(Heading("Appearance"));
        list.Children.Add(Choose("App Theme", new[]
        {
            (T("System"), Appearance.System), (T("Light"), Appearance.Light), (T("Dark"), Appearance.Dark)
        }, settings.Appearance, appearance => _ = RunAsync(async () =>
        {
            settings = settings with { Appearance = appearance };
            ApplyAppearance();
            await SavePreferencesAsync();
        })));
        var languageOptions = new List<(string, string?)> { (T("System Language"), null),
            ("English (United Kingdom)", "en-GB"), ("English (United States)", "en-US"),
            ("English (Canada)", "en-CA"), ("Français", "fr"), ("Español", "es") };
        list.Children.Add(Choose("App Language", languageOptions, settings.Language, language => _ = RunAsync(async () =>
        {
            settings = settings with { Language = language };
            SetLanguage(language);
            await SavePreferencesAsync();
            categoriesLoadedAt = DateTimeOffset.MinValue;
            BuildMenus();
            BuildNavigation();
            RenderPage();
        })));

        list.Children.Add(Heading("Ratings"));
        var autoImdb = new ToggleSwitch { Header = T("Automatically Update IMDb Ratings"), IsOn = settings.AutomaticallyRefreshImdb };
        autoImdb.Toggled += async (_, _) => await RunAsync(async () =>
        {
            settings = settings with { AutomaticallyRefreshImdb = autoImdb.IsOn };
            await SavePreferencesAsync();
            if (autoImdb.IsOn) await RefreshImdbAsync(false);
        });
        list.Children.Add(autoImdb);
        if (services.Imdb.LastUpdated is { } date)
            list.Children.Add(Text(F("IMDb dataset updated {0:g}", date.ToLocalTime())));
        else
            list.Children.Add(Text(T("No IMDb ratings dataset is stored yet.")));
        list.Children.Add(Text(T("IMDb ratings use IMDb’s non-commercial dataset.")));
        var refresh = Button("Refresh IMDb Ratings", async () =>
        {
            await RefreshImdbAsync(true);
            if (current == Page.Settings) RenderSettings();
        });
        list.Children.Add(Toolbar(refresh, Button("IMDb Dataset Terms", () => LaunchAsync("https://developer.imdb.com/non-commercial-datasets/"))));

        list.Children.Add(Heading("TMDB"));
        var logo = Artwork("tmdb-logo.png");
        logo.Width = 112;
        logo.Height = 29;
        logo.HorizontalAlignment = HorizontalAlignment.Left;
        logo.Stretch = Microsoft.UI.Xaml.Media.Stretch.Uniform;
        list.Children.Add(logo);
        list.Children.Add(Text(T("This product uses the TMDB API but is not endorsed or certified by TMDB.")));
        list.Children.Add(Text(T(services.Tmdb is null ? "TMDB is disconnected." : "TMDB is connected.")));
        list.Children.Add(services.Tmdb is null ? Button("Connect TMDB…", ConnectTmdbAsync) : Button("Disconnect TMDB", async () =>
        {
            if (credentialBusy) return;
            services.Disconnect();
            ResetRatings();
            RenderSettings();
            await Task.CompletedTask;
        }));
        list.Children.Add(Heading("Updates"));
        list.Children.Add(Text(T("Check GitHub for stable Windows releases for this device.")));
        list.Children.Add(Toolbar(Button("Check for Updates…", CheckUpdatesAsync), Button("About Tubi Desk", AboutAsync)));
        PageBody.Content = new ScrollViewer { Content = list };
    }

    private void ApplyAppearance() => Root.RequestedTheme = settings.Appearance switch
    {
        Appearance.Light => ElementTheme.Light, Appearance.Dark => ElementTheme.Dark, _ => ElementTheme.Default
    };

    private async Task ConnectTmdbAsync()
    {
        if (credentialBusy) return;
        var box = new PasswordBox { Header = T("TMDB API Read Access Token"), MaxLength = 4096 };
        if (await DialogueAsync(T("Connect TMDB…"), box, T("Connect")) != ContentDialogResult.Primary)
            return;
        credentialBusy = true;
        try
        {
            await services.ConnectAsync(box.Password, closing.Token);
            ResetRatings();
            if (current == Page.Settings) RenderSettings();
        }
        catch (ArgumentException) { Notify(T("Enter a TMDB API read access token."), InfoBarSeverity.Warning); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden)
        { Notify(T("TMDB rejected this token. Check the API read access token in your TMDB account."), InfoBarSeverity.Error); }
        catch (HttpRequestException) { Notify(T("TMDB could not be reached. Try again later."), InfoBarSeverity.Error); }
        finally { box.Password = ""; credentialBusy = false; }
    }

    private bool refreshingImdb;
    private async Task RefreshImdbAsync(bool force)
    {
        if (refreshingImdb) return;
        refreshingImdb = true;
        if (force) Notify(T("Downloading IMDb ratings…"), InfoBarSeverity.Informational);
        try
        {
            try { await Task.Run(() => services.Imdb.LoadAsync(closing.Token), closing.Token); }
            catch (InvalidDataException) when (force || settings.AutomaticallyRefreshImdb) { }
            if (force || settings.AutomaticallyRefreshImdb)
                await Task.Run(() => services.Imdb.RefreshAsync(force, closing.Token), closing.Token);
            ResetRatings();
            if (force) Notify(T("IMDb ratings updated."), InfoBarSeverity.Success);
        }
        catch (Exception ex) when (ex is InvalidDataException or IOException or HttpRequestException or UnauthorizedAccessException or OperationCanceledException)
        {
            if (!closing.IsCancellationRequested && (force || current == Page.Settings))
                Notify(T("IMDb ratings could not be downloaded. Try again later."), InfoBarSeverity.Warning);
        }
        finally { refreshingImdb = false; }
    }

    private void ResetRatings()
    {
        ratingCache.Clear();
        scores.Clear();
        imdbIds.Clear();
        tmdbLinks.Clear();
        RestartRatings();
    }

    private void RestartRatings(TimeSpan delay = default)
    {
        if (closing.IsCancellationRequested) return;
        ratingWork?.Cancel();
        ratingWork = CancellationTokenSource.CreateLinkedTokenSource(closing.Token);
        long revision = ++ratingRevision;
        _ = UpdateRatingsAsync(revision, ratingWork, delay);
    }

    private async Task UpdateRatingsAsync(long revision, CancellationTokenSource source, TimeSpan delay)
    {
        var cancellation = source.Token;
        try
        {
            if (delay > TimeSpan.Zero)
                await Task.Delay(delay, cancellation);

            var snapshot = services.Library.Snapshot;
            var lookup = new List<(string Id, RatingTitle Title)>();
            if (current == Page.Browser && browser.Page is { } page && details is { } title)
                lookup.Add((page.Id, new(page.Kind, title.ImdbId, title.Name, title.Year)));
            else if (current is Page.Watchlist or Page.Favourites or Page.Queue)
            {
                var matching = current == Page.Queue ? snapshot.Titles.Where(title => snapshot.Queue.Contains(title.Id))
                    : LibraryQueries.Watchlist(snapshot, filters with { MinimumImdbScore = null }, search, scores,
                        favourites: current == Page.Favourites).Titles;
                lookup.AddRange(matching.Select(title => (title.Id, new RatingTitle(title.Kind, title.ImdbId, title.BaseName, title.ReleaseYear))));
            }
            var tmdb = services.Tmdb;
            bool changed = false;
            int count = 0;
            foreach (var (id, key) in lookup)
            {
                cancellation.ThrowIfCancellationRequested();
                if (!ratingCache.TryGetValue(key, out var cached) || cached.Expires <= DateTimeOffset.UtcNow)
                {
                    TmdbMatch? remote = tmdb is null ? null : await tmdb.MatchAsync(key, cancellation);
                    string? imdbId = key.ImdbId ?? remote?.ImdbId;
                    cancellation.ThrowIfCancellationRequested();
                    var expiry = DateTimeOffset.UtcNow.AddMinutes(tmdb is not null && remote is null ? 1 : 60);
                    cached = (new(services.Imdb.Score(imdbId), remote?.Score?.Value), imdbId, remote?.Score, expiry);
                    if (cached.Scores.Imdb is not null || cached.Tmdb is not null)
                    {
                        if (ratingCache.Count >= 10_000) ratingCache.Clear();
                        ratingCache[key] = cached;
                    }
                }
                if (revision != ratingRevision) return;
                double? oldImdb = scores.GetValueOrDefault(id).Imdb;
                double? oldTmdb = scores.GetValueOrDefault(id).Tmdb;
                if (cached.ImdbId is not null) imdbIds[id] = cached.ImdbId;
                if (cached.Tmdb is not null) tmdbLinks[id] = cached.Tmdb;
                scores[id] = cached.Scores;
                changed |= oldImdb != cached.Scores.Imdb || oldTmdb != cached.Scores.Tmdb;
                if (++count % 24 == 0)
                {
                    if (changed) { RefreshRows(); changed = false; }
                    await Task.Yield();
                }
            }
            if (changed && revision == ratingRevision)
            {
                if (current == Page.Browser) ShowTitleCommands(); else RefreshRows();
            }
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception ex) when (ex is HttpRequestException or IOException or JsonException or OperationCanceledException) { }
        finally
        {
            if (ReferenceEquals(ratingWork, source)) ratingWork = null;
            source.Dispose();
        }
    }

    private async Task CheckUpdatesAsync()
    {
        Version version = typeof(App).Assembly.GetName().Version ?? new(1, 17, 1);
        string architecture = RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";
        try
        {
            var release = await services.Updates.CheckAsync(version, architecture, closing.Token);
            if (release is null)
            {
                _ = await DialogueAsync(T("Check for Updates…"), Text(T("There is no newer stable Windows package for this device.")));
                return;
            }
            if (await DialogueAsync(T("Update Available"), Text(F("Tubi Desk {0} is available on GitHub.", release.Version)),
                T("View on GitHub")) == ContentDialogResult.Primary)
                await LaunchAsync(release.Page);
        }
        catch (Exception ex) when (ex is not UpdateRateLimitException &&
            (ex is IOException or HttpRequestException or JsonException or InvalidOperationException))
        {
            if (await DialogueAsync(T("Could Not Check for Updates"), Text(T("Try again in a moment, or check the GitHub releases page.")),
                T("View on GitHub")) == ContentDialogResult.Primary)
                await LaunchAsync(GitHubUpdates.Releases);
        }
    }

    private async Task SavePreferencesAsync()
    {
        await preferenceWrites.WaitAsync(closing.Token);
        try { await services.Settings.SaveAsync(settings, closing.Token); }
        finally { preferenceWrites.Release(); }
    }

    private void BoundsChanged(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (current == Page.Browser && !settingWindowBounds && AppWindow.Presenter is OverlappedPresenter window
            && (args.DidSizeChange || args.DidPresenterChange))
            _ = browser.SetVisibleAsync(window.State != OverlappedPresenterState.Minimized);
        if (settingWindowBounds || presentation != Presentation.Standard || closing.IsCancellationRequested
            || (!args.DidPositionChange && !args.DidSizeChange && !args.DidPresenterChange)
            || AppWindow.Presenter is not OverlappedPresenter presenter || presenter.State == OverlappedPresenterState.Minimized)
            return;
        if (presenter.State != OverlappedPresenterState.Maximized)
            normalBounds = new(sender.Position.X, sender.Position.Y, sender.Size.Width, sender.Size.Height);
        if (normalBounds is { } bounds)
        {
            settings = settings with { Bounds = new(bounds.X, bounds.Y, bounds.Width, bounds.Height,
                presenter.State == OverlappedPresenterState.Maximized) };
            saveBounds.Stop();
            saveBounds.Start();
        }
    }

    private void RestoreBounds()
    {
        settingWindowBounds = true;
        try
        {
            if (AppWindow.Presenter is not OverlappedPresenter presenter) return;
            if (settings.Bounds is { Width: >= 320, Height: >= 240 } saved)
            {
                var candidate = new RectInt32(saved.X, saved.Y, saved.Width, saved.Height);
                var display = DisplayArea.GetFromRect(candidate, DisplayAreaFallback.Nearest);
                var work = display.WorkArea;
                int width = Math.Min(work.Width, candidate.Width), height = Math.Min(work.Height, candidate.Height);
                int x = Math.Clamp(candidate.X, work.X, work.X + work.Width - width);
                int y = Math.Clamp(candidate.Y, work.Y, work.Y + work.Height - height);
                normalBounds = new(x, y, width, height);
                AppWindow.MoveAndResize(normalBounds.Value);
                if (saved.Maximised) presenter.Maximize();
            }
            else AppWindow.Resize(new(1160, 780));
        }
        finally { settingWindowBounds = false; }
    }

    private void HandleSiteFullscreen(bool value)
    {
        fromSiteFullscreen = value;
        if (value && current == Page.Browser && presentation != Presentation.FullScreen)
        {
            beforeFullscreen = presentation;
            ApplyPresenter(Presentation.FullScreen);
        }
        else if (!value && presentation == Presentation.FullScreen)
            ApplyPresenter(beforeFullscreen);
    }

    private async Task TogglePresentationAsync(Presentation target)
    {
        if (current != Page.Browser || !openedBrowser || changingPresentation)
            return;
        if (presentation == target)
        {
            await RestoreAsync();
            return;
        }
        changingPresentation = true;
        try
        {
            if (fromSiteFullscreen)
            {
                await browser.ExitDocumentFullscreenAsync();
                fromSiteFullscreen = false;
            }
            if (!await browser.PresentAsync(target.ToString().ToLowerInvariant()))
            {
                playerMessage = "PresentationUnavailable";
                UpdateBrowserStatus();
                return;
            }
            beforeFullscreen = presentation is Presentation.Theatre ? Presentation.Theatre : Presentation.Standard;
            try { ApplyPresenter(target); }
            catch (COMException)
            {
                _ = await browser.PresentAsync("browsing");
                ApplyPresenter(Presentation.Standard);
                playerMessage = "PresentationUnavailable";
                UpdateBrowserStatus();
            }
        }
        finally { changingPresentation = false; }
    }

    private async Task PictureInPictureAsync()
    {
        if (current != Page.Browser || !await browser.PictureInPictureAsync())
        {
            if (current == Page.Browser) { playerMessage = "PiPUnavailable"; UpdateBrowserStatus(); }
            else Notify(T("Open a Tubi video to use this playback mode."), InfoBarSeverity.Informational);
        }
    }

    private async Task RestoreAsync()
    {
        if (presentation == Presentation.Standard || changingPresentation)
            return;
        changingPresentation = true;
        try
        {
            if (fromSiteFullscreen)
            {
                fromSiteFullscreen = false;
                await browser.ExitDocumentFullscreenAsync();
            }
            _ = await browser.PresentAsync("browsing");
            ApplyPresenter(Presentation.Standard);
        }
        finally { changingPresentation = false; }
    }

    private async void RestorePresentation(object sender, RoutedEventArgs args) => await RunAsync(RestoreAsync);

    private void ApplyPresenter(Presentation target)
    {
        settingWindowBounds = true;
        try
        {
            if (presentation == Presentation.Standard && AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored })
                normalBounds = new(AppWindow.Position.X, AppWindow.Position.Y, AppWindow.Size.Width, AppWindow.Size.Height);
            switch (target)
            {
                case Presentation.Floating: AppWindow.SetPresenter(CompactOverlayPresenter.Create()); break;
                case Presentation.FullScreen: AppWindow.SetPresenter(FullScreenPresenter.Create()); break;
                default:
                    if (AppWindow.Presenter is not OverlappedPresenter)
                    {
                        AppWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
                        if (normalBounds is { } bounds) AppWindow.MoveAndResize(bounds);
                        if (settings.Bounds?.Maximised == true && AppWindow.Presenter is OverlappedPresenter overlapped)
                            overlapped.Maximize();
                    }
                    break;
            }
            presentation = target;
            bool standard = target == Presentation.Standard;
            MainMenu.Visibility = standard ? Visibility.Visible : Visibility.Collapsed;
            Navigation.IsPaneVisible = standard;
            BrowserCommands.Visibility = standard ? Visibility.Visible : Visibility.Collapsed;
            TitleCommands.Visibility = standard && currentTitle is not null ? Visibility.Visible : Visibility.Collapsed;
            // Keep Restore Window clear of the player's controls, including the caption dialog's close button.
            Grid.SetRow(RestorePlayer, target == Presentation.Theatre ? 0 : 3);
            RestorePlayer.Visibility = standard ? Visibility.Collapsed : Visibility.Visible;
            if (!standard) BrowserStatus.IsOpen = false;
        }
        finally { settingWindowBounds = false; }
    }
}
