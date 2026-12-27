[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$GuestComputerName,
    [Parameter(Mandatory)][switch]$IsolatedDesktop,
    [ValidateRange(30, 600)][int]$StartupTimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'DesktopSmoke.ps1')
. (Join-Path $PSScriptRoot 'EpisodeSmokeBrowser.ps1')
. (Join-Path $PSScriptRoot 'PostReleaseSupport.ps1')

function Wait-TubiCaptionFixture($Browser, $Application, [scriptblock]$Condition, [string]$Failure,
                                [int]$TimeoutSeconds = 45, [int]$StableGeometryMilliseconds = 0) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $previousGeometry = $null
    $stableSince = 0
    do {
        if ($Application.HasExited) { throw 'Tubi Desk exited during the caption fixture.' }
        $sample = Invoke-TubiSmokeBrowser $Browser 'Runtime.evaluate' @{
            expression = '({ url: location.href, fixture: window.theatreCaptionFixture?.() ?? null })'
            returnByValue = $true
        }
        if ($sample.exceptionDetails) { throw 'WebView2 could not read the caption fixture.' }
        $page = $sample.result.value
        $state = $page.fixture
        if ($page.url -ceq $address -and $state -and (& $Condition $state)) {
            if (!$StableGeometryMilliseconds) { return $state }
            $geometry = '{0},{1},{2},{3},{4}' -f $state.viewportRevision, $state.width, $state.height,
                $state.closeFromRight, $state.closeFromBottom
            $now = $timer.ElapsedMilliseconds
            if ($geometry -cne $previousGeometry) {
                $previousGeometry = $geometry
                $stableSince = $now
            } elseif ($now - $stableSince -ge $StableGeometryMilliseconds) {
                return $state
            }
        } else {
            $previousGeometry = $null
        }
        Start-Sleep -Milliseconds 200
    } while ($timer.Elapsed.TotalSeconds -lt $TimeoutSeconds)
    throw "$Failure Last browser state: $($page | ConvertTo-Json -Compress)"
}

function Invoke-TubiCaptionMenu($Window, [string]$MenuName, [string]$ItemName) {
    $menu = Wait-TubiElement $Window $MenuName -ByName
    $pattern = $null
    if ($menu.TryGetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern, [ref]$pattern)) {
        $pattern.Expand()
    } elseif ($menu.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
        $pattern.Invoke()
    } else {
        $menu.SetFocus()
        [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    }
    (Wait-TubiElement $Window $ItemName -ByName).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}

function Start-TubiCaptionSmokeApp([int]$Port) {
    $previousArguments = $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS
    $previousProfile = $env:TUBI_DESK_TEST_PROFILE
    $previousWebViewProfile = $env:WEBVIEW2_USER_DATA_FOLDER
    try {
        $env:TUBI_DESK_TEST_PROFILE = $null
        $env:WEBVIEW2_USER_DATA_FOLDER = Join-Path $run 'WebView2'
        $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = "--remote-debugging-port=$Port --remote-debugging-address=127.0.0.1"
        Start-Process -FilePath $Executable -WorkingDirectory (Split-Path -Parent $Executable) -PassThru
    }
    finally {
        $env:WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS = $previousArguments
        $env:TUBI_DESK_TEST_PROFILE = $previousProfile
        $env:WEBVIEW2_USER_DATA_FOLDER = $previousWebViewProfile
    }
}

Assert-IsolatedWindowsDesktop ([bool]$IsolatedDesktop)
if ($env:COMPUTERNAME -ne $GuestComputerName) { throw "Run in the named isolated guest '$GuestComputerName'." }
Initialize-TubiDesktopAutomation
Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;

public static class TubiCaptionPointer
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    private struct Point { public int X, Y; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool GetClientRect(IntPtr window, out Rect bounds);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool ClientToScreen(IntPtr window, ref Point point);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetPhysicalCursorPos(int x, int y);

    [DllImport("user32.dll")]
    private static extern void mouse_event(uint flags, uint x, uint y, uint data, UIntPtr extraInfo);

    public static void ClickFromBottomRight(IntPtr window, double fromRight, double fromBottom)
    {
        var originalContext = SetThreadDpiAwarenessContext(new IntPtr(-4)); // Per-monitor aware v2.
        if (originalContext == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error());
        try
        {
            Rect bounds;
            if (!GetClientRect(window, out bounds)) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (!(fromRight > 0 && fromRight < bounds.Right && fromBottom > 0 && fromBottom < bounds.Bottom))
                throw new InvalidOperationException("The caption button is outside the app client area.");
            var point = new Point
            {
                X = bounds.Right - (int)Math.Round(fromRight), Y = bounds.Bottom - (int)Math.Round(fromBottom)
            };
            if (!ClientToScreen(window, ref point) || !SetPhysicalCursorPos(point.X, point.Y))
                throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        finally { SetThreadDpiAwarenessContext(originalContext); }
        mouse_event(0x0002, 0, 0, 0, UIntPtr.Zero);
        Thread.Sleep(100);
        mouse_event(0x0004, 0, 0, 0, UIntPtr.Zero);
    }
}
'@

$Executable = (Resolve-Path -LiteralPath $Executable).Path
$local = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
$profile = Join-Path $local 'TubiDesk'
$run = Join-Path (Join-Path $local 'TubiDeskPostReleaseSmoke') ('TheatreCaption-' + [Guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $run -Force
$checks = [ordered]@{ 'Guest profile restoration' = 'NOT RUN' }
$address = 'https://tubitv.com/tv-shows/12345/s01-e01-theatre-caption-fixture'
$fixture = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'TheatreCaptionPlayer.html') -Raw

try {
    Invoke-TubiPostReleaseProfile $profile $run $checks {
        $settingsPath = Join-Path $profile 'Settings.json'
        $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
        $settings | Add-Member -NotePropertyName Bounds -NotePropertyValue @{
            X = 20; Y = 20; Width = 640; Height = 640; Maximised = $false
        }
        $settings | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding ascii

        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try { $port = $listener.LocalEndpoint.Port }
        finally { $listener.Stop() }

        $application = $null
        $browser = $null
        try {
            $application = Start-TubiCaptionSmokeApp $port
            $window = Wait-TubiApplicationWindow $application -TimeoutSeconds $StartupTimeoutSeconds
            $browse = Wait-TubiElement $window 'Browse Tubi' -ByName -TimeoutSeconds $StartupTimeoutSeconds
            $browse.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            $browser = Open-TubiSmokeBrowser $application $port $StartupTimeoutSeconds
            $null = Invoke-TubiSmokeBrowser $browser 'Fetch.enable' @{
                patterns = @(@{ urlPattern = $address; resourceType = 'Document' })
            }
            $null = [Microsoft.VisualBasic.Interaction]::AppActivate($application.Id)
            Invoke-TubiCaptionMenu $window 'File' ('Open Tubi Link' + [char]0x2026)
            (Wait-TubiElement $window 'Tubi Link' -ByName).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($address)
            (Wait-TubiElement $window 'OK' -ByName).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
            Complete-TubiEpisodeFixture $browser $address $fixture $StartupTimeoutSeconds
            $browsing = Wait-TubiCaptionFixture $browser $application { param($state) !$state.theatre } 'The caption fixture did not load.'

            Invoke-TubiCaptionMenu $window 'Playback' 'Theatre Mode'
            $null = Wait-TubiCaptionFixture $browser $application {
                param($state) $state.theatre -and $state.width -le 720 -and $state.height -gt $browsing.height
            } 'The fixture did not enter Theatre Mode at a compact width.'

            $null = Invoke-TubiSmokeBrowser $browser 'Runtime.evaluate' @{
                expression = "document.querySelector('#captions').click()"
            }
            $settleMilliseconds = 1000
            $opened = Wait-TubiCaptionFixture $browser $application {
                param($state)
                $state.theatre -and $state.drawerOpen -and $state.trustedCloses -eq 0 `
                    -and $state.width -le 720 -and $state.height -gt $browsing.height
            } 'The open caption drawer did not settle in the compact Theatre Mode viewport.' `
                -StableGeometryMilliseconds $settleMilliseconds
            # The Theatre WebView fills the bottom-right of the client area. Send the click
            # through the desktop so the native Restore Window button can intercept it.
            Write-Host "Theatre Mode viewport and close button stayed stable for at least $settleMilliseconds ms."
            Write-Host "Clicking the compact caption drawer close button at $($opened.width) x $($opened.height) CSS pixels."
            [TubiCaptionPointer]::ClickFromBottomRight($application.MainWindowHandle,
                $opened.closeFromRight, $opened.closeFromBottom)
            $result = Wait-TubiCaptionFixture $browser $application {
                param($state) !$state.theatre -or (!$state.drawerOpen -and $state.trustedCloses -eq 1)
            } 'The desktop click did not close the compact caption drawer.'
            if (!$result.theatre) { throw 'Clicking the compact caption drawer close button exited Theatre Mode.' }
            Write-Host "PASS: The compact caption drawer closed at $($opened.width) CSS pixels and Theatre Mode stayed active."
        }
        finally {
            if ($browser) { $browser.Socket.Dispose() }
            Stop-TubiSmokeApplication $application -TimeoutSeconds 60
        }
    }
}
finally {
    Write-Host "Guest profile restoration: $($checks['Guest profile restoration'])"
    Write-Host "Run directory: $run"
}
