[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string]$Architecture,
    [string]$OutputDirectory,
    [string]$CertificateThumbprint,
    [ValidateSet('MSIX', 'PortableZip')][string]$Format = 'MSIX'
)
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Run this command on Windows with the .NET 10 SDK.' }
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (!$OutputDirectory) { $OutputDirectory = Join-Path $root "artifacts/$Architecture" }
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path $OutputDirectory) {
    if (Get-ChildItem $OutputDirectory -Force | Select-Object -First 1) {
        throw 'Use an empty output directory to keep packages and checksums from different builds separate.'
    }
}
New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
$dotnet = (Get-Command dotnet.exe -CommandType Application -ErrorAction SilentlyContinue).Source
if (!$dotnet) { $dotnet = Join-Path $env:ProgramFiles 'dotnet/dotnet.exe' }
if (!(Test-Path -LiteralPath $dotnet -PathType Leaf)) { throw 'Install the .NET 10 SDK.' }
$project = Join-Path $root 'src/TubiDesk.Windows/TubiDesk.Windows.csproj'
$manifest = Join-Path (Split-Path $project) 'Package.appxmanifest'
[xml]$identity = Get-Content $manifest -Raw
$version = ([Version]$identity.Package.Identity.Version).ToString(3)
$base = "Tubi-Desk-$version-windows-$Architecture"
$platform = if ($Architecture -eq 'arm64') { 'ARM64' } else { 'x64' }

function Assert-DependencyNotices([System.IO.Compression.ZipArchive]$Archive) {
    foreach ($path in 'dotnet/LICENSE.txt', 'dotnet/THIRD-PARTY-NOTICES.txt', 'WebView2/LICENSE.txt',
        'WebView2/NOTICE.txt', 'WindowsAppSDK/LICENSE.txt', 'WindowsAppSDK/NOTICE.txt') {
        $entry = $Archive.GetEntry("ThirdPartyNotices/$path")
        if (!$entry -or $entry.Length -eq 0) { throw "The archive is missing the dependency notice ThirdPartyNotices/$path." }
    }
}

if ($Format -eq 'PortableZip') {
    if ($CertificateThumbprint) { throw 'CertificateThumbprint applies to MSIX signing.' }
    $published = Join-Path $OutputDirectory 'publish'
    $publishArguments = @('publish', $project, '-c', 'Release', '-r', "win-$Architecture",
        "-p:Platform=$platform", '-p:WindowsPackageType=None', '--self-contained', 'true', '-o', $published)
    if ($Architecture -eq 'x64') { $publishArguments += '-p:PublishReadyToRun=true' }
    Push-Location $root
    try {
        & $dotnet @publishArguments
        if ($LASTEXITCODE -ne 0) { throw 'Portable WinUI build failed.' }
    } finally { Pop-Location }
    foreach ($file in 'TubiDesk.Windows.exe', 'TubiDesk.Windows.pri', 'Microsoft.UI.Xaml.dll', 'coreclr.dll',
        'Browser/TrailerAvailability.js', 'Browser/Playback.js', 'Assets/TubiDesk.ico',
        'LICENSE.txt', 'THIRD-PARTY-NOTICES.txt') {
        if (!(Test-Path -LiteralPath (Join-Path $published $file) -PathType Leaf)) {
            throw "Published Windows build is missing $file."
        }
    }
    $archivePath = Join-Path $OutputDirectory "$base.zip"
    [System.IO.Compression.ZipFile]::CreateFromDirectory($published, $archivePath)
    $archive = [System.IO.Compression.ZipFile]::OpenRead($archivePath)
    try { Assert-DependencyNotices $archive } finally { $archive.Dispose() }
    $hash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    "$hash  $base.zip" | Set-Content -Encoding ascii (Join-Path $OutputDirectory "$base.zip.sha256")
    Write-Host "Portable archive and checksum written to $OutputDirectory."
    return
}

$stage = Join-Path $OutputDirectory 'build'
$sign = if ($CertificateThumbprint) { 'true' } else { 'false' }
$arguments = @($project, '/restore', '/m', '/p:Configuration=Release', "/p:Platform=$platform",
    "/p:RuntimeIdentifier=win-$Architecture", '/p:BuildMsix=true', '/p:GenerateAppxPackageOnBuild=true',
    '/p:UapAppxPackageBuildMode=SideloadOnly', '/p:AppxBundle=Never', "/p:AppxPackageSigningEnabled=$sign",
    "/p:AppxPackageDir=$stage/")
if ($CertificateThumbprint) {
    $arguments += "/p:PackageCertificateThumbprint=$CertificateThumbprint"
}
Push-Location $root
try {
    & $dotnet msbuild @arguments
    if ($LASTEXITCODE -ne 0) { throw 'MSIX build failed.' }
    if ($CertificateThumbprint) {
        $signtool = & $dotnet msbuild $project /nologo "/p:Platform=$platform" "/p:RuntimeIdentifier=win-$Architecture" /p:BuildMsix=true -getProperty:SignAppxPackageExeFullPath
        if ($LASTEXITCODE -ne 0 -or $signtool -isnot [string] -or !(Test-Path -LiteralPath $signtool -PathType Leaf)) {
            throw 'The Windows SDK signing verification tool was not found.'
        }
    }
}
finally { Pop-Location }

$files = @(Get-ChildItem -Path $stage -Recurse -Filter '*.msix' -File | Where-Object { $_.Name -notlike '*Microsoft*' })
if ($files.Count -ne 1) { throw "Expected one application MSIX, found $($files.Count)." }
$package = Join-Path $OutputDirectory "$base.msix"
Copy-Item $files[0].FullName $package
$archive = [System.IO.Compression.ZipFile]::OpenRead($package)
try {
    Assert-DependencyNotices $archive
    $entry = $archive.GetEntry('AppxManifest.xml')
    if (!$entry -or !$archive.GetEntry('AppxBlockMap.xml') -or !$archive.GetEntry('TubiDesk.Windows.exe') -or
        !$archive.GetEntry('LICENSE.txt') -or !$archive.GetEntry('THIRD-PARTY-NOTICES.txt') -or
        !$archive.GetEntry('Browser/Playback.js') -or !$archive.GetEntry('Browser/TrailerAvailability.js') -or
        !$archive.GetEntry('resources.pri')) {
        throw 'The package is missing required files.'
    }
    $reader = [System.IO.StreamReader]::new($entry.Open())
    try { [xml]$packaged = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ($packaged.Package.Identity.ProcessorArchitecture -ne $Architecture -or
        $packaged.Package.Identity.Version -ne $identity.Package.Identity.Version -or
        $packaged.Package.Identity.Name -ne $identity.Package.Identity.Name -or
        $packaged.Package.Identity.Publisher -ne $identity.Package.Identity.Publisher) {
        throw 'The package identity or architecture does not match the build.'
    }
    if ($CertificateThumbprint -and !$archive.GetEntry('AppxSignature.p7x')) {
        throw 'The requested signed package has no signature.'
    }
}
finally { $archive.Dispose() }
if ($CertificateThumbprint) {
    & $signtool verify /pa $package
    if ($LASTEXITCODE -ne 0) { throw 'The package signature failed trust verification.' }
}
$hash = (Get-FileHash -Path $package -Algorithm SHA256).Hash.ToLowerInvariant()
"$hash  $base.msix" | Set-Content -Encoding ascii (Join-Path $OutputDirectory "$base.msix.sha256")
Write-Host "Package and checksum written to $OutputDirectory."
