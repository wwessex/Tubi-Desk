[CmdletBinding()]
param([ValidateSet('run', 'debug', 'verify')][string]$Mode = 'run')
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'The native WinUI app must be built and run on Windows.' }
$root = (Resolve-Path (Join-Path $PSScriptRoot '../Windows')).Path
$arch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()
if ($arch -notin @('x64', 'arm64')) { throw "Unsupported Windows architecture $arch." }
$platform = if ($arch -eq 'arm64') { 'ARM64' } else { 'x64' }
$project = Join-Path $root 'src/TubiDesk.Windows/TubiDesk.Windows.csproj'
$output = Join-Path $root "artifacts/dev-$arch"
$exe = Join-Path $output 'TubiDesk.Windows.exe'
Push-Location $root
try {
    if ($Mode -ne 'verify') {
        Get-Process -Name 'TubiDesk.Windows' -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $exe } | Stop-Process
    }
    dotnet publish $project -c Debug -r "win-$arch" -p:Platform=$platform -o $output
    if ($LASTEXITCODE -ne 0) { throw 'WinUI build failed.' }
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'The application executable was not produced.' }
    if ($Mode -ne 'verify') {
        $app = Start-Process -FilePath $exe -PassThru
        if ($Mode -eq 'debug') { Write-Host "Attach Visual Studio to process $($app.Id)." }
    }
}
finally { Pop-Location }
