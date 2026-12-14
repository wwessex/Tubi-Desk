function Assert-IsolatedWindowsDesktop([bool]$Isolated) {
    if ($env:OS -ne 'Windows_NT' -or !$Isolated -or ![Environment]::UserInteractive) {
        throw 'Run only in an isolated interactive Windows desktop.'
    }
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        throw 'Run with powershell.exe -Sta so keyboard and UI Automation calls use the desktop thread.'
    }
}

function Initialize-TubiDesktopAutomation {
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, Microsoft.VisualBasic
}

function Wait-TubiApplicationWindow([Diagnostics.Process]$Application, [int]$TimeoutSeconds = 30) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $Application.Refresh()
        if ($Application.HasExited) { throw "Tubi Desk exited with code $($Application.ExitCode) before creating a window." }
        if ($Application.MainWindowHandle -ne [IntPtr]::Zero) {
            return [System.Windows.Automation.AutomationElement]::FromHandle($Application.MainWindowHandle)
        }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Tubi Desk did not create a window within $TimeoutSeconds seconds."
}

function Wait-TubiElement($Window, [string]$Value, [switch]$ByName, [string]$ExpectedName, [int]$TimeoutSeconds = 20) {
    $property = if ($ByName) {
        [System.Windows.Automation.AutomationElement]::NameProperty
    } else {
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty
    }
    $condition = [System.Windows.Automation.PropertyCondition]::new($property, $Value)
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        $element = $Window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $condition)
        if ($element -and !$element.Current.IsOffscreen -and (!$ExpectedName -or $element.Current.Name -eq $ExpectedName)) {
            return $element
        }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "The visible UI Automation element '$Value' was not found."
}

function Test-TubiFixtureInWindow([Diagnostics.Process]$Application) {
    $window = Wait-TubiApplicationWindow $Application
    $null = Wait-TubiElement $window 'Browse Tubi' -ByName
    $null = Wait-TubiElement $window 'Film Night' -ByName
    [Microsoft.VisualBasic.Interaction]::AppActivate($Application.Id)
    (Wait-TubiElement $window 'Navigation.Watchlist').SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null = Wait-TubiElement $window 'Filter Titles' -ByName
    $film = Wait-TubiElement $window 'DeskRow.movies/12345'
    if (!$film.Current.IsEnabled -or !$film.Current.Name.StartsWith('Fixture Film (1998)', [StringComparison]::Ordinal)) {
        throw 'The accessible Watchlist film did not match the fixture.'
    }
    (Wait-TubiElement $window 'Navigation.Queue').SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null = Wait-TubiElement $window 'Open Next' -ByName
    $queuedFilm = Wait-TubiElement $window 'DeskRow.movies/12345'
    if (!$queuedFilm.Current.IsEnabled) { throw 'The queued fixture film is unavailable.' }

    (Wait-TubiElement $window 'Navigation.Continue').SetFocus()
    [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    $null = Wait-TubiElement $window 'DeskPageHeading' -ExpectedName 'Continue Watching'
    $resumeFilm = Wait-TubiElement $window 'DeskRow.movies/12345'
    if (!$resumeFilm.Current.IsEnabled -or !$resumeFilm.Current.Name.Contains('remaining')) {
        throw 'The accessible Continue Watching row did not show the fixture position.'
    }
}

function Stop-TubiSmokeApplication([Diagnostics.Process]$Application, [int]$TimeoutSeconds = 5) {
    if ($Application -and !$Application.HasExited) {
        $null = $Application.CloseMainWindow()
        if (!$Application.WaitForExit($TimeoutSeconds * 1000)) {
            $Application.Kill()
            $null = $Application.WaitForExit(5000)
            throw 'Tubi Desk did not close normally.'
        }
    }
}

function Initialize-TubiFixture([string]$Profile) {
    foreach ($file in 'Library.json', 'Settings.json', 'ContinueWatching.json') {
        if (Test-Path -LiteralPath (Join-Path $Profile $file)) { throw "The profile already contains $file." }
    }
    $null = New-Item -ItemType Directory -Path $Profile -Force
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../../../Shared/TestFixtures/Library/macos-v3.json') -Destination (Join-Path $Profile 'Library.json')
    '{"Autoplay":false,"AutomaticallyRefreshImdb":false,"Language":"en-GB"}' |
        Set-Content (Join-Path $Profile 'Settings.json') -Encoding ascii
    '[{"Url":"https://tubitv.com/en-gb/movies/12345/fixture-film","Name":"Fixture Film","ReleaseYear":1998,"Seconds":127,"Duration":5401}]' |
        Set-Content (Join-Path $Profile 'ContinueWatching.json') -Encoding ascii
}
