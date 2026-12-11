[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][switch]$IsolatedDesktop
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')

function Add-TubiSavedViewRatingsFixture([string]$Profile) {
    $libraryPath = Join-Path $Profile 'Library.json'
    $library = Get-Content $libraryPath -Raw | ConvertFrom-Json
    $library.collections[0].titleIDs += 'movies/56789'
    $ratings = @("tconst`taverageRating`tnumVotes", "tt0123456`t8.0`t10")
    $films = @(
        @{ Id = '56789'; Name = 'Another Film'; ImdbId = 'tt0765432'; Rating = '8.5' }
        @{ Id = '67890'; Name = 'Outside Collection Film'; ImdbId = 'tt0765433'; Rating = '9.0' }
        @{ Id = '78901'; Name = 'Below Minimum Film'; ImdbId = 'tt0765434'; Rating = '6.5' }
    )
    foreach ($film in $films) {
        $slug = $film.Name.ToLowerInvariant().Replace(' ', '-')
        $library.titles += [pscustomobject]@{
            dateAdded = $library.titles[0].dateAdded
            id = "movies/$($film.Id)"
            imdbID = $film.ImdbId
            isFavourite = $false
            isWatched = $false
            name = $film.Name
            releaseYear = 1999
            runtimeSeconds = 5400
            url = "https://tubitv.com/movies/$($film.Id)/$slug"
        }
        $ratings += "$($film.ImdbId)`t$($film.Rating)`t10"
    }
    $library | ConvertTo-Json -Depth 10 | Set-Content $libraryPath -Encoding ascii

    $dataset = [IO.File]::Create((Join-Path $Profile 'IMDb-title-ratings.dataset'))
    try {
        $gzip = [IO.Compression.GZipStream]::new($dataset, [IO.Compression.CompressionMode]::Compress, $true)
        try {
            $text = ($ratings -join "`n") + "`n"
            $bytes = [Text.Encoding]::ASCII.GetBytes($text)
            $gzip.Write($bytes, 0, $bytes.Length)
        }
        finally { $gzip.Dispose() }
    }
    finally { $dataset.Dispose() }
}

function Test-TubiSavedViewRatings([Diagnostics.Process]$Application, [string]$Profile) {
    $window = Wait-TubiApplicationWindow $Application
    [Microsoft.VisualBasic.Interaction]::AppActivate($Application.Id)
    (Wait-TubiElement $window 'Film Night' -ByName).SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $search = Wait-TubiElement $window 'Filter Titles' -ByName
    $initialFilm = Wait-TubiElement $window 'DeskRow.movies/12345'
    if (!$initialFilm.Current.Name.Contains('IMDb 8.0')) { throw 'The initial saved view did not load its fixture rating.' }
    $search.SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('^a{BACKSPACE}')
    $film = Wait-TubiElement $window 'DeskRow.movies/56789'
    if (!$film.Current.Name.Contains('IMDb 8.5')) { throw 'The broadened search did not load the newly matching film rating.' }
    Write-Host 'Broadening the saved view loaded the newly matching IMDb rating and displayed the film.'

    Test-TubiDeletedCollectionRatings $window $Profile

    (Wait-TubiElement $window 'Navigation.Discover').SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
}

function Test-TubiDeletedCollectionRatings($Window, [string]$Profile) {
    $idProperty = [System.Windows.Automation.AutomationElement]::AutomationIdProperty
    $descendants = [System.Windows.Automation.TreeScope]::Descendants
    $outside = [System.Windows.Automation.PropertyCondition]::new($idProperty, 'DeskRow.movies/67890')
    if ($Window.FindFirst($descendants, $outside)) { throw 'The collection filter already showed the outside film.' }

    (Wait-TubiElement $Window 'Fixtures' -ByName).SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('+{F10}')
    (Wait-TubiElement $Window 'Delete' -ByName).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    (Wait-TubiElement $Window 'Confirm' -ByName).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()

    $libraryPath = Join-Path $Profile 'Library.json'
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    do {
        $library = Get-Content $libraryPath -Raw | ConvertFrom-Json
        if ($library.collections.Count -eq 0) { break }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($library.collections.Count -ne 0 -or $library.savedViews[0].options.minimumIMDbScore -ne 7) {
        throw 'The collection deletion did not preserve the saved minimum IMDb score.'
    }
    Write-Host 'The collection was deleted with the saved IMDb 7 minimum intact.'

    $film = Wait-TubiElement $Window 'DeskRow.movies/67890'
    if (!$film.Current.Name.Contains('IMDb 9.0')) { throw 'Removing the collection did not load the outside film rating.' }
    $belowMinimum = [System.Windows.Automation.PropertyCondition]::new($idProperty, 'DeskRow.movies/78901')
    if ($Window.FindFirst($descendants, $belowMinimum)) { throw 'Removing the collection cleared the minimum IMDb score filter.' }
    Write-Host 'Deleting the active collection loaded the outside film IMDb 9.0 and kept the IMDb 7 minimum.'
}

Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
Initialize-TubiDesktopAutomation
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$profile = Join-Path ([IO.Path]::GetTempPath()) ("tubi-desk-ui-test-" + [Guid]::NewGuid().ToString('N'))
$oldProfile = $env:TUBI_DESK_TEST_PROFILE
$application = $null
try {
    Initialize-TubiFixture $profile
    Add-TubiSavedViewRatingsFixture $profile
    $env:TUBI_DESK_TEST_PROFILE = $profile
    $application = Start-Process -FilePath $Executable -PassThru
    $null = Wait-TubiApplicationWindow $application
    if (!(Test-Path -LiteralPath (Join-Path $profile 'profile.lock'))) {
        throw 'Use an unpackaged Debug build that opens the requested disposable profile.'
    }
    Test-TubiSavedViewRatings $application $profile
    Test-TubiFixtureInWindow $application
    Write-Host 'Discover, Watchlist, Watch Next and Continue Watching passed the UI Automation fixture check.'
}
finally {
    try { Stop-TubiSmokeApplication $application }
    finally {
        $env:TUBI_DESK_TEST_PROFILE = $oldProfile
        if (Test-Path -LiteralPath $profile) { Remove-Item -LiteralPath $profile -Recurse -Force }
    }
}
