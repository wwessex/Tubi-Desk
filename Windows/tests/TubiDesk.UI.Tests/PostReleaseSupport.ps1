function Assert-TubiReleaseChecksum([string]$Archive, [string]$Checksum, [string]$ApprovedSHA256) {
    $name = Split-Path -Leaf $Archive
    $entry = [regex]::Match(([string](Get-Content -LiteralPath $Checksum -Raw)).Trim(),
        '\A([a-fA-F0-9]{64})[ \t]+\*?([^\r\n]+)\z')
    if (!$entry.Success -or $entry.Groups[2].Value -cne $name) {
        throw "Expected a single SHA-256 entry for $name in the published checksum file."
    }
    $declared = $entry.Groups[1].Value
    if ($ApprovedSHA256 -and $declared -ne $ApprovedSHA256) {
        throw "The published checksum differs from the approved SHA-256 for $name."
    }
    $actual = (Get-FileHash -LiteralPath $Archive -Algorithm SHA256).Hash
    if ($actual -ne $declared) { throw "SHA-256 mismatch for $name." }
    return $actual.ToLowerInvariant()
}

function Get-TubiReleaseExecutableVersion([string]$Archive, [string]$Version, [ValidateSet('x64', 'arm64')][string]$Architecture) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $inspection = Join-Path (Split-Path -Parent $Archive) ([Guid]::NewGuid().ToString('N') + '.exe')
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $entries = @($zip.Entries | Where-Object FullName -eq 'TubiDesk.Windows.exe')
        if ($entries.Count -ne 1) {
            throw "Expected one TubiDesk.Windows.exe at the root of $Archive."
        }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0], $inspection)
        $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($inspection))
        try {
            if ($reader.BaseStream.Length -lt 64 -or $reader.ReadUInt16() -ne 0x5a4d) {
                throw "Expected a Windows executable in $Archive."
            }
            $reader.BaseStream.Position = 0x3c
            $header = $reader.ReadUInt32()
            if ($header -lt 64 -or $header -gt ($reader.BaseStream.Length - 6)) {
                throw "Invalid Windows executable header in $Archive."
            }
            $reader.BaseStream.Position = $header
            $machine = if ($Architecture -eq 'x64') { 0x8664 } else { 0xaa64 }
            if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $machine) {
                throw "The executable in $Archive does not match the native $Architecture guest."
            }
        }
        finally { $reader.Dispose() }

        $actual = (Get-Item -LiteralPath $inspection).VersionInfo.ProductVersion
        $pattern = '\A' + [regex]::Escape($Version) + '(?:\.0)?(?:\+[^\r\n]+)?\z'
        if ($actual -notmatch $pattern) {
            throw "Expected Tubi Desk $Version in $Archive. Found '$actual'."
        }
        return $actual
    }
    finally {
        $zip.Dispose()
        if (Test-Path -LiteralPath $inspection) { Remove-Item -LiteralPath $inspection }
    }
}

function Get-TubiProfileFingerprint([string]$Profile) {
    $hashes = foreach ($name in 'Library.json', 'Settings.json', 'ContinueWatching.json') {
        $path = Join-Path $Profile $name
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        } else { '-' }
    }
    return ($hashes -join ',')
}

function Assert-TubiProfileIdle {
    if (Get-Process -Name 'TubiDesk.Windows' -ErrorAction SilentlyContinue) {
        throw 'Close Tubi Desk in the isolated guest before moving its profile.'
    }
}

function Invoke-TubiPostReleaseProfile([string]$Profile, [string]$Run, $Checks, [scriptblock]$Test) {
    $root = Split-Path -Parent $Run
    $lock = Join-Path $root 'profile.lock'
    $backup = Join-Path $Run 'original-profile'
    try {
        $owner = [IO.File]::Open($lock, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    }
    catch [IO.IOException] {
        if (Test-Path -LiteralPath $lock) {
            throw "Another test owns $lock. Check its run directory before attempting recovery."
        }
        throw
    }
    $releaseLock = $true
    try {
        $entry = [Text.Encoding]::UTF8.GetBytes($Run)
        $owner.Write($entry, 0, $entry.Length)
        $owner.Flush()
        Assert-TubiProfileIdle
        $hadProfile = Test-Path -LiteralPath $Profile
        $before = Get-TubiProfileFingerprint $Profile
        if ($hadProfile) {
            [IO.Directory]::Move($Profile, $backup)
        } else {
            $null = New-Item -ItemType File -Path (Join-Path $Run 'no-original-profile')
        }
        $releaseLock = $false
        $created = $false
        try {
            $null = New-Item -ItemType Directory -Path $Profile
            $created = $true
            '{"Autoplay":false,"AutomaticallyRefreshImdb":false,"Language":"en-GB"}' |
                Set-Content -LiteralPath (Join-Path $Profile 'Settings.json') -Encoding ascii
            & $Test
        }
        finally {
            $Checks['Guest profile restoration'] = 'FAIL'
            Assert-TubiProfileIdle
            if ($created -and (Test-Path -LiteralPath $Profile)) {
                [IO.Directory]::Move($Profile, (Join-Path $Run 'test-profile'))
            }
            if ($hadProfile) { [IO.Directory]::Move($backup, $Profile) }
            if ((Test-Path -LiteralPath $Profile) -ne $hadProfile -or (Get-TubiProfileFingerprint $Profile) -ne $before) {
                throw "The restored profile differs from its pre-test state. Check $Run."
            }
            $releaseLock = $true
            $Checks['Guest profile restoration'] = 'PASS'
        }
    }
    finally {
        $owner.Dispose()
        if ($releaseLock) { Remove-Item -LiteralPath $lock }
    }
}
