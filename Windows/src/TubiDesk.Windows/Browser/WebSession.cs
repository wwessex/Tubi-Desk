using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using TubiDesk.Core;

namespace TubiDesk.Windows;

internal sealed class WebSession(ContentControl host, string profile)
{
    private readonly Lazy<string> nonce = new(static () => Convert.ToHexString(RandomNumberGenerator.GetBytes(24)));
    private readonly Lazy<string> metadataScript = new(static () => Script("Metadata.js"));
    private readonly Lazy<string> playbackScript = new(static () => Script("Playback.js"));
    private readonly Lazy<string> trailerAvailabilityScript = new(static () => Script("TrailerAvailability.js"));
    private readonly Lazy<string> presentationScript = new(static () => Script("Presentation.js"));
    private WebView2? view;
    private string? autoplayScriptId;
    private Task? initialising;
    private CoreWebView2? core;
    private bool autoplay;
    private bool loading;
    private bool visible;
    private bool closed;
    private ulong navigation;
    private int revision;
    private string? trailerId;
    private string? permittedTrailer;
    private PlaybackPosition? pendingResume;
    private PlaybackPosition? failedResume;
    private string? retryId;
    private string requested = Catalogue.Home;

    public string? Address => core?.Source;
    public TitlePage? Page => !loading ? Catalogue.ParseTitle(Address) : null;
    public PlaybackPosition? FailedResume => failedResume;
    public bool IsLoading => loading;
    public bool NeedsNewControl { get; private set; }
    public bool TrailerUnavailable { get; private set; }
    public PlaybackPosition? RetryPosition => pendingResume ?? failedResume;
    public string RetryAddress => RetryPosition?.Url ?? (Catalogue.IsTubi(Parse(Address)) ? Address! : requested);
    public bool CanBack => core?.CanGoBack == true;
    public bool CanForward => core?.CanGoForward == true;
    public event Action? Changed;
    public event Action<string, string?>? Failed;
    public event Action<bool>? PlayerFullscreen;
    public event Func<TitlePage, Task>? AddedToMyList;

    public Task InitialiseAsync(bool autoplayEnabled) => core is not null ? Task.CompletedTask
        : initialising ??= InitialiseCoreAsync(autoplayEnabled);

    private async Task InitialiseCoreAsync(bool autoplayEnabled)
    {
        try
        {
            var environment = await CoreWebView2Environment.CreateWithOptionsAsync("", profile, new CoreWebView2EnvironmentOptions());
            if (closed)
                return;
            if (view is null)
            {
                view = new WebView2();
                AutomationProperties.SetName(view, "Tubi");
                host.Content = view;
            }
            await view.EnsureCoreWebView2Async(environment);
            if (closed)
                return;
            core = view.CoreWebView2;
            var settings = core.Settings;
            settings.AreHostObjectsAllowed = false;
            settings.AreDevToolsEnabled = false;
            settings.AreDefaultScriptDialogsEnabled = false;
            settings.AreDefaultContextMenusEnabled = false;
            settings.AreBrowserAcceleratorKeysEnabled = false;
            settings.IsStatusBarEnabled = false;
            core.NavigationStarting += NavigationStarting;
            core.NavigationCompleted += NavigationCompleted;
            core.FrameNavigationStarting += (_, args) =>
            {
                var frame = Parse(args.Uri);
                if (!Catalogue.IsHttps(frame) && frame?.Scheme is not ("about" or "blob" or "data"))
                    args.Cancel = true;
            };
            core.SourceChanged += SourceChanged;
            core.HistoryChanged += (_, _) => Changed?.Invoke();
            core.NewWindowRequested += NewWindow;
            core.PermissionRequested += (_, args) =>
            {
                args.SavesInProfile = false;
                args.State = CoreWebView2PermissionState.Deny;
            };
            core.DownloadStarting += (_, args) => args.Cancel = true;
            core.LaunchingExternalUriScheme += (_, args) => args.Cancel = true;
            core.WebMessageReceived += WebMessage;
            core.ProcessFailed += (_, args) =>
            {
                NeedsNewControl |= args.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited;
                revision++;
                loading = false;
                Failed?.Invoke("PlayerStopped", null);
                Changed?.Invoke();
            };
            core.ContainsFullScreenElementChanged += (_, _) => PlayerFullscreen?.Invoke(core.ContainsFullScreenElement);
            await core.AddScriptToExecuteOnDocumentCreatedAsync(Script("MyList.js").Replace("TOKEN", JsonSerializer.Serialize(nonce.Value),
                StringComparison.Ordinal));
            await ConfigureAutoplayAsync(autoplayEnabled, false);
        }
        catch
        {
            core = null;
            throw;
        }
        finally { initialising = null; }
    }

    public async Task ConfigureAutoplayAsync(bool enabled, bool reload)
    {
        autoplay = enabled;
        if (core is null)
            return;
        string script = $"if (window === window.top) window.__tubiDeskAutoplay = {enabled.ToString().ToLowerInvariant()};\n"
            + Script("Autoplay.js");
        string id = await core.AddScriptToExecuteOnDocumentCreatedAsync(script);
        if (autoplayScriptId is not null)
            core.RemoveScriptToExecuteOnDocumentCreated(autoplayScriptId);
        autoplayScriptId = id;
        if (reload && Catalogue.CanEmbed(Parse(Address)))
            core.Reload();
    }

    public void Open(string address, PlaybackPosition? resume = null, bool isTrailer = false)
    {
        if (!Catalogue.IsTubi(Parse(address)) || core is null)
            return;
        requested = address;
        pendingResume = resume;
        retryId = resume is not null && autoplay ? Guid.NewGuid().ToString("N") : null;
        failedResume = null;
        permittedTrailer = isTrailer ? Catalogue.ParseTitle(address)?.Id : null;
        trailerId = permittedTrailer;
        TrailerUnavailable = false;
        core.Navigate(address);
    }

    public void Back()
    {
        if (CanBack)
        {
            pendingResume = null;
            failedResume = null;
            core!.GoBack();
        }
    }

    public void Forward()
    {
        if (CanForward)
        {
            pendingResume = null;
            failedResume = null;
            core!.GoForward();
        }
    }

    public void Reload()
    {
        if (failedResume is { } resume)
            Open(resume.Url, resume);
        else if (Catalogue.IsTubi(Parse(Address)) && !Catalogue.IsErrorPage(Address))
            core?.Reload();
        else
            Open(requested);
    }

    public async Task SetVisibleAsync(bool value)
    {
        visible = value;
        await ApplyVisibilityAsync();
    }

    private async Task ApplyVisibilityAsync()
    {
        if (!CanRead())
            return;
        _ = await EvaluateAsync(visible
            ? "window.__tubiDeskSuspended = false;"
            : "window.__tubiDeskSuspended = true; document.querySelectorAll('video,audio').forEach(node => node.pause());");
    }

    public async Task<TitleDetails?> DetailsAsync(TitlePage page)
    {
        int start = revision;
        var argument = new { id = page.Id.Split('/')[1], kind = page.Kind.ToString().ToLowerInvariant() };
        var result = await EvaluateAsync(Invoke(metadataScript.Value, argument));
        return start == revision && Page?.Url == page.Url && result is { } document ? TitleDetails.Read(document, page) : null;
    }

    public async Task<bool> CheckTrailerAvailabilityAsync(TitlePage page)
    {
        if (!visible || TrailerUnavailable || page.Id != trailerId)
            return false;
        var result = await EvaluateAsync(Invoke(trailerAvailabilityScript.Value, page.Id.Split('/')[1]));
        if (result?.ValueKind != JsonValueKind.True || !visible || page.Id != trailerId || Page?.Url != page.Url)
            return false;
        TrailerUnavailable = true;
        return true;
    }

    public async Task<(PlaybackPosition Position, bool Ended, bool Paused, bool Resumed)?> SampleAsync(TitlePage page, TitleDetails details)
    {
        if (!visible || details.PlaybackDuration(page.Kind) is not int duration || page.Id == trailerId || Page?.Url != page.Url)
            return null;
        var resume = pendingResume;
        int target = resume?.Page?.Id == page.Id && Math.Abs(resume.Duration - duration) <= 5 ? resume.Seconds : 0;
        int start = revision;
        string? retry = target > 0 ? retryId : null;
        var result = await EvaluateAsync(Invoke(playbackScript.Value, new { id = page.Id, duration, target, retry, start = false }));
        if (start != revision || Page?.Url != page.Url || !visible)
            return null;
        if (retry is not null && retry == retryId && result is { ValueKind: JsonValueKind.String } signal)
        {
            retryId = null;
            if (signal.GetString() == "retry-ready")
                _ = await EvaluateAsync(Invoke(playbackScript.Value, new { id = page.Id, duration, target, retry, start = true }));
            return null;
        }
        if (result is not { ValueKind: JsonValueKind.Object } data)
            return null;
        var sample = data.Deserialize<Sample>(new JsonSerializerOptions(JsonSerializerDefaults.Web));
        if (sample is null || !double.IsFinite(sample.Position) || !double.IsFinite(sample.Duration)
            || sample.Position < 0 || sample.Position > sample.Duration || sample.Duration is < 1 or > 86_400
            || Math.Abs(sample.Duration - duration) > 5)
            return null;
        if (resume is not null && resume == pendingResume && (sample.Resumed || target == 0))
        {
            pendingResume = null;
            retryId = null;
        }
        if (target > 0 && !sample.Resumed)
            return null;
        var position = new PlaybackPosition(page.Url, details.Name ?? page.DefaultName, details.Year,
            (int)Math.Floor(sample.Position), duration, details.Episode);
        return (position, sample.Ended, sample.Paused, sample.Resumed);
    }

    private sealed record Sample(double Position, double Duration, bool Paused, bool Ended, bool Resumed);

    public async Task<bool> PresentAsync(string mode)
    {
        var result = await EvaluateAsync(Invoke(presentationScript.Value, mode));
        return result?.ValueKind == JsonValueKind.True;
    }

    public async Task<bool> TheatreStageTimedOutAsync()
    {
        var result = await EvaluateAsync("""
            (() => {
                const style = document.getElementById("tubi-desk-stage-style");
                const missingSince = style?.dataset.stageMissingSince;
                return style?.dataset.mode === "theatre" && missingSince !== undefined &&
                    performance.now() - Number(missingSince) >= 8000;
            })()
            """);
        return result?.ValueKind == JsonValueKind.True;
    }

    public async Task<bool> PictureInPictureAsync()
    {
        // Chromium can require transient activation inside the page for entering PiP.
        var result = await EvaluateAsync("""
            (() => {
                if (document.pictureInPictureElement) {
                    document.exitPictureInPicture().catch(() => {});
                    return true;
                }
                const video = Array.from(document.querySelectorAll("section video"))
                    .find(node => !node.paused && !node.disablePictureInPicture && node.readyState > 0);
                if (!video || !document.pictureInPictureEnabled || !navigator.userActivation.isActive) return false;
                video.requestPictureInPicture().catch(() => {});
                return true;
            })()
            """);
        return result?.ValueKind == JsonValueKind.True;
    }

    public async Task ExitDocumentFullscreenAsync() =>
        _ = await EvaluateAsync("if (document.fullscreenElement) document.exitFullscreen().catch(() => {});");

    public void Close()
    {
        closed = true;
        revision++;
        if (view is not null)
        {
            view.Close();
            if (ReferenceEquals(host.Content, view))
                host.Content = null;
            view = null;
        }
        core = null;
    }

    private void NavigationStarting(CoreWebView2 sender, CoreWebView2NavigationStartingEventArgs args)
    {
        if (!Catalogue.CanEmbed(Parse(args.Uri)))
        {
            args.Cancel = true;
            loading = false;
            pendingResume = null;
            if (args.IsUserInitiated && Catalogue.IsHttps(Parse(args.Uri)))
                Failed?.Invoke("ExternalPage", args.Uri);
            else
                Failed?.Invoke("ExternalRedirect", null);
            Changed?.Invoke();
            return;
        }

        navigation = args.NavigationId;
        loading = true;
        revision++;
        var page = Catalogue.ParseTitle(args.Uri);
        trailerId = page?.Id == permittedTrailer ? permittedTrailer : null;
        TrailerUnavailable = false;
        if (page?.Id != pendingResume?.Page?.Id && !Catalogue.IsErrorPage(args.Uri) && !args.IsRedirected)
            pendingResume = null;
        Changed?.Invoke();
    }

    private async void NavigationCompleted(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs args)
    {
        if (args.NavigationId != navigation || closed)
            return;
        loading = false;
        if (!CheckResumeError() && !args.IsSuccess && args.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled)
            Failed?.Invoke("PageFailed", null);
        Changed?.Invoke();
        await ApplyVisibilityAsync();
    }

    private void SourceChanged(CoreWebView2 sender, CoreWebView2SourceChangedEventArgs args)
    {
        revision++;
        if (!CheckResumeError() && !loading)
        {
            if (Page?.Id != pendingResume?.Page?.Id)
                pendingResume = null;
            if (Page?.Id != trailerId)
            {
                trailerId = Page?.Id == permittedTrailer ? permittedTrailer : null;
                TrailerUnavailable = false;
            }
        }
        Changed?.Invoke();
    }

    private bool CheckResumeError()
    {
        if (pendingResume is null || !Catalogue.IsErrorPage(Address))
            return false;
        failedResume = pendingResume;
        pendingResume = null;
        Failed?.Invoke("ResumeFailed", null);
        return true;
    }

    private void NewWindow(CoreWebView2 sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
        if (!args.IsUserInitiated)
            return;
        if (Catalogue.CanEmbed(Parse(args.Uri)))
            sender.Navigate(args.Uri);
        else if (Catalogue.IsHttps(Parse(args.Uri)))
            Failed?.Invoke("ExternalPage", args.Uri);
    }

    private async void WebMessage(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (closed || !visible || args.WebMessageAsJson.Length > 4096 || !Catalogue.IsTubi(Parse(args.Source))
            || Page is not { Kind: TitleKind.Film } page || Catalogue.ParseTitle(args.Source)?.Url != page.Url)
            return;
        try
        {
            using var document = JsonDocument.Parse(args.WebMessageAsJson);
            var message = document.RootElement;
            if (message.ValueKind == JsonValueKind.Object
                && message.TryGetProperty("kind", out var kind) && kind.ValueKind == JsonValueKind.String && kind.GetString() == "myList"
                && message.TryGetProperty("nonce", out var proof) && proof.ValueKind == JsonValueKind.String && proof.GetString() == nonce.Value
                && message.TryGetProperty("address", out var address) && address.ValueKind == JsonValueKind.String
                && Catalogue.ParseTitle(address.GetString())?.Url == page.Url && AddedToMyList is { } handler)
                await handler(page);
        }
        catch (JsonException) { }
    }

    private bool CanRead() => !closed && !NeedsNewControl && !loading && Catalogue.IsTubi(Parse(Address));
    private async Task<JsonElement?> EvaluateAsync(string script)
    {
        if (!CanRead() || core is null)
            return null;
        int start = revision;
        try
        {
            string json = await core.ExecuteScriptAsync(script);
            if (closed || start != revision || json.Length is 0 or > 2_500_000)
                return null;
            using var doc = JsonDocument.Parse(json);
            return doc.RootElement.Clone();
        }
        catch (Exception ex) when (ex is COMException or JsonException or InvalidOperationException) { return null; }
    }

    private static string Invoke(string script, object argument) =>
        $"{script.Trim()}({JsonSerializer.Serialize(argument)});";

    private static string Script(string name) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Browser", name));
    private static Uri? Parse(string? value) => Uri.TryCreate(value, UriKind.Absolute, out var uri) ? uri : null;
}
