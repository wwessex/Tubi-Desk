$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'PostReleaseSupport.ps1')

function Assert-Failure([string]$Message, [scriptblock]$Test) {
    try { & $Test }
    catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected a failure containing '$Message'."
}

$root = Join-Path ([IO.Path]::GetTempPath()) ("tubi-post-release-tests-" + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $root
try {
    $name = 'Tubi-Desk-1.18.2-windows-arm64.zip'
    $archive = Join-Path $root $name
    $checksum = "$archive.sha256"
    Set-Content -LiteralPath $archive -Value 'Fixture archive bytes' -Encoding ascii
    $hash = (Get-FileHash -LiteralPath $archive).Hash
    Set-Content -LiteralPath $checksum -Value "$hash  $name" -Encoding ascii
    if ((Assert-TubiReleaseChecksum $archive $checksum $hash) -cne $hash.ToLowerInvariant()) {
        throw 'The valid checksum was rejected.'
    }
    Assert-Failure 'differs from the approved SHA-256' { Assert-TubiReleaseChecksum $archive $checksum ('0' * 64) }
    Add-Content -LiteralPath $archive -Value 'Tampered bytes' -Encoding ascii
    Assert-Failure 'SHA-256 mismatch' { Assert-TubiReleaseChecksum $archive $checksum }
    Set-Content -LiteralPath $checksum -Value "$hash  another.zip" -Encoding ascii
    Assert-Failure 'single SHA-256 entry' { Assert-TubiReleaseChecksum $archive $checksum }
    Set-Content -LiteralPath $checksum -Value @("$hash  $name", "$hash  another.zip") -Encoding ascii
    Assert-Failure 'single SHA-256 entry' { Assert-TubiReleaseChecksum $archive $checksum }
    Write-Host 'Checksum verification rejects altered content, names, extra entries and approved hashes.'

    $arch = switch ($env:PROCESSOR_ARCHITECTURE) {
        'AMD64' { 'x64' }
        'ARM64' { 'arm64' }
        default { throw 'Run the executable checks with native Windows PowerShell on x64 or ARM64.' }
    }
    $otherArch = if ($arch -eq 'x64') { 'arm64' } else { 'x64' }
    $wrongArchive = Join-Path $root 'wrong-executable.zip'
    $textFixture = Join-Path $root 'fixture.txt'
    Set-Content -LiteralPath $textFixture -Value 'The archive has no executable.'
    Compress-Archive -LiteralPath $textFixture -DestinationPath $wrongArchive
    $digest = (Get-FileHash -LiteralPath $wrongArchive -Algorithm SHA256).Hash
    $sidecar = "$wrongArchive.sha256"
    Set-Content -LiteralPath $sidecar -Value "$digest  wrong-executable.zip" -Encoding ascii
    $null = Assert-TubiReleaseChecksum $wrongArchive $sidecar
    Assert-Failure 'Expected one TubiDesk.Windows.exe' { Get-TubiReleaseExecutableVersion $wrongArchive '1.18.2' $arch }

    $exe = Join-Path $root 'TubiDesk.Windows.exe'
    Copy-Item -LiteralPath (Join-Path $PSHOME 'powershell.exe') -Destination $exe
    Compress-Archive -LiteralPath $exe -DestinationPath $wrongArchive -Force
    Assert-Failure "does not match the native $otherArch guest" { Get-TubiReleaseExecutableVersion $wrongArchive '1.18.2' $otherArch }
    Assert-Failure 'Expected Tubi Desk 1.18.2' { Get-TubiReleaseExecutableVersion $wrongArchive '1.18.2' $arch }
    Write-Host 'Executable verification rejects a correctly hashed ZIP without an app, a mismatched PE machine and a mismatched version.'

    $fixtureProfile = Join-Path $root 'TubiDesk'
    $run = Join-Path $root 'absent'
    $null = New-Item -ItemType Directory -Path $run
    $checks = @{}
    Invoke-TubiPostReleaseProfile $fixtureProfile $run $checks {
        if (!(Test-Path -LiteralPath (Join-Path $fixtureProfile 'Settings.json'))) {
            throw 'Expected temporary guest settings.'
        }
    }
    if ((Test-Path -LiteralPath $fixtureProfile) -or $checks['Guest profile restoration'] -ne 'PASS') {
        throw 'The initially absent profile was not restored.'
    }

    $run = Join-Path $root 'existing'
    $null = New-Item -ItemType Directory -Path $run, $fixtureProfile
    $library = Join-Path $fixtureProfile 'Library.json'
    Set-Content -LiteralPath $library -Value '{"titles":[]}' -Encoding ascii
    $before = Get-TubiProfileFingerprint $fixtureProfile
    $checks = @{}
    Assert-Failure 'Simulated update failure' {
        Invoke-TubiPostReleaseProfile $fixtureProfile $run $checks {
            Set-Content -LiteralPath $library -Value 'Temporary library bytes' -Encoding ascii
            throw 'Simulated update failure'
        }
    }
    if ((Get-TubiProfileFingerprint $fixtureProfile) -ne $before -or $checks['Guest profile restoration'] -ne 'PASS') {
        throw 'The original guest files did not survive the update failure.'
    }

    $lock = Join-Path $root 'profile.lock'
    Set-Content -LiteralPath $lock -Value 'Previous test owner' -Encoding ascii
    Assert-Failure 'Another test owns' { Invoke-TubiPostReleaseProfile $fixtureProfile $run @{} { throw 'Profile test ran while locked.' } }
    if ((Get-Content -LiteralPath $lock) -ne 'Previous test owner' -or (Get-TubiProfileFingerprint $fixtureProfile) -ne $before) {
        throw 'A test changed the existing profile or lock while another run owned it.'
    }
    Remove-Item -LiteralPath $lock

    $run = Join-Path $root 'blocked-restoration'
    $null = New-Item -ItemType Directory -Path $run
    $checks = @{}
    $restoreFailed = $false
    try {
        Invoke-TubiPostReleaseProfile $fixtureProfile $run $checks {
            $null = New-Item -ItemType Directory -Path (Join-Path $run 'test-profile')
        }
    }
    catch { $restoreFailed = $true }
    $backup = Join-Path $run 'original-profile'
    if (!$restoreFailed -or $checks['Guest profile restoration'] -ne 'FAIL' -or
        (Get-TubiProfileFingerprint $backup) -ne $before -or
        (Get-Content -LiteralPath $lock) -ne $run) {
        throw 'An interrupted restoration did not preserve the original files and their lock.'
    }
    Write-Host 'Profile restoration passed for a fresh profile and a simulated update failure. Recovery data survived a blocked restore.'
}
finally { Remove-Item -LiteralPath $root -Recurse -Force }
