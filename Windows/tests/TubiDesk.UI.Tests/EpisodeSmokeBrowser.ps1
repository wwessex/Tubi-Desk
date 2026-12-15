# The test controls only the WebView2 instance launched with its private loopback port.
function Open-TubiSmokeBrowser([Diagnostics.Process]$Application, [int]$Port, [int]$TimeoutSeconds) {
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    do {
        if ($Application.HasExited) { throw 'Tubi Desk exited while opening WebView2.' }
        try { $pages = Invoke-RestMethod "http://127.0.0.1:$Port/json/list" -TimeoutSec 3 }
        catch [Net.WebException] { $pages = @() }
        $page = $pages | Where-Object { $_.type -eq 'page' -and $_.webSocketDebuggerUrl } | Select-Object -First 1
        if ($page) {
            $address = [Uri]$page.webSocketDebuggerUrl
            if ($address.Scheme -ne 'ws' -or $address.Host -ne '127.0.0.1' -or $address.Port -ne $Port) {
                throw 'WebView2 returned an unexpected debugging address.'
            }
            $socket = [Net.WebSockets.ClientWebSocket]::new()
            $timeout = [Threading.CancellationTokenSource]::new(15000)
            try {
                $null = $socket.ConnectAsync($address, $timeout.Token).GetAwaiter().GetResult()
                return @{ Socket = $socket; NextId = 0 }
            }
            catch { $socket.Dispose(); throw }
            finally { $timeout.Dispose() }
        }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'WebView2 did not expose its loopback test target.'
}

function Receive-TubiSmokeBrowser($Browser, [Threading.CancellationToken]$Token) {
    $buffer = [ArraySegment[byte]]::new([byte[]]::new(8192))
    $bytes = [IO.MemoryStream]::new()
    try {
        do {
            $chunk = $Browser.Socket.ReceiveAsync($buffer, $Token).GetAwaiter().GetResult()
            if ($chunk.MessageType -ne [Net.WebSockets.WebSocketMessageType]::Text) {
                throw 'WebView2 closed the test connection.'
            }
            $bytes.Write($buffer.Array, 0, $chunk.Count)
            if ($bytes.Length -gt 1MB) { throw 'WebView2 test response exceeded 1 MiB.' }
        } until ($chunk.EndOfMessage)
        return [Text.Encoding]::UTF8.GetString($bytes.ToArray()) | ConvertFrom-Json
    }
    finally { $bytes.Dispose() }
}

function Invoke-TubiSmokeBrowser($Browser, [string]$Method, [hashtable]$Parameters = @{}) {
    $id = ++$Browser.NextId
    $json = @{ id = $id; method = $Method; params = $Parameters } | ConvertTo-Json -Compress -Depth 8
    $bytes = [ArraySegment[byte]]::new([Text.Encoding]::UTF8.GetBytes($json))
    $timeout = [Threading.CancellationTokenSource]::new(30000)
    try {
        $null = $Browser.Socket.SendAsync($bytes, [Net.WebSockets.WebSocketMessageType]::Text, $true, $timeout.Token).GetAwaiter().GetResult()
        do { $response = Receive-TubiSmokeBrowser $Browser $timeout.Token } until ($response.id -eq $id)
        if ($response.error) { throw "WebView2 ${Method} failed. $($response.error.message)" }
        return $response.result
    }
    finally { $timeout.Dispose() }
}

function Complete-TubiEpisodeFixture($Browser, [string]$Address, [string]$Body, [int]$TimeoutSeconds) {
    $timeout = [Threading.CancellationTokenSource]::new([TimeSpan]::FromSeconds($TimeoutSeconds))
    try {
        do { $event = Receive-TubiSmokeBrowser $Browser $timeout.Token } until ($event.method -eq 'Fetch.requestPaused')
        if ($event.params.request.url -cne $Address -or $event.params.resourceType -ne 'Document') {
            throw 'The fixture intercepted an unexpected WebView2 request.'
        }
        $null = Invoke-TubiSmokeBrowser $Browser 'Fetch.fulfillRequest' @{
            requestId = $event.params.requestId
            responseCode = 200
            responseHeaders = @(
                @{ name = 'Content-Type'; value = 'text/html; charset=utf-8' }
                @{ name = 'Cache-Control'; value = 'no-store' }
            )
            body = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Body))
        }
    }
    finally { $timeout.Dispose() }
}

function Read-TubiEpisodePlayer($Browser) {
    $sample = Invoke-TubiSmokeBrowser $Browser 'Runtime.evaluate' @{
        expression = 'window.episodeSmoke?.sample() ?? null'
        returnByValue = $true
    }
    if ($sample.exceptionDetails) { throw 'The episode fixture could not supply a timeline sample.' }
    return $sample.result.value
}

function Invoke-TubiEpisodePlay($Browser, $Sample) {
    # A real WebView2 input event exercises the Autoplay guard's trusted Play path.
    foreach ($type in 'mousePressed', 'mouseReleased') {
        $null = Invoke-TubiSmokeBrowser $Browser 'Input.dispatchMouseEvent' @{
            type = $type; x = $Sample.playX; y = $Sample.playY; button = 'left'; clickCount = 1
        }
    }
}
