[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$BaselinePackage,
    [Parameter(Mandatory)][string]$UpgradePackage,
    [Parameter(Mandatory)][switch]$IsolatedDesktop
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')
Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
Initialize-TubiDesktopAutomation
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Read-Package([string]$Path) {
    $resolved = (Resolve-Path -LiteralPath $Path).Path
    $archive = [IO.Compression.ZipFile]::OpenRead($resolved)
    try {
        $manifestEntry = $archive.GetEntry('AppxManifest.xml')
        if (!$manifestEntry -or !$archive.GetEntry('AppxSignature.p7x')) {
            throw 'Use signed MSIX packages built for the isolated guest.'
        }
        $reader = [IO.StreamReader]::new($manifestEntry.Open())
        try { [xml]$manifest = $reader.ReadToEnd() } finally { $reader.Dispose() }
        $identity = $manifest.Package.Identity
        [pscustomobject]@{
            Path = $resolved
            Name = $identity.Name
            Publisher = $identity.Publisher
            Architecture = $identity.ProcessorArchitecture
            Version = [Version]$identity.Version
            AppId = $manifest.Package.Applications.Application.Id
        }
    }
    finally { $archive.Dispose() }
}

function Get-TestPackage($Expected) {
    $installed = @(Get-AppxPackage -Name $Expected.Name | Where-Object {
        $_.Publisher -eq $Expected.Publisher -and $_.Version -eq $Expected.Version -and
        $_.Architecture.ToString() -eq $Expected.Architecture
    })
    if ($installed.Count -ne 1) {
        throw "Expected an installed $($Expected.Architecture) package at version $($Expected.Version)."
    }
    return $installed[0]
}

function Start-TestPackage($Installed, [string]$AppId) {
    $executable = Join-Path $Installed.InstallLocation 'TubiDesk.Windows.exe'
    $null = Start-Process -FilePath 'explorer.exe' -ArgumentList "shell:AppsFolder\$($Installed.PackageFamilyName)!$AppId"
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    do {
        $app = Get-Process -Name 'TubiDesk.Windows' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $executable } | Select-Object -First 1
        if ($app) { return $app }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "The registered app $($Installed.PackageFullName) did not launch."
}

function Assert-TubiUpgradePair($baseline, $upgrade, [string]$arch) {
    if ($baseline.Name -ne 'Wessex.TubiDesk' -or $upgrade.Name -ne $baseline.Name -or
        $baseline.Publisher -ne $upgrade.Publisher -or $baseline.AppId -ne 'TubiDesk' -or $upgrade.AppId -ne $baseline.AppId -or
        $baseline.Architecture -ne $arch -or $upgrade.Architecture -ne $arch -or $upgrade.Version -le $baseline.Version) {
        throw "Use two signed Tubi Desk $arch packages with matching identities and an increasing version."
    }
}

$baseline = Read-Package $BaselinePackage
$upgrade = Read-Package $UpgradePackage
$nativeArch = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
if (!$nativeArch) { $nativeArch = $env:PROCESSOR_ARCHITECTURE }
$arch = switch ($nativeArch) { 'AMD64' { 'x64' } 'ARM64' { 'arm64' } default { throw "Unsupported host architecture $nativeArch." } }
Assert-TubiUpgradePair $baseline $upgrade $arch
if (Get-AppxPackage -Name $baseline.Name) {
    throw 'Use a disposable Windows user without an existing Tubi Desk installation.'
}

$app = $null
try {
    Add-AppxPackage -Path $baseline.Path
    $installed = Get-TestPackage $baseline
    $profile = Join-Path $env:LOCALAPPDATA "Packages\$($installed.PackageFamilyName)\LocalState"
    Initialize-TubiFixture $profile
    $app = Start-TestPackage $installed $baseline.AppId
    Test-TubiFixtureInWindow $app
    Stop-TubiSmokeApplication $app
    $app = $null
    $files = 'Library.json', 'Settings.json', 'ContinueWatching.json'
    $before = @{}
    foreach ($file in $files) { $before[$file] = (Get-FileHash -LiteralPath (Join-Path $profile $file)).Hash }

    Add-AppxPackage -Path $upgrade.Path
    $updated = Get-TestPackage $upgrade
    if ($updated.PackageFamilyName -ne $installed.PackageFamilyName) { throw 'The update changed the package family.' }
    foreach ($file in $files) {
        $hash = (Get-FileHash -LiteralPath (Join-Path $profile $file)).Hash
        if ($hash -ne $before[$file]) { throw "The upgrade did not preserve $file." }
    }
    $app = Start-TestPackage $updated $upgrade.AppId
    Test-TubiFixtureInWindow $app
    Write-Host "Installed $($baseline.Version) and upgraded to $($upgrade.Version) ($arch). The fixture remained readable."
}
finally {
    try { Stop-TubiSmokeApplication $app }
    finally {
        Get-AppxPackage -Name $baseline.Name | Where-Object {
            $_.Publisher -eq $baseline.Publisher -and ($_.Version -eq $baseline.Version -or $_.Version -eq $upgrade.Version)
        } | ForEach-Object { Remove-AppxPackage -Package $_.PackageFullName }
    }
}
if (Get-AppxPackage -Name $baseline.Name) { throw 'The disposable test package remained registered after cleanup.' }
Write-Host 'Uninstall passed.'
