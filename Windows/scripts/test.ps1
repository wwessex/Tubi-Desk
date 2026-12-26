[CmdletBinding()]
param([switch]$Audit, [string]$ParityResultsDirectory)
$ErrorActionPreference = 'Stop'
if ($ParityResultsDirectory) {
    if ($env:TUBI_DESK_LIVE_PUBLIC_SMOKE -eq '1') {
        throw 'Clear TUBI_DESK_LIVE_PUBLIC_SMOKE before collecting offline parity results.'
    }
    $ParityResultsDirectory = [IO.Path]::GetFullPath($ParityResultsDirectory, (Get-Location).Path)
    New-Item -ItemType Directory -Path $ParityResultsDirectory -Force | Out-Null
    $python = if ($IsWindows) { 'python' } else { 'python3' }
}
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$previousNoLogo = $env:DOTNET_NOLOGO
$previousPrintMaxStringLength = $env:XUNIT_PRINT_MAX_STRING_LENGTH
Push-Location $root
try {
    # SDK 10.0.100 needs these settings in the inherited environment for MTP.
    $env:DOTNET_NOLOGO = '1'
    if ($ParityResultsDirectory) {
        $env:XUNIT_PRINT_MAX_STRING_LENGTH = '0'
    }
    foreach ($suite in 'TubiDesk.Core.Tests', 'TubiDesk.Integration.Tests') {
        $project = "tests/$suite/$suite.csproj"
        $testArguments = @('test', '--project', $project, '--configuration', 'Release')
        if ($ParityResultsDirectory) {
            $results = (New-Item -ItemType Directory -Path (Join-Path $ParityResultsDirectory $suite)).FullName
            $discovery = Join-Path $results 'discovery.txt'
            $testArguments += '--no-ansi'
            & dotnet @testArguments --list-tests | Tee-Object -FilePath $discovery
            if ($LASTEXITCODE -ne 0) { throw "Test discovery failed for $suite." }
            $testArguments += @('--no-build', '--results-directory', $results, '--',
                '--report-trx', '--report-trx-filename', 'tests.trx')
        }
        & dotnet @testArguments
        if ($LASTEXITCODE -ne 0) { throw "Tests failed for $suite." }
        if ($ParityResultsDirectory) {
            & $python scripts/verify-test-parity.py $suite $discovery (Join-Path $results 'tests.trx')
            if ($LASTEXITCODE -ne 0) { throw "Test parity failed for $suite." }
        }
    }
    if ($Audit) {
        dotnet package list --project TubiDesk.Windows.sln --include-transitive --vulnerable --format json > audit.json
        if ($LASTEXITCODE -ne 0) { throw 'NuGet vulnerability scan failed.' }
        $report = Get-Content audit.json -Raw | ConvertFrom-Json
        if (!$report.projects -or $report.problems) { throw 'NuGet did not return a complete audit.' }
        $vulnerable = foreach ($project in $report.projects) {
            foreach ($framework in $project.frameworks) {
                @($framework.topLevelPackages) + @($framework.transitivePackages) |
                    Where-Object { $_ -and $_.vulnerabilities.Count -gt 0 }
            }
        }
        if ($vulnerable) {
            $vulnerable | ConvertTo-Json -Depth 10 | Write-Host
            throw 'Review the reported vulnerable dependencies before packaging.'
        }
    }
}
finally {
    $env:DOTNET_NOLOGO = $previousNoLogo
    $env:XUNIT_PRINT_MAX_STRING_LENGTH = $previousPrintMaxStringLength
    Pop-Location
}
