function Initialize-TubiReleaseBrowserAutomation {
    if (!('TubiReleaseBrowser.NativeMethods' -as [type])) {
        Add-Type -Namespace TubiReleaseBrowser -Name NativeMethods -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern System.IntPtr GetForegroundWindow();
'@
    }
}

function Get-TubiBrowserAddress($Window, [switch]$AllowEditing) {
    $uia = [System.Windows.Automation.AutomationElement]
    $scope = [System.Windows.Automation.TreeScope]::Descendants
    foreach ($label in 'Address and search bar', 'Search or enter address', 'Search with Google or enter address') {
        $condition = [System.Windows.Automation.PropertyCondition]::new($uia::NameProperty, $label)
        foreach ($bar in $Window.FindAll($scope, $condition)) {
            $pattern = $null
            if ($bar.Current.ControlType -ne [System.Windows.Automation.ControlType]::Edit -or
                $bar.Current.IsOffscreen -or !$bar.Current.IsEnabled -or
                (!$AllowEditing -and $bar.Current.HasKeyboardFocus) -or
                !$bar.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$pattern)) { continue }
            $address = $pattern.Current.Value.Trim()
            if ($address -clike 'github.com/*') { $address = "https://$address" }
            return $address
        }
    }
}

function Find-TubiOpenReleaseAddress([string]$URL) {
    $uia = [System.Windows.Automation.AutomationElement]
    $browsers = @(Get-Process -Name msedge,chrome,firefox -ErrorAction SilentlyContinue)
    if (!$browsers) { return }
    foreach ($window in $uia::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children,
            [System.Windows.Automation.Condition]::TrueCondition)) {
        try {
            if (!$window.Current.IsOffscreen -and $window.Current.ProcessId -in $browsers.Id -and
                (Get-TubiBrowserAddress $window -AllowEditing) -ceq $URL) { return $true }
        }
        catch [System.Windows.Automation.ElementNotAvailableException] {}
    }
}

function Find-TubiRenderedRelease([string]$URL, [string]$Tag) {
    $uia = [System.Windows.Automation.AutomationElement]
    $scope = [System.Windows.Automation.TreeScope]::Descendants
    $handle = [TubiReleaseBrowser.NativeMethods]::GetForegroundWindow()
    if ($handle -eq [IntPtr]::Zero) { return }
    try {
        $window = $uia::FromHandle($handle)
        $browser = Get-Process -Id $window.Current.ProcessId -ErrorAction SilentlyContinue
        if ($browser.ProcessName -notin 'msedge', 'chrome', 'firefox' -or
            (Get-TubiBrowserAddress $window) -cne $URL) { return }

        $types = [System.Windows.Automation.ControlType]
        $documentType = [System.Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $types::Document)
        $tagLink = [System.Windows.Automation.AndCondition]::new(
            [System.Windows.Automation.PropertyCondition]::new($uia::ControlTypeProperty, $types::Hyperlink),
            [System.Windows.Automation.PropertyCondition]::new($uia::NameProperty, $Tag))
        foreach ($document in $window.FindAll($scope, $documentType)) {
            if ($document.Current.IsOffscreen) { continue }
            foreach ($link in $document.FindAll($scope, $tagLink)) {
                if (!$link.Current.IsOffscreen -and [TubiReleaseBrowser.NativeMethods]::GetForegroundWindow() -eq $handle -and
                    (Get-TubiBrowserAddress $window) -ceq $URL) {
                    return [pscustomobject]@{ browser = $browser.ProcessName; url = $URL; tag = $link.Current.Name }
                }
            }
        }
    }
    catch [System.Windows.Automation.ElementNotAvailableException] {}
}
