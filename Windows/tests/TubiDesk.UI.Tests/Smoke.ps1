[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][switch]$IsolatedDesktop
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')
Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
Initialize-TubiDesktopAutomation
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$profile = Join-Path ([IO.Path]::GetTempPath()) ("tubi-desk-ui-test-" + [Guid]::NewGuid().ToString('N'))
$oldProfile = $env:TUBI_DESK_TEST_PROFILE
$application = $null
try {
    Initialize-TubiFixture $profile
    $env:TUBI_DESK_TEST_PROFILE = $profile
    $application = Start-Process -FilePath $Executable -PassThru
    $null = Wait-TubiApplicationWindow $application
    if (!(Test-Path -LiteralPath (Join-Path $profile 'profile.lock'))) {
        throw 'Use an unpackaged Debug build that opens the requested disposable profile.'
    }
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
