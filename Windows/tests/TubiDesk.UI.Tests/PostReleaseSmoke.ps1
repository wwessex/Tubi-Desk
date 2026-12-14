[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('\Av[0-9]+\.[0-9]+\.[0-9]+\z')][string]$BaselineTag,
    [Parameter(Mandatory)][ValidatePattern('\Av[0-9]+\.[0-9]+\.[0-9]+\z')][string]$ExpectedTag,
    [ValidatePattern('\A[a-fA-F0-9]{64}\z')][string]$BaselineSHA256,
    [ValidatePattern('\A[a-fA-F0-9]{64}\z')][string]$ExpectedSHA256,
    [Parameter(Mandatory)][switch]$IsolatedDesktop
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')
. (Join-Path $PSScriptRoot 'PostReleaseSupport.ps1')
. (Join-Path $PSScriptRoot 'PostReleaseBrowser.ps1')

Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
$baselineVersion = $BaselineTag.Substring(1)
$expectedVersion = $ExpectedTag.Substring(1)
if ([Version]$baselineVersion -ge [Version]$expectedVersion) {
    throw 'The baseline release must be older than the expected release.'
}
$native = $env:PROCESSOR_ARCHITEW6432
if (!$native) { $native = $env:PROCESSOR_ARCHITECTURE }
$arch = switch ($native) {
    'AMD64' { 'x64' }
    'ARM64' { 'arm64' }
    default { throw "Unsupported Windows guest architecture $native." }
}

$releaseRoot = 'https://github.com/wwessex/Tubi-Desk/releases'
$releasePage = "$releaseRoot/tag/$ExpectedTag"
$root = Join-Path $env:LOCALAPPDATA 'TubiDeskPostReleaseSmoke'
$run = Join-Path $root ([Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $run
$report = [ordered]@{
    baselineTag = $BaselineTag
    expectedTag = $ExpectedTag
    architecture = $arch
    expectedURL = $releasePage
    checks = [ordered]@{
        'Test build' = 'NOT RUN'
        'Update Available' = 'NOT RUN'
        'View on GitHub' = 'NOT RUN'
        'Matching download' = 'NOT RUN'
        'Guest profile restoration' = 'NOT RUN'
    }
    error = $null
}
Write-Host "Report directory $run"

function Save-TubiReleaseAsset([string]$URL, [string]$Path) {
    & curl.exe --fail --location --silent --show-error --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 20 --max-time 150 --output $Path $URL
    if ($LASTEXITCODE -ne 0) { throw "Download failed for $URL." }
}

function Get-TubiPublishedZip([string]$Tag, [string]$ApprovedSHA256) {
    $version = $Tag.Substring(1)
    $name = "Tubi-Desk-$version-windows-$arch.zip"
    $url = "$releaseRoot/download/$Tag/$name"
    $zip = Join-Path $run $name
    Save-TubiReleaseAsset $url $zip
    Save-TubiReleaseAsset "$url.sha256" "$zip.sha256"
    $hash = Assert-TubiReleaseChecksum $zip "$zip.sha256" $ApprovedSHA256
    $productVersion = Get-TubiReleaseExecutableVersion $zip $version $arch
    return [pscustomobject]@{ name = $name; url = $url; sha256 = $hash; productVersion = $productVersion }
}

function Invoke-TubiUpdateControl($Control) {
    $pattern = $null
    if ($Control.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
        $pattern.Invoke()
    } elseif ($Control.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pattern)) {
        $pattern.Expand()
    } else {
        $Control.SetFocus()
        [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    }
}

function Save-TubiUpdateScreenshot([string]$Name) {
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = [Drawing.Bitmap]::new($screen.Width, $screen.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try { $graphics.CopyFromScreen($screen.Location, [Drawing.Point]::Empty, $screen.Size) }
        finally { $graphics.Dispose() }
        $bitmap.Save((Join-Path $run "$Name.png"), [Drawing.Imaging.ImageFormat]::Png)
    }
    finally { $bitmap.Dispose() }
}

try {
    $windows = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $report.windows = "$($windows.DisplayVersion) build $($windows.CurrentBuildNumber).$($windows.UBR)"
    Assert-TubiProfileIdle
    $report.testBuild = Get-TubiPublishedZip $BaselineTag $BaselineSHA256
    $package = Join-Path $run 'baseline'
    [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $run $report.testBuild.name), $package)
    $executable = Join-Path $package 'TubiDesk.Windows.exe'
    $report.productVersion = $report.testBuild.productVersion
    $report.checks['Test build'] = 'PASS'
    Write-Host "Verified the published $BaselineTag $arch ZIP."

    Initialize-TubiDesktopAutomation
    Initialize-TubiReleaseBrowserAutomation
    Add-Type -AssemblyName System.Drawing
    $appProfile = Join-Path $env:LOCALAPPDATA 'TubiDesk'
    Invoke-TubiPostReleaseProfile $appProfile $run $report.checks {
        $application = $null
        $step = 'Update Available'
        try {
            $application = Start-Process -FilePath $executable -PassThru
            $window = Wait-TubiApplicationWindow $application -TimeoutSeconds 150
            $null = Wait-TubiElement $window 'Browse Tubi' -ByName -TimeoutSeconds 75
            Invoke-TubiUpdateControl (Wait-TubiElement $window 'Help' -ByName -TimeoutSeconds 75)
            Invoke-TubiUpdateControl (Wait-TubiElement $window ('Check for Updates' + [char]0x2026) -ByName -TimeoutSeconds 75)
            $null = Wait-TubiElement $window 'Update Available' -ByName -TimeoutSeconds 75
            $null = Wait-TubiElement $window "Tubi Desk $expectedVersion is available on GitHub." -ByName -TimeoutSeconds 75
            Save-TubiUpdateScreenshot 'alert'
            $report.checks[$step] = 'PASS'
            Write-Host "Check for Updates offered Tubi Desk $expectedVersion."

            $step = 'View on GitHub'
            if (Find-TubiOpenReleaseAddress $releasePage) { throw 'The expected release was already open before the app action.' }
            Invoke-TubiUpdateControl (Wait-TubiElement $window 'View on GitHub' -ByName -TimeoutSeconds 75)
            $deadline = [DateTime]::UtcNow.AddSeconds(180)
            do {
                $page = Find-TubiRenderedRelease $releasePage $ExpectedTag
                if ($page) { break }
                Start-Sleep -Seconds 2
            } while ([DateTime]::UtcNow -lt $deadline)
            if (!$page) { throw "The active browser did not render release $ExpectedTag at $releasePage." }
            $report.browser = $page.browser
            $report.observedURL = $page.url
            $report.renderedTag = $page.tag
            Save-TubiUpdateScreenshot 'browser'
            $report.checks[$step] = 'PASS'
            Write-Host "View on GitHub rendered $($page.tag) at $($page.url) in $($page.browser)."

            $step = 'Matching download'
            $report.download = Get-TubiPublishedZip $ExpectedTag $ExpectedSHA256
            $report.checks[$step] = 'PASS'
            Write-Host "Verified $($report.download.name), SHA-256 $($report.download.sha256)."
        }
        catch {
            $report.checks[$step] = 'FAIL'
            $report.error = $_.Exception.Message
            throw
        }
        finally { Stop-TubiSmokeApplication $application -TimeoutSeconds 18 }
    }
}
catch {
    if ($report.checks['Test build'] -eq 'NOT RUN') { $report.checks['Test build'] = 'FAIL' }
    if (!$report.error) { $report.error = $_.Exception.Message }
    elseif ($report.error -ne $_.Exception.Message) { $report.cleanupError = $_.Exception.Message }
    throw
}
finally {
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $run 'report.json') -Encoding UTF8
    foreach ($key in $report.checks.Keys) { Write-Host "$($report.checks[$key])    $key" }
}
