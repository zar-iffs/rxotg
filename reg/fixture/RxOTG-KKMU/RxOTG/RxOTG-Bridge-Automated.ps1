# ============================================================
# RxOTG - QMS Bridge Server
# KKMU - Farmasi KK Ma'ahad Ujian
# ============================================================

$ListenPort = 8080
$QmsServer = "127.0.0.1"

$QmsUrl = "http://127.0.0.1/QMS400i/servlet/my.com.gms.qms.main.servlets.CCounterStatus?type=xjson&param=DATA"
$ServedUrl = "http://127.0.0.1/QMS400i/servlet/my.com.gms.qms.main.servlets.CTicketServed?param=DATA&for=svlist"

$DataFile = Join-Path $PSScriptRoot "lasttickets.json"
$RefreshSeconds = 1
$DebugPort = 9222
$RxOTGQueueEpoch = [Guid]::NewGuid().ToString('N')
$BridgeVersion = '2026.09.14-physical-history-v2'
$BridgePatch = '2026.10.06-auto-counters-session-v1'


# ============================================================
# EDGE DEVTOOLS / AUTOMATIC SESSION EXTRACTION
# ============================================================

function Invoke-CdpCommand {
    param(
        [Parameter(Mandatory=$true)][string]$WebSocketUrl,
        [Parameter(Mandatory=$true)][string]$Method,
        [object]$Params = $null
    )

    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $cts = New-Object System.Threading.CancellationTokenSource
    $cts.CancelAfter(7000)

    try {
        $ws.ConnectAsync([System.Uri]$WebSocketUrl, $cts.Token).GetAwaiter().GetResult()

        $payload = [ordered]@{ id = 1; method = $Method }
        if ($null -ne $Params) { $payload.params = $Params }

        $json = $payload | ConvertTo-Json -Compress -Depth 10
        $sendBytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $sendSegment = [System.ArraySegment[byte]]::new($sendBytes)

        $ws.SendAsync(
            $sendSegment,
            [System.Net.WebSockets.WebSocketMessageType]::Text,
            $true,
            $cts.Token
        ).GetAwaiter().GetResult()

        while ($true) {
            $buffer = New-Object byte[] 65536
            $builder = New-Object System.Text.StringBuilder

            do {
                $receiveSegment = [System.ArraySegment[byte]]::new($buffer)
                $receiveResult = $ws.ReceiveAsync($receiveSegment, $cts.Token).GetAwaiter().GetResult()

                if ($receiveResult.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                    throw 'Edge DevTools connection closed before a response was received.'
                }

                if ($receiveResult.Count -gt 0) {
                    [void]$builder.Append(
                        [System.Text.Encoding]::UTF8.GetString($buffer, 0, $receiveResult.Count)
                    )
                }
            } while (-not $receiveResult.EndOfMessage)

            $response = $builder.ToString() | ConvertFrom-Json

            if ($response.id -eq 1) {
                if ($null -ne $response.error) {
                    throw "Edge DevTools error: $($response.error.message)"
                }
                return $response.result
            }
        }
    }
    finally {
        try {
            if ($ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
                $closeCts = New-Object System.Threading.CancellationTokenSource
                $closeCts.CancelAfter(500)
                $ws.CloseAsync(
                    [System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure,
                    'done',
                    $closeCts.Token
                ).GetAwaiter().GetResult()
                $closeCts.Dispose()
            }
        }
        catch { }

        $ws.Dispose()
        $cts.Dispose()
    }
}

function Get-RxOTGSessionCookies {
    param([string]$CookieHost, [int]$Port)
    try {
        $version = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/json/version" -TimeoutSec 3
    } catch {
        throw "Edge debugger tiada pada port $Port. Buka Start-RxOTG-Controller.bat dan log masuk dalam window QMS Monitor yang dibuka."
    }
    if ([string]::IsNullOrWhiteSpace($version.webSocketDebuggerUrl)) {
        throw 'Edge debugger tidak memberikan browser WebSocket URL.'
    }
    $result = Invoke-CdpCommand -WebSocketUrl $version.webSocketDebuggerUrl -Method 'Storage.getCookies'
    $hostName = $CookieHost.Trim().ToLowerInvariant()
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    # Use the cookies supplied by this QMS. Cookie names, including fsec,
    # differ between builds; a valid Counter Status response proves access.
    return @($result.cookies | Where-Object {
        $domain = ([string]$_.domain).TrimStart('.').ToLowerInvariant()
        $sameHost = $domain -and ($domain -eq $hostName -or $hostName.EndsWith('.' + $domain))
        $notExpired = -not $_.expires -or [double]$_.expires -le 0 -or [double]$_.expires -gt $now
        $sameHost -and $notExpired -and -not [string]::IsNullOrWhiteSpace([string]$_.name)
    })
}


# ============================================================
# CONFIG / STARTUP
# ============================================================

Clear-Host

Write-Host "============================================"
Write-Host " RxOTG - QMS Bridge"
Write-Host "============================================"
Write-Host ""
Write-Host "QMS Server : $QmsServer"
Write-Host "Bridge Port: $ListenPort"
Write-Host ""

Write-Host "Reading QMS session automatically from Edge..."
Write-Host ""

try {
    $sessionCookies = @(Get-RxOTGSessionCookies -CookieHost $QmsServer -Port $DebugPort)
    Write-Host "Cookie QMS dibaca daripada Edge. Mengesahkan akses melalui Counter Status..." -ForegroundColor Cyan

}
catch {
    Write-Host "============================================" -ForegroundColor Red
    Write-Host " QMS SESSION NOT READY" -ForegroundColor Red
    Write-Host "============================================" -ForegroundColor Red
    Write-Host ""
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Langkah:" -ForegroundColor Cyan
    Write-Host "1. Buka Start-RxOTG-Controller.bat"
    Write-Host "2. Log masuk dalam window QMS Monitor yang dibuka oleh Controller"
    Write-Host "3. Pastikan QMS boleh dibuka; Controller akan cuba Bridge semula"
    Write-Host ""
    exit 2
}

Write-Host ""
Write-Host "Testing QMS connection..."
Write-Host ""


# ============================================================
# CREATE QMS WEB SESSION
# ============================================================

$QmsSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$QmsSession.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/152.0.0.0 Safari/537.36 Edg/152.0.0.0"
foreach ($sourceCookie in $sessionCookies) {
    $path = if ([string]::IsNullOrWhiteSpace([string]$sourceCookie.path)) { '/' } else { [string]$sourceCookie.path }
    $cookie = [System.Net.Cookie]::new([string]$sourceCookie.name, [string]$sourceCookie.value, $path, [string]$sourceCookie.domain)
    $cookie.Secure = [bool]$sourceCookie.secure
    $cookie.HttpOnly = [bool]$sourceCookie.httpOnly
    $QmsSession.Cookies.Add([Uri]$QmsUrl, $cookie)
}


# ============================================================
# GET QMS STATUS
# ============================================================

function Get-QmsStatus {
    param([string]$Endpoint = $QmsUrl)

    try {

        # Cache-buster sama macam request dari browser
        $cacheBust = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()

        $url = "$Endpoint&_=$cacheBust"

        $headers = @{
            "Accept" = "application/json, text/javascript, */*; q=0.01"
            "Accept-Encoding" = "gzip, deflate"
            "Accept-Language" = "en-US,en;q=0.9"
            "Referer" = "http://127.0.0.1/QMS400i/servlet/my.com.gms.qms.mnt4.servlets.CSignOn?param=SUBMIT"
            "X-Requested-With" = "XMLHttpRequest"
        }

        $response = Invoke-WebRequest `
            -UseBasicParsing `
            -Uri $url `
            -WebSession $QmsSession `
            -Headers $headers `
            -TimeoutSec 5 `
            -ErrorAction Stop

        # QMS uses type=xjson; parse the body rather than relying on its MIME type.
        # Never print the body: an expired session may return a login page.
        $json = $response.Content | ConvertFrom-Json -ErrorAction Stop
        if ($null -eq $json.GetCounterStatusListResp -and $null -eq $json.GetTicketServedListResp) {
            throw 'QMS status response is unavailable or the session has expired.'
        }

        return $json
    }
    catch {

        Write-Host ""
        Write-Host "[QMS ERROR] $($_.Exception.Message)" -ForegroundColor Red
        Write-Host ""

        return $null
    }
}


# ============================================================
# LOAD LAST TICKETS
# ============================================================

$LastTickets = @{}

if (Test-Path $DataFile) {

    try {
        $saved = Get-Content $DataFile -Raw | ConvertFrom-Json

        foreach ($property in $saved.PSObject.Properties) {
            $LastTickets[$property.Name] = [int]$property.Value
        }

        Write-Host "Loaded last ticket data."
    }
    catch {
        Write-Host "Could not load lasttickets.json"
    }
}


function Get-PhysicalCounterRecords {
    param($QmsData)
    $resp = $QmsData.GetCounterStatusListResp
    if ($null -eq $resp -or [string]$resp.Status -ne '0') {
        throw 'QMS Counter Status belum tersedia. Semak login dalam QMS Monitor.'
    }
    $records = @($resp.CounterStatusInfoList.CounterStatusInfo | Where-Object { $null -ne $_ })
    if ($records.Count -eq 0 -or $records.Count -gt 128) {
        throw 'QMS Counter Status tidak mengembalikan senarai kaunter fizikal yang sah.'
    }
    $totalProperty = $resp.PSObject.Properties['TotalRec']
    if ($null -ne $totalProperty -and -not [string]::IsNullOrWhiteSpace([string]$totalProperty.Value)) {
        $total = 0
        if (-not [int]::TryParse([string]$totalProperty.Value, [ref]$total) -or $total -ne $records.Count) {
            throw 'Senarai kaunter QMS tidak lengkap. Cuba sambungan semula.'
        }
    }
    return $records
}


# ============================================================
# FIRST CONNECTION TEST
# ============================================================

$test = Get-QmsStatus
try {
    $detectedRecords = @(Get-PhysicalCounterRecords -QmsData $test)
    Write-Host "QMS membekalkan $($detectedRecords.Count) kaunter fizikal." -ForegroundColor Green
} catch {
    Write-Host "QMS CONNECTION FAILED: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host 'Log masuk dalam window QMS Monitor. Controller akan cuba sambungan Bridge semula.'
    exit 2
}

Write-Host "============================================"
Write-Host " QMS CONNECTION OK" -ForegroundColor Green
Write-Host "============================================"
Write-Host ""


# ============================================================
# HTTP SERVER
# ============================================================

$listener = $null

try {
    # Only the local launcher and uploader consume this API. TcpListener does
    # not require the HTTP.sys URL reservation needed by HttpListener.
    $listener = [System.Net.Sockets.TcpListener]::new(
        [System.Net.IPAddress]::Loopback, $ListenPort
    )
    $listener.Start()
}
catch {

    Write-Host ""
    Write-Host "Cannot start HTTP server." -ForegroundColor Red
    Write-Host $_.Exception.Message
    Write-Host ""


    exit
}

Write-Host "RxOTG Bridge running:"
Write-Host "http://127.0.0.1:$ListenPort/"
Write-Host "Bridge patch: $BridgePatch"
Write-Host ""
Write-Host 'Operasi harian: Controller > QMS Monitor > Bridge > Uploader > Portal.'
Write-Host 'Tekan Q dalam Controller untuk berhenti; CTRL+C jika Bridge dijalankan sendiri.'
Write-Host ""


# ============================================================
# HELPER - SAVE LAST TICKETS
# ============================================================

function Save-LastTickets {

    try {

        $obj = [ordered]@{}

        foreach ($key in $LastTickets.Keys) {
            $obj[$key] = $LastTickets[$key]
        }

        $obj | ConvertTo-Json | Set-Content `
            -Path $DataFile `
            -Encoding UTF8
    }
    catch {
        Write-Host "[SAVE ERROR] $($_.Exception.Message)"
    }
}


# ============================================================
# HELPER - GET COUNTERS
# ============================================================

function Get-SafeScalarFields {
    param($Value, [string]$Path = '', [int]$Depth = 0)
    $output = [ordered]@{}
    if ($null -eq $Value -or $Depth -gt 6) { return $output }
    foreach ($property in @($Value.PSObject.Properties)) {
        $name = [string]$property.Name
        if ($name -match '(?i)cookie|session|fsec|password|secret|token|user') { continue }
        $childPath = if ($Path) { "$Path.$name" } else { $name }
        $child = $property.Value
        if ($null -eq $child) { $output[$childPath] = $null; continue }
        if ($child -is [string] -or $child -is [ValueType]) {
            $text = [string]$child
            if ($text.Length -le 200) { $output[$childPath] = $text }
        } elseif ($child -is [System.Collections.IEnumerable] -and $child -isnot [System.Management.Automation.PSCustomObject]) {
            $index = 0
            foreach ($item in @($child)) {
                if ($index -ge 20) { break }
                $itemPath = "$childPath[$index]"
                if ($null -eq $item) { $output[$itemPath] = $null }
                elseif ($item -is [string] -or $item -is [ValueType]) { $output[$itemPath] = [string]$item }
                else {
                    $nested = Get-SafeScalarFields -Value $item -Path $itemPath -Depth ($Depth + 1)
                    foreach ($key in $nested.Keys) { $output[$key] = $nested[$key] }
                }
                $index++
            }
        } else {
            $nested = Get-SafeScalarFields -Value $child -Path $childPath -Depth ($Depth + 1)
            foreach ($key in $nested.Keys) { $output[$key] = $nested[$key] }
        }
    }
    return $output
}

function Convert-QmsData {

    param(
        $QmsData
    )

    $result = @{
        schemaVersion = 1
        bridgeVersion = $BridgeVersion
        sourceKind = "qms-service-status"
        currentNumber = 0
        currentCounter = ""
        activeCounterCount = 0
        lastUpdated = ""
        lastUpdatedDisplay = ""
        counters = @()
        observedAt = ""
        counterMapping = "unverified-service-list"
    }


    if ($null -eq $QmsData) {
        return $result
    }


    try {

        $resp = $QmsData.GetServiceStatusListResp

        $result.lastUpdated = "$($resp.LastUpdatedTime)"

        if ($result.lastUpdated -ne "") {

            try {

                $dt = [DateTime]::Parse(
                    $result.lastUpdated
                )

                $result.lastUpdatedDisplay =
                    $dt.ToString("dd/MM/yyyy HH:mm:ss")
            }
            catch {

                $result.lastUpdatedDisplay =
                    $result.lastUpdated
            }
        }


        $serviceList =
            $resp.ServiceStatusList.ServiceStatus

        # Observed time is recorded only after a successful QMS response.
        $result.observedAt = [DateTime]::UtcNow.ToString('o')
        $result.queueSession = $RxOTGQueueEpoch + '-' + (Get-Date).ToString('yyyy-MM-dd')
        $diagnostics = @()


        $counterOutput = @()


        foreach ($counter in $serviceList) {

            $serviceNo =
                "$($counter.Service.IndService.ServiceNo)"

            $serviceName =
                "$($counter.Service.IndService.ServiceName)"

            $opened =
                "$($counter.CounterOpened)"

            $current =
                "$($counter.CurrTicketStr)"

            $next =
                "$($counter.NextTicketStr)"


            # CounterOpened may be a count, not a boolean. Retain unknown values.
            $openedCount = 0
            $isOpen = $null
            if ([int]::TryParse($opened, [ref]$openedCount)) {
                $isOpen = ($openedCount -gt 0)
            } elseif ($opened -match '^(?i:true|false)$') {
                $isOpen = ($opened -ieq 'true')
            }
            $diagnostics += @{
                serviceNo = $serviceNo
                counterOpened = $opened
                currentTicket = $current
                nextTicket = $next
                availableFieldNames = @($counter.PSObject.Properties.Name)
                scalarFields = Get-SafeScalarFields -Value $counter
            }


            if ($isOpen) {
                $result.activeCounterCount++
            }


            # Save last known actual ticket
            if (
                $isOpen -and
                $current -match '^\d+$' -and
                [int]$current -gt 0
            ) {

                $LastTickets[$serviceNo] = [int]$current
            }


            $counterOutput += @{
                number = [int]$serviceNo
                name = $serviceName
                open = $isOpen
                current = if ($current -match '^\d+$') {
                    [int]$current
                } else {
                    0
                }
                next = if ($next -match '^\d+$') {
                    [int]$next
                } else {
                    0
                }
            }
        }


        # Do not select a preferred counter here. The portal chooses the latest
        # active call from verified counter records and never from ticket prefix.

        $result.counters = $counterOutput

        # Contains queue-only scalar fields; never dump authenticated responses or cookies.
        @{
            bridgeVersion = $BridgeVersion
            observedAt = $result.observedAt
            mapping = 'ServiceNo is not yet verified as a physical counter identifier'
            serviceFields = $diagnostics
        } | ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $PSScriptRoot 'RxOTG-QMS-Diagnostics.json') -Encoding UTF8


        Save-LastTickets

    }
    catch {

        Write-Host "[DATA ERROR] $($_.Exception.Message)"
    }


    return $result
}

# CounterNo is the physical counter, independent of the ticket's 1xxx/2xxx/3xxx
# service. A cleared CurrTicketStr after Done must not erase the last observed
# call or misrepresent it as still being served.
$LastCalled = @{}
$PreviouslyServing = @{}
$script:CallHistory = @()
$script:KnownServed = @{}
$script:DailyServedTickets = @{}
$script:RecentHourCovered = $false
$script:QueueDay = ''
$script:LastDiagnosticSignature = ''
$script:PhysicalCounterIds = @{}
function Merge-ServedHistory {
    param($QmsData, [string]$ExpectedHourEnd = '')
    $resp = $QmsData.GetTicketServedListResp
    $count = 0
    if ($null -eq $resp -or [string]$resp.Status -ne '0' -or
        -not [int]::TryParse([string]$resp.TotalRec, [ref]$count) -or $count -gt 5000 -or $count -lt 0) {
        throw 'QMS Served List response is invalid.'
    }
    $records = if ($count -eq 0) { @() } else { @($resp.TicketServedList.TicketServedInfo) }
    if ($records.Count -gt $count -or $records.Count -gt 5000 -or
        ($count -gt 0 -and $records.Count -eq 0) -or
        ($ExpectedHourEnd -and $records.Count -ne $count)) {
        throw 'QMS Served List is incomplete.'
    }
    if ($ExpectedHourEnd -and
        [string]$resp.GetTicketServedListReq.RequestedTime -ne $ExpectedHourEnd) {
        throw 'QMS Served List returned a different requested hour.'
    }
    $overlapsKnownCall = $false
    # Validate the entire batch before changing the call history.
    $incoming = @()
    foreach ($record in $records) {
        $ticket = [string]$record.TicketNo
        $counter = ([string]$record.IndCounter.CounterNo).Trim()
        $counterNumber = 0
        $called = [string]$record.CalledTime
        if ($ticket -notmatch '^\d{4,6}$' -or (-not [int]::TryParse($counter, [ref]$counterNumber) -or $counterNumber -lt 1) -or
            $called -notmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$') {
            throw 'QMS Served List contains an invalid ticket, counter or call time.'
        }
        $counter = [string]$counterNumber
        # QMS displays Malaysian local time without an offset.
        $localTime = [DateTime]::ParseExact($called, 'yyyy-MM-ddTHH:mm:ss',
            [System.Globalization.CultureInfo]::InvariantCulture)
        if ($ExpectedHourEnd) {
            $start = [DateTime]::ParseExact($ExpectedHourEnd, 'yyyy-MM-ddTHH:mm:ss',
                [System.Globalization.CultureInfo]::InvariantCulture).AddHours(-1).ToString('yyyy-MM-ddTHH:mm:ss')
            if ([string]::CompareOrdinal($called, $start) -lt 0 -or
                [string]::CompareOrdinal($called, $ExpectedHourEnd) -ge 0) {
                throw 'QMS Served List did not return the requested hour.'
            }
        }
        if ($called.Substring(0, 10) -ne $script:QueueDay) { continue }
        $instant = [DateTimeOffset]::new($localTime, [TimeSpan]::FromHours(8))
        $incoming += @{
            ticket = $ticket; counterId = $counter
            calledAt = $instant.ToUniversalTime().ToString('o'); timeKind = 'called'
        }
    }
    foreach ($call in $incoming) {
        $script:DailyServedTickets[$call.ticket] = $true
        $key = "$($call.ticket)|$($call.counterId)|$($call.calledAt)"
        if ($script:KnownServed.ContainsKey($key)) {
            $overlapsKnownCall = $true
            continue
        }
        $script:KnownServed[$key] = $true
        # Replace the approximate observation with QMS's actual call time.
        $approx = @($script:CallHistory | Where-Object {
            $_.timeKind -eq 'observed' -and $_.ticket -eq $call.ticket -and
            $_.counterId -eq $call.counterId -and
            [Math]::Abs(([DateTimeOffset]::Parse($_.calledAt) -
                [DateTimeOffset]::Parse($call.calledAt)).TotalSeconds) -le 8
        } | Sort-Object { [Math]::Abs(([DateTimeOffset]::Parse($_.calledAt) -
            [DateTimeOffset]::Parse($call.calledAt)).TotalSeconds) } | Select-Object -First 1)
        if ($approx.Count) {
            $script:CallHistory = @($script:CallHistory | Where-Object { $_ -ne $approx[0] })
        }
        $script:CallHistory = @($call) + @($script:CallHistory)
        $last = $LastCalled[$call.counterId]
        if (-not $last -or [DateTimeOffset]::Parse($call.calledAt) -ge [DateTimeOffset]::Parse($last.calledAt) -or
            ($last.ticket -eq $call.ticket -and $last.timeKind -eq 'observed' -and
            [Math]::Abs(([DateTimeOffset]::Parse($last.calledAt) - [DateTimeOffset]::Parse($call.calledAt)).TotalSeconds) -le 8)) {
            $LastCalled[$call.counterId] = $call
        }
    }
    if (-not $ExpectedHourEnd) {
        # A full Recent page can omit early calls in the current hour. Keep
        # unknown tickets unclassified until that hour can be backfilled.
        $hourStart = "$($script:QueueDay)T$((Get-Date).ToString('HH')):00:00"
        $earliest = @($records | ForEach-Object { [string]$_.CalledTime } | Sort-Object | Select-Object -First 1)
        $script:RecentHourCovered = ($records.Count -eq $count -and $count -lt 20) -or
            ($earliest.Count -gt 0 -and
            [string]::CompareOrdinal($earliest[0], $hourStart) -le 0) -or
            ($script:RecentHourCovered -and $overlapsKnownCall)
    }
    $script:CallHistory = @($script:CallHistory | Sort-Object { [DateTimeOffset]::Parse($_.calledAt) } -Descending | Select-Object -First 30)
}
function Resolve-PhysicalCounterRecord {
    param($Record)

    # QMS builds seen at KK Sungkai expose CounterNo at the top level. Some
    # responses also expose it under Counter or only in the displayed name.
    # Resolve the positive physical ID supplied by QMS, independent of series.
    $rawId = ([string]$Record.CounterNo).Trim()
    if ([string]::IsNullOrWhiteSpace($rawId) -and $null -ne $Record.Counter) {
        $rawId = ([string]$Record.Counter.CounterNo).Trim()
    }

    $numericId = 0
    $id = $null
    if ([int]::TryParse($rawId, [ref]$numericId) -and $numericId -ge 1) {
        $id = [string]$numericId
    }
    if (-not $id) {
        foreach ($label in @(
            ([string]$Record.CounterName).Trim(),
            ([string]$Record.Counter.DisplayAs).Trim()
        )) {
            $match = [regex]::Match($label, '(?i)(?:kaunter|counter)\s*0*([1-9]\d*)(?:\D|$)')
            if ($match.Success) {
                $numericId = 0
                if (-not [int]::TryParse($match.Groups[1].Value, [ref]$numericId) -or $numericId -lt 1) { continue }
                $id = [string]$numericId
                break
            }
        }
    }
    if (-not $id) {
        throw 'QMS Counter Status contains an unknown physical counter.'
    }

    # CounterStatus describes this physical counter in the QMS response.
    # Normalise numeric, Boolean and text forms used by different QMS builds.
    $rawStatus = ([string]$Record.CounterStatus).Trim().ToLowerInvariant()
    $open = $null
    if ($rawStatus -in @('1', 'true', 'open', 'opened', 'active', 'aktif')) {
        $open = $true
    } elseif ($rawStatus -in @('0', 'false', 'close', 'closed', 'inactive', 'tidak aktif')) {
        $open = $false
    } else {
        # A populated IndUser is conclusive evidence that WebCT is logged in.
        # When QMS supplies an empty IndUser object it means no user is logged in.
        $userProperty = $Record.PSObject.Properties['IndUser']
        if ($null -ne $userProperty) {
            $staffId = ([string]$Record.IndUser.StaffId).Trim()
            $userId = ([string]$Record.IndUser.UserId).Trim()
            $fullName = ([string]$Record.IndUser.FullName).Trim()
            $open = -not (
                [string]::IsNullOrWhiteSpace($staffId) -and
                [string]::IsNullOrWhiteSpace($userId) -and
                [string]::IsNullOrWhiteSpace($fullName)
            )
        }
    }
    if ($null -eq $open) {
        throw "QMS Counter Status for Kaunter $id is not recognised."
    }

    return [pscustomobject]@{
        id = $id
        open = [bool]$open
        record = $Record
    }
}

function Get-SafeCounterSummary {
    param($Records)

    # These fields contain only counter/ticket state. Never include cookies,
    # session values, staff names or the authenticated response body.
    return (@($Records | ForEach-Object {
        $topId = ([string]$_.CounterNo).Trim()
        $nestedId = ([string]$_.Counter.CounterNo).Trim()
        $name = ([string]$_.CounterName).Trim()
        $display = ([string]$_.Counter.DisplayAs).Trim()
        $status = ([string]$_.CounterStatus).Trim()
        $state = ([string]$_.CounterState).Trim()
        $ticket = ([string]$_.CurrTicketStr).Trim()
        "id=$topId nested=$nestedId name=$name display=$display status=$status state=$state ticket=$ticket"
    }) -join '; ')
}

function Convert-PhysicalCounterData {
    param($QmsData)

    $records = @(Get-PhysicalCounterRecords -QmsData $QmsData)
    $ids = @{}
    $normalised = @()
    try {
        foreach ($record in $records) {
            $counter = Resolve-PhysicalCounterRecord -Record $record
            if ($ids.ContainsKey($counter.id)) {
                throw "QMS Counter Status returned physical counter $($counter.id) more than once."
            }
            $ids[$counter.id] = $true
            $normalised += $counter
        }
    } catch {
        $safeSummary = Get-SafeCounterSummary -Records $records
        throw "$($_.Exception.Message) Records: $safeSummary"
    }
    $script:PhysicalCounterIds = $ids
    $day = (Get-Date).ToString('yyyy-MM-dd')
    if ($script:QueueDay -ne $day) {
        $LastCalled.Clear()
        $PreviouslyServing.Clear()
        $script:CallHistory = @()
        $script:KnownServed.Clear()
        $script:DailyServedTickets.Clear()
        $script:RecentHourCovered = $false
        $script:QueueDay = $day
    }
    $observed = [DateTime]::UtcNow.ToString('o')
    $counters = @()
    foreach ($entry in $normalised) {
        $record = $entry.record
        $id = $entry.id
        $open = $entry.open

        $ticket = [string]$record.CurrTicketStr
        $serving = $open -and [string]$record.CounterState -eq '1' -and $ticket -match '^\d{4,6}$'
        if ($serving) {
            if ($PreviouslyServing[$id] -ne $ticket) {
                $last = @{ ticket = $ticket; counterId = $id; calledAt = $observed; timeKind = 'observed' }
                $LastCalled[$id] = $last
                $script:CallHistory = @($last) + @($script:CallHistory | Select-Object -First 29)
            }
            $PreviouslyServing[$id] = $ticket
        } else {
            $PreviouslyServing.Remove($id)
        }
        $lastSeen = $LastCalled[$id]
        $counters += @{
            id = $id
            open = $open
            current = if ($serving) { $ticket } else { $null }
            lastCalled = if ($lastSeen) { $lastSeen.ticket } else { $null }
            lastCalledAt = if ($lastSeen) { $lastSeen.calledAt } else { $null }
        }
    }
    $signature = @($counters | Sort-Object { [int]$_.id } | ForEach-Object { "$($_.id)|$($_.open)|$($_.current)|$($_.lastCalled)" }) -join ';'
    if ($signature -ne $script:LastDiagnosticSignature) {
        try {
            @{ bridgeVersion = $BridgeVersion; bridgePatch = $BridgePatch; observedAt = $observed; mapping = 'physical'; source = 'CCounterStatus'; counters = $counters } |
                ConvertTo-Json -Depth 6 | Set-Content -Path (Join-Path $PSScriptRoot 'RxOTG-QMS-Diagnostics.json') -Encoding UTF8
            $script:LastDiagnosticSignature = $signature
        } catch { Write-Host '[DIAGNOSTICS] Could not save local counter summary.' }
    }
    return @{
        schemaVersion = 1
        bridgeVersion = $BridgeVersion
        bridgePatch = $BridgePatch
        sourceKind = 'qms-counter-status+served-list'
        counterMapping = 'physical'
        queueSession = $RxOTGQueueEpoch + '-' + $day
        observedAt = $observed
        counters = @($counters | Sort-Object { [int]$_.id })
        calls = @($script:CallHistory | Where-Object { $script:PhysicalCounterIds.ContainsKey([string]$_.counterId) })
        servedTickets = @($script:DailyServedTickets.Keys)
        historyComplete = $script:RecentHourCovered -and $script:BackfillQueue.Count -eq 0
    }
}


# ============================================================
# API-ONLY BRIDGE
# ============================================================
# Patient UI is hosted by the Cloudflare Worker. This local service intentionally
# exposes JSON endpoints only and never duplicates the portal interface.

# ============================================================
# HTTP RESPONSE
# ============================================================

function Send-Response {

    param(
        $Client,
        [string]$Content,
        [string]$ContentType = "application/json; charset=utf-8",
        [int]$StatusCode = 200
    )

    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Content)
    $reason = if ($StatusCode -eq 200) { 'OK' } else { 'Not Found' }
    $headers = "HTTP/1.1 $StatusCode $reason`r`nContent-Type: $ContentType`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`nCache-Control: no-store`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($headers)
    $stream = $Client.GetStream()
    $stream.Write($headerBytes, 0, $headerBytes.Length)
    $stream.Write($bytes, 0, $bytes.Length)
    $stream.Flush()
}


# ============================================================
# MAIN LOOP
# ============================================================

$cachedStatus = @{ error = 'QMS Counter Status not yet available' }
$nextPoll = [DateTime]::MinValue
$nextServedPoll = [DateTime]::MinValue
$nextBackfillPoll = [DateTime]::MinValue
$backfillDay = (Get-Date).ToString('yyyy-MM-dd')
$lastQueuedHour = (Get-Date).Hour
$script:BackfillQueue = @()
for ($hour=1; $hour -le $lastQueuedHour; $hour++) {
    $script:BackfillQueue += ('{0}T{1:00}:00:00' -f $backfillDay, $hour)
}
while ($true) {

    if ((Get-Date) -ge $nextPoll) {
        $nextPoll = (Get-Date).AddSeconds($RefreshSeconds)
        $qms = Get-QmsStatus
        if ($null -ne $qms) {
            try { $cachedStatus = Convert-PhysicalCounterData -QmsData $qms }
            catch {
                Write-Host "[DATA ERROR] $($_.Exception.Message)"
                $cachedStatus = @{ error = 'QMS physical counter status unavailable' }
                $nextPoll = (Get-Date).AddSeconds(5)
            }
        } else {
            $cachedStatus = @{ error = 'QMS connection failed' }
            $nextPoll = (Get-Date).AddSeconds(5)
        }
    }
    if ((Get-Date) -ge $nextServedPoll) {
        $nextServedPoll = (Get-Date).AddSeconds(3)
        $served = Get-QmsStatus -Endpoint $ServedUrl
        if ($null -ne $served) {
            try { Merge-ServedHistory -QmsData $served }
            catch {
                $script:RecentHourCovered = $false
                Write-Host "[SERVED LIST ERROR] $($_.Exception.Message)"
                $nextServedPoll = (Get-Date).AddSeconds(5)
            }
        } else {
            $script:RecentHourCovered = $false
            $nextServedPoll = (Get-Date).AddSeconds(5)
        }
        if (-not $cachedStatus.error) {
            # History was fetched after Counter Status. Stamp the combined
            # snapshot after both reads so a newer call is not discarded by
            # the Worker's timestamp validation.
            $cachedStatus.observedAt = [DateTime]::UtcNow.ToString('o')
            $cachedStatus.calls = @($script:CallHistory | Where-Object { $script:PhysicalCounterIds.ContainsKey([string]$_.counterId) })
            $cachedStatus.servedTickets = @($script:DailyServedTickets.Keys)
            $cachedStatus.historyComplete = $script:RecentHourCovered -and $script:BackfillQueue.Count -eq 0
            foreach ($counter in $cachedStatus.counters) {
                $last = $LastCalled[[string]$counter.id]
                if ($last) {
                    $counter.lastCalled = $last.ticket
                    $counter.lastCalledAt = $last.calledAt
                }
            }
        }
    }
    $now = Get-Date
    if ($now.ToString('yyyy-MM-dd') -ne $backfillDay) {
        $backfillDay = $now.ToString('yyyy-MM-dd')
        $lastQueuedHour = 0
        $script:BackfillQueue = @()
        $script:RecentHourCovered = $false
    }
    if ($now.Hour -gt $lastQueuedHour) {
        for ($hour=$lastQueuedHour+1; $hour -le $now.Hour; $hour++) {
            $script:BackfillQueue += ('{0}T{1:00}:00:00' -f $backfillDay, $hour)
        }
        $lastQueuedHour = $now.Hour
        $script:RecentHourCovered = $false
    }
    if ($script:BackfillQueue.Count -gt 0 -and $now -ge $nextBackfillPoll) {
        $slot = $script:BackfillQueue[0]
        $script:BackfillQueue = @($script:BackfillQueue | Select-Object -Skip 1)
        $nextBackfillPoll = $now.AddSeconds(1)
        $historical = Get-QmsStatus -Endpoint "$ServedUrl&reqTime=$slot"
        try {
            if ($null -eq $historical) { throw 'QMS history temporarily unavailable.' }
            Merge-ServedHistory -QmsData $historical -ExpectedHourEnd $slot
        } catch {
            Write-Host "[HISTORY BACKFILL] $slot : $($_.Exception.Message)"
            $script:BackfillQueue += $slot
            $nextBackfillPoll = (Get-Date).AddSeconds(5)
        }
        if (-not $cachedStatus.error) {
            $cachedStatus.observedAt = [DateTime]::UtcNow.ToString('o')
            $cachedStatus.calls = @($script:CallHistory | Where-Object { $script:PhysicalCounterIds.ContainsKey([string]$_.counterId) })
            $cachedStatus.servedTickets = @($script:DailyServedTickets.Keys)
            $cachedStatus.historyComplete = $script:RecentHourCovered -and $script:BackfillQueue.Count -eq 0
            foreach ($counter in $cachedStatus.counters) {
                $last = $LastCalled[[string]$counter.id]
                if ($last) { $counter.lastCalled = $last.ticket; $counter.lastCalledAt = $last.calledAt }
            }
        }
    }
    if (-not $listener.Pending()) { Start-Sleep -Milliseconds 100; continue }

    $client = $null
    try {

        $client = $listener.AcceptTcpClient()
        $client.ReceiveTimeout = 5000
        $client.SendTimeout = 5000
        $reader = [System.IO.StreamReader]::new(
            $client.GetStream(), [System.Text.Encoding]::ASCII, $false, 1024, $true
        )
        $requestLine = $reader.ReadLine()
        if ([string]::IsNullOrWhiteSpace($requestLine) -or $requestLine.Length -gt 2048) {
            throw 'Invalid local HTTP request.'
        }
        $parts = $requestLine.Split(' ')
        if ($parts.Length -lt 3 -or $parts[0] -ne 'GET') {
            throw 'Only local HTTP GET requests are supported.'
        }
        $path = $parts[1].Split('?')[0]


        # ----------------------------------------------------
        # /status
        # ----------------------------------------------------

        if ($path -eq "/status") {
            $json = $cachedStatus | ConvertTo-Json -Depth 10


            Send-Response `
                -Client $client `
                -Content $json `
                -ContentType "application/json; charset=utf-8"

        }

        elseif ($path -eq "/health") {
            $health = @{
                ok = $true
                service = 'RxOTG Bridge'
                schemaVersion = 1
                bridgeVersion = $BridgeVersion
                bridgePatch = $BridgePatch
                debuggerPort = $DebugPort
                qmsServer = $QmsServer
            } | ConvertTo-Json -Compress
            Send-Response -Client $client -Content $health -ContentType "application/json; charset=utf-8"
        }

        else {
            $notFound = @{ ok = $false; error = 'Endpoint not found' } | ConvertTo-Json -Compress
            Send-Response -Client $client -Content $notFound -ContentType "application/json; charset=utf-8" -StatusCode 404
        }

    }
    catch {

        Write-Host "[HTTP ERROR] $($_.Exception.Message)"
    }
    finally {
        if ($null -ne $client) { $client.Close() }
    }
}


# ============================================================
# CLEANUP
# ============================================================

$listener.Stop()
