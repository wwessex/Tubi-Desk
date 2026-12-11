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
    $library.titles += [pscustomobject]@{
        dateAdded = $library.titles[0].dateAdded
        id = 'movies/56789'
        imdbID = 'tt0765432'
        isFavourite = $false
        isWatched = $false
        name = 'Another Film'
        releaseYear = 1999
        runtimeSeconds = 5400
        url = 'https://tubitv.com/movies/56789/another-film'
    }
    $library | ConvertTo-Json -Depth 10 | Set-Content $libraryPath -Encoding ascii

    $dataset = [IO.File]::Create((Join-Path $Profile 'IMDb-title-ratings.dataset'))
    try {
        $gzip = [IO.Compression.GZipStream]::new($dataset, [IO.Compression.CompressionMode]::Compress, $true)
        try {
            $text = "tconst`taverageRating`tnumVotes`ntt0123456`t8.0`t10`ntt0765432`t8.5`t10`n"
            $bytes = [Text.Encoding]::ASCII.GetBytes($text)
            $gzip.Write($bytes, 0, $bytes.Length)
        }
        finally { $gzip.Dispose() }
    }
    finally { $dataset.Dispose() }
}

function Test-TubiSavedViewRatings([Diagnostics.Process]$Application) {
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
    (Wait-TubiElement $window 'Navigation.Discover').SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Write-Host 'Broadening the saved view loaded the newly matching IMDb rating and displayed the film.'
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
    Test-TubiSavedViewRatings $application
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
