[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$PreservedProfile,
    [Parameter(Mandatory)][ValidatePattern('^[1-9][0-9]{0,19}$')][string]$EpisodeId,
    [Parameter(Mandatory)][string]$GuestComputerName,
    [Parameter(Mandatory)][switch]$IsolatedDesktop,
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]*$')][string]$WebView2Directory = 'WebView2',
    [string]$CheckpointFile,
    [string]$ImdbDatasetFile,
    [ValidateRange(30, 600)][int]$StartupTimeoutSeconds = 180
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')
. (Join-Path $PSScriptRoot 'EpisodeSmokeBrowser.ps1')

function Assert-TubiProfileDirectory([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force
    if (!$item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected a real directory at '$Path'."
    }
}

function Copy-TubiProfileDirectory([string]$Source, [string]$Destination) {
    Assert-TubiProfileDirectory $Source
    if (Get-ChildItem -LiteralPath $Source -Force -Recurse -Attributes ReparsePoint | Select-Object -First 1) {
        throw 'The preserved profile contains a redirected path.'
    }
    $null = & robocopy.exe $Source $Destination /E /COPY:DAT /XJ /SL /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
    if ($LASTEXITCODE -ge 8) { throw "Robocopy failed with code $LASTEXITCODE." }
}

function Move-TubiSmokeProfile([string]$From, [string]$To, [int]$TimeoutSeconds = 60) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        try { [IO.Directory]::Move($From, $To); return }
        catch {
            if ([DateTime]::UtcNow -ge $deadline -or (Test-Path -LiteralPath $To)) { throw }
            Start-Sleep -Seconds 1
        }
    } while ($true)
}

function Read-TubiEpisode([string]$Path) {
    $matching = @((Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json) | Where-Object {
        $_.Url -cmatch "^https://(?:www\.)?tubitv\.com/(?:[a-z]{2}-[a-z]{2}/)?tv-shows/$EpisodeId/[^/?#]+$"
    })
    if ($matching.Count -ne 1 -or !$matching[0].Episode -or $matching[0].Completion -or $matching[0].Seconds -lt 12 -or
        $matching[0].Duration -gt 86400 -or $matching[0].Duration -lt $matching[0].Seconds + 30) {
        throw "Expected one valid checkpoint for episode $EpisodeId with at least 30 seconds remaining."
    }
    return $matching[0]
}

function Open-TubiEpisodeRow($Window, $Checkpoint) {
    [Microsoft.VisualBasic.Interaction]::AppActivate([int]$Window.Current.ProcessId)
    $sidebar = Wait-TubiElement $Window 'Navigation.Continue' -TimeoutSeconds 45
    $sidebar.SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null = Wait-TubiElement $Window 'DeskPageHeading' -ExpectedName 'Continue Watching' -TimeoutSeconds 45
    $remaining = [TimeSpan]::FromSeconds($Checkpoint.Duration - $Checkpoint.Seconds)
    $clock = if ($remaining.TotalHours -ge 1) {
        '{0}:{1:00}:{2:00}' -f [Math]::Floor($remaining.TotalHours), $remaining.Minutes, $remaining.Seconds
    } else { '{0}:{1:00}' -f $remaining.Minutes, $remaining.Seconds }
    $deadline = [DateTime]::UtcNow.AddSeconds(75)
    do {
        # Loading an older checkpoint can move it into a series row once the parent is verified.
        $seriesId = ([string](Read-TubiEpisode $progressFile).Episode.SeriesId).TrimStart('0')
        $rowId = if ($seriesId -cmatch '^[1-9][0-9]{0,19}$') { "DeskRow.series/$seriesId" }
                 else { "DeskRow.tv-shows/$EpisodeId" }
        $condition = [System.Windows.Automation.PropertyCondition]::new(
            [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $rowId)
        $row = $Window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
        if ($row -and !$row.Current.IsOffscreen -and $row.Current.IsEnabled -and
            $row.Current.Name.Contains("$clock remaining")) { return $row }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Continue Watching did not display $clock remaining for episode $EpisodeId in '$rowId'."
}

function Wait-TubiEpisodeSample($Browser, $Application, [scriptblock]$Condition, [string]$Failure) {
    $deadline = [DateTime]::UtcNow.AddSeconds(75)
    do {
        if ($Application.HasExited) { throw 'Tubi Desk exited during episode playback.' }
        $sample = Read-TubiEpisodePlayer $Browser
        if ($sample -and (& $Condition $sample)) { return $sample }
        Start-Sleep -Milliseconds 350
    } while ([DateTime]::UtcNow -lt $deadline)
    throw $Failure
}

function Start-TubiEpisodeSmokeApp([int]$Port = 0) {
    $previousArguments = $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS
    $previousProfile = $env:TUBI_DESK_TEST_PROFILE
    $previousWebViewProfile = $env:WEBVIEW2_USER_DATA_FOLDER
    try {
        $env:TUBI_DESK_TEST_PROFILE = $null
        $env:WEBVIEW2_USER_DATA_FOLDER = $browserCopy
        $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = if ($Port) {
            "--remote-debugging-port=$Port --remote-debugging-address=127.0.0.1"
        } else { $null }
        Start-Process -FilePath $Executable -WorkingDirectory (Split-Path -Parent $Executable) -PassThru
    }
    finally {
        $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = $previousArguments
        $env:TUBI_DESK_TEST_PROFILE = $previousProfile
        $env:WEBVIEW2_USER_DATA_FOLDER = $previousWebViewProfile
    }
}

function Stop-TubiEpisodeSmokeApp($Application) {
    if (!$Application) { return }
    if ($Application.HasExited) { throw "Tubi Desk exited unexpectedly with code $($Application.ExitCode)." }
    $null = $Application.CloseMainWindow()
    if (!$Application.WaitForExit(60000)) {
        $Application.Kill()
        $null = $Application.WaitForExit(15000)
        throw 'Tubi Desk did not close normally.'
    }
    if ($Application.ExitCode -ne 0) { throw "Tubi Desk closed with code $($Application.ExitCode)." }
}

function Set-TubiSmokeAutoplay([bool]$Enabled) {
    $path = Join-Path $activeProfile 'Settings.json'
    $settings = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
    $settings | Add-Member -NotePropertyName Autoplay -NotePropertyValue $Enabled -Force
    $settings | Add-Member -NotePropertyName Language -NotePropertyValue 'en-GB' -Force
    [IO.File]::WriteAllText($path, ($settings | ConvertTo-Json -Depth 12))
}

function Test-TubiEpisodeResume([bool]$Autoplay, $Before) {
    Write-Host "Launching with Autoplay $Autoplay."
    Set-TubiSmokeAutoplay $Autoplay
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()

    $application = Start-TubiEpisodeSmokeApp $port
    $browser = $null
    try {
        $window = Wait-TubiApplicationWindow $application -TimeoutSeconds $StartupTimeoutSeconds
        $browse = Wait-TubiElement $window 'Browse Tubi' -ByName -TimeoutSeconds 90
        $browse.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
        $browser = Open-TubiSmokeBrowser $application $port $StartupTimeoutSeconds
        $row = Open-TubiEpisodeRow $window $Before
        $null = Invoke-TubiSmokeBrowser $browser 'Network.setCacheDisabled' @{ cacheDisabled = $true }
        $null = Invoke-TubiSmokeBrowser $browser 'Network.setBypassServiceWorker' @{ bypass = $true }
        $null = Invoke-TubiSmokeBrowser $browser 'Fetch.enable' @{
            patterns = @(@{ urlPattern = $Before.Url; resourceType = 'Document' })
        }
        $row.SetFocus()
        [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Complete-TubiEpisodeFixture $browser $Before.Url $fixture $StartupTimeoutSeconds
        $sample = Wait-TubiEpisodeSample $browser $application {
            param($value) $value.url -ceq $Before.Url -and $value.autoplay -is [bool]
        } 'The expected episode fixture did not load.'
        if ($sample.autoplay -ne $Autoplay) { throw 'WebView2 did not receive the expected Autoplay preference.' }

        if (!$Autoplay) {
            $deadline = [DateTime]::UtcNow.AddSeconds(5)
            do {
                if (!$sample -or !$sample.paused -or $sample.position -ne 0 -or $sample.clicks -ne 0 -or
                    @($sample.seeks).Count -ne 0 -or (Read-TubiEpisode $progressFile).Seconds -ne $Before.Seconds) {
                    throw 'With Autoplay off, playback or the checkpoint changed before Play.'
                }
                Start-Sleep -Milliseconds 400
                $sample = Read-TubiEpisodePlayer $browser
            } while ([DateTime]::UtcNow -lt $deadline)
            Invoke-TubiEpisodePlay $browser $sample
        }

        $expectedClicks = [int](!$Autoplay)
        $sample = Wait-TubiEpisodeSample $browser $application {
            param($value)
            !$value.paused -and $value.clicks -eq $expectedClicks -and
                $value.seeks -contains $Before.Seconds -and $value.position -ge $Before.Seconds + 5
        } 'Playback did not seek to the saved episode position and advance using the expected Play action.'

        $deadline = [DateTime]::UtcNow.AddSeconds(20)
        do {
            $saved = Read-TubiEpisode $progressFile
            if ($saved.Seconds -ge $Before.Seconds + 5) { break }
            Start-Sleep -Milliseconds 400
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($saved.Seconds -lt $Before.Seconds + 5) { throw 'Playback advanced but the checkpoint was not saved.' }
    }
    finally {
        if ($browser) { $browser.Socket.Dispose() }
        Stop-TubiEpisodeSmokeApp $application
    }
    $result = [ordered]@{
        autoplay = $Autoplay
        loadedSeconds = $Before.Seconds
        soughtSeconds = $Before.Seconds
        playClicks = $sample.clicks
        savedSeconds = (Read-TubiEpisode $progressFile).Seconds
    }
    Write-Host "Autoplay $Autoplay passed. Sought to $($result.soughtSeconds)s and saved $($result.savedSeconds)s."
    return $result
}

Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
if ($env:COMPUTERNAME -ne $GuestComputerName -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or
    ![Environment]::Is64BitProcess) {
    throw "Run on the named dedicated x64 guest '$GuestComputerName' using 64-bit Windows PowerShell."
}
Initialize-TubiDesktopAutomation
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$source = (Resolve-Path -LiteralPath $PreservedProfile).Path
$local = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$activeProfile = Join-Path $local 'TubiDesk'
if ($source -eq $activeProfile -or $source.StartsWith("$activeProfile\", [StringComparison]::OrdinalIgnoreCase) -or
    $activeProfile.StartsWith(($source.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Supply a separately preserved profile outside the guest active profile.'
}
$stagedCheckpoint = if ($CheckpointFile) { (Resolve-Path -LiteralPath $CheckpointFile).Path }
                    else { Join-Path $source 'ContinueWatching.json' }
$checkpoint = Read-TubiEpisode $stagedCheckpoint
$metadata = @{
    '@type' = 'TVEpisode'; url = $checkpoint.Url; name = $checkpoint.Name
    duration = "PT$($checkpoint.Duration)S"; episodeNumber = $checkpoint.Episode.EpisodeNumber
    partOfSeason = @{ seasonNumber = $checkpoint.Episode.SeasonNumber }
    partOfSeries = @{ name = $checkpoint.Episode.SeriesName }
} | ConvertTo-Json -Compress -Depth 5
$fixture = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'EpisodeSmokePlayer.html'))
$fixture = $fixture.Replace('__EPISODE_METADATA__', $metadata.Replace('<', '\u003c'))
$root = Join-Path $local ('TubiDesk-EpisodeSmoke-' + [Guid]::NewGuid().ToString('N'))
$copy = Join-Path $root 'test-profile'
$browserCopy = Join-Path $root 'test-webview2'
$original = Join-Path $root 'original-profile'
$progressFile = Join-Path $activeProfile 'ContinueWatching.json'
$mutex = [Threading.Mutex]::new($false, 'Local\TubiDesk-EpisodeResumeSmoke')
$owned = $false
$activated = $false
$report = [ordered]@{ passed = $false; guest = $env:COMPUTERNAME; episodeId = $EpisodeId; profileRestored = $false
    executableSha256 = (Get-FileHash -LiteralPath $Executable -Algorithm SHA256).Hash
}
try {
    $owned = $mutex.WaitOne(0)
    if (!$owned -or (Get-Process TubiDesk.Windows -ErrorAction SilentlyContinue)) {
        throw 'An app or episode smoke test is already running in this guest.'
    }
    $pendingOriginal = Get-ChildItem -LiteralPath $local -Directory -Filter 'TubiDesk-EpisodeSmoke-*' |
        ForEach-Object { Join-Path $_.FullName 'original-profile' } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($pendingOriginal) {
        throw "Restore the guest profile from '$pendingOriginal' before running another smoke test."
    }
    $null = New-Item -ItemType Directory -Path $root
    Write-Host "Episode smoke report: $(Join-Path $root 'report.json')"
    Copy-TubiProfileDirectory $source $copy
    $savedBrowser = Join-Path $copy $WebView2Directory
    Assert-TubiProfileDirectory $savedBrowser
    # Keep WebView2 locks out of the directory that must move to restore the library.
    Move-TubiSmokeProfile $savedBrowser $browserCopy
    # The chosen episode must be the primary action even when its siblings have saved progress.
    $entries = @($checkpoint) + @((Get-Content -LiteralPath $stagedCheckpoint -Raw | ConvertFrom-Json) |
        Where-Object { $_.Url -cne $checkpoint.Url })
    [IO.File]::WriteAllText((Join-Path $copy 'ContinueWatching.json'), (ConvertTo-Json -InputObject $entries -Depth 12))
    if ($ImdbDatasetFile) { Copy-Item -LiteralPath $ImdbDatasetFile -Destination (Join-Path $copy 'IMDb-title-ratings.dataset') -Force }
    if (Test-Path -LiteralPath $activeProfile) {
        Assert-TubiProfileDirectory $activeProfile
        Move-TubiSmokeProfile $activeProfile $original
    }
    Move-TubiSmokeProfile $copy $activeProfile
    $activated = $true

    $report.autoplayOn = Test-TubiEpisodeResume $true $checkpoint
    $report.autoplayOff = Test-TubiEpisodeResume $false (Read-TubiEpisode $progressFile)
    $persisted = Read-TubiEpisode $progressFile
    Write-Host 'Relaunching without the playback probe.'
    $application = Start-TubiEpisodeSmokeApp
    try {
        $window = Wait-TubiApplicationWindow $application -TimeoutSeconds $StartupTimeoutSeconds
        $null = Wait-TubiElement $window 'Browse Tubi' -ByName -TimeoutSeconds 90
        $null = Open-TubiEpisodeRow $window $persisted
        if ((Read-TubiEpisode $progressFile).Seconds -ne $persisted.Seconds) {
            throw 'The final relaunch changed the saved checkpoint before playback.'
        }
        $report.relaunchedSeconds = $persisted.Seconds
    }
    finally { Stop-TubiEpisodeSmokeApp $application }
    $report.passed = $true
}
catch { $report.error = $_.Exception.Message }
finally {
    try {
        if ($activated) {
            Write-Host 'Restoring the guest profile.'
            Move-TubiSmokeProfile $activeProfile $copy
        }
        if (Test-Path -LiteralPath $original) { Move-TubiSmokeProfile $original $activeProfile }
        $report.profileRestored = $true
        if (Test-Path -LiteralPath $copy) { Remove-Item -LiteralPath $copy -Recurse -Force }
        if (Test-Path -LiteralPath $browserCopy) {
            $discarded = Join-Path $root 'finished-webview2'
            Move-TubiSmokeProfile $browserCopy $discarded -TimeoutSeconds 150
            Remove-Item -LiteralPath $discarded -Recurse -Force
        }
    }
    catch {
        $report.passed = $false
        $report.cleanupError = $_.Exception.Message
        if (Test-Path -LiteralPath $original) {
            $report.originalProfile = $original
            Write-Warning "The guest's original profile is at '$original'. Close the app and move it back to '$activeProfile' after setting aside the test profile."
        }
    }
    finally {
        if (Test-Path -LiteralPath $root) {
            $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $root 'report.json') -Encoding UTF8
        }
        if ($owned) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
if (!$report.passed) {
    throw "Episode resume smoke test failed. $($report.error) $($report.cleanupError)"
}
Write-Host "Episode resume smoke test passed. Checkpoint $($report.relaunchedSeconds)s after relaunch. Guest profile restored."
