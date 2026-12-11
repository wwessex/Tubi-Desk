[CmdletBinding()]
param([switch]$Audit)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Push-Location $root
try {
    foreach ($project in @('tests/TubiDesk.Core.Tests', 'tests/TubiDesk.Integration.Tests')) {
        dotnet test $project --configuration Release --nologo
        if ($LASTEXITCODE -ne 0) { throw "Tests failed for $project." }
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
finally { Pop-Location }
