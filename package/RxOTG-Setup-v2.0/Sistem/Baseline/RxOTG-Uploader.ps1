param([string]$OwnerToken = ([guid]::NewGuid().ToString("N")), [int]$ControllerPid = 0)
# RxOTG — uploads the proven local QMS Bridge status to Cloudflare Worker.
# Start-RxOTG-Controller.bat manages QMS Monitor > Bridge > Uploader > Portal.

$ConfigFile = Join-Path $PSScriptRoot 'RxOTG-Uploader.config.json'
$RxOTGUploaderVersion = '2.0'
$RxOTGProtocol = 2   # PC-to-Worker contract number, kept equal to the Controller's (docs/CONTRACT.md)
$LocalStatusUrl = 'http://127.0.0.1:8080/status'

if (-not (Test-Path $ConfigFile)) {
    Write-Host "Config tiada: $ConfigFile" -ForegroundColor Red
    Write-Host 'Buka 01 - START SETUP.bat dan siapkan folder operasi untuk klinik ini.'
    Read-Host 'Press ENTER to exit'
    exit 2
}

try {
    $config = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $uploadUrl = [string]$config.uploadUrl
    $secret = [string]$config.secret
    $interval = [Math]::Max(3, [int]$config.updateIntervalSeconds)
    $uri = $null

    if (-not [Uri]::TryCreate($uploadUrl, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        throw 'uploadUrl mesti URL HTTPS penuh untuk RxOTG Worker.'
    }
    if ($secret.Length -lt 24 -or $secret -match '^REPLACE_') {
        throw 'Secret mesti sekurang-kurangnya 24 aksara.'
    }
} catch {
    Write-Host 'Konfigurasi tidak sah. Semak fail konfigurasi melalui Kod & Key Portal RxOTG.' -ForegroundColor Red
    Read-Host 'Press ENTER to exit'
    exit 2
}

Clear-Host
Write-Host '============================================'
Write-Host ' RxOTG - Cloudflare Uploader'
Write-Host '============================================'
Write-Host "Version      : $RxOTGUploaderVersion"
Write-Host ''
Write-Host "Local bridge : $LocalStatusUrl"
Write-Host "Cloudflare   : $uploadUrl"
Write-Host "Interval     : $interval saat"
Write-Host ''
Write-Host 'Pastikan QMS Monitor dan Bridge Automated sudah berjalan.' -ForegroundColor Yellow
Write-Host 'Press CTRL+C to stop.'
Write-Host ''

$stateFile = Join-Path $PSScriptRoot 'Logs/Uploader-state.json'
function Set-UploadState([string]$State, $Detail = $null) {
    $dir=Split-Path $stateFile
    if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
    $record=@{owner=$OwnerToken;state=$State;at=[DateTime]::UtcNow.ToString('o')}
    if ($null -ne $Detail) { $record.detail=$Detail }
    $data=$record | ConvertTo-Json -Compress
    $temp=$stateFile+'.'+$PID+'.tmp'
    [IO.File]::WriteAllText($temp,$data)
    Move-Item -LiteralPath $temp -Destination $stateFile -Force
}
$lastHash = '' 
$lastSent = [datetime]::MinValue
$lastPrinted = ''
$lastPrintedAt = [datetime]::MinValue
$baseUri = [Uri]$uploadUrl

# v2.0: a hidden Uploader whose Controller has gone (window closed with X)
# releases its portal lease and stops, instead of renewing it indefinitely.
function Test-ControllerGone {
    if ($ControllerPid -le 0) { return $false }
    try { $null = Get-Process -Id $ControllerPid -ErrorAction Stop; return $false } catch { return $true }
}
function Stop-OrphanUploader {
    try {
        $releaseBody = @{ owner = $OwnerToken } | ConvertTo-Json -Compress
        $null = Invoke-RestMethod -Method Post -Uri ([Uri]::new($baseUri, '/api/owner/release')) -Headers @{ Authorization = 'Bearer ' + $secret } -ContentType 'application/json' -Body $releaseBody -TimeoutSec 6
    } catch {}
    Set-UploadState 'stopped'
    Write-Host 'Controller RxOTG telah ditutup. Uploader melepaskan portal dan berhenti.'
    exit 0
}
$statusUrl = ([Uri]::new($baseUri, '/api/status')).AbsoluteUri

function Get-QueueProof($snapshot) {
    function Instant($value) {
        if ([string]::IsNullOrWhiteSpace([string]$value)) { return '-' }
        return [DateTimeOffset]::Parse([string]$value).ToUnixTimeMilliseconds().ToString()
    }
    $counterRows = @($snapshot.counters | Sort-Object { [int]$_.id } | ForEach-Object {
        "$($_.id)|$($_.open)|$($_.current)|$($_.lastCalled)|$(Instant $_.lastCalledAt)"
    })
    $callRows = @($snapshot.calls | ForEach-Object {
        "$($_.ticket)|$($_.counterId)|$(Instant $_.calledAt)|$($_.timeKind)"
    } | Sort-Object)
    return (@([string]$snapshot.counterMapping, [string]$snapshot.queueSession,
        [string]$snapshot.historyComplete, ($counterRows -join ';'),
        ($callRows -join ';'), (@($snapshot.servedTickets | Sort-Object -Unique) -join ',')) -join "`n")
}

while ($true) {
    if (Test-ControllerGone) { Stop-OrphanUploader }
    try {
        $status = Invoke-RestMethod -Uri $LocalStatusUrl -TimeoutSec 8
        if ($status.error) { throw $status.error }
        if ($status.schemaVersion -ne 1 -or [string]::IsNullOrWhiteSpace([string]$status.observedAt) -or $null -eq $status.counters) {
            throw 'Bridge status contract tidak lengkap atau versi tidak disokong.'
        }
        $counterIds = @{}
        if ($status.counterMapping -ne 'physical' -or @($status.counters).Count -lt 1 -or @($status.counters).Count -gt 128) {
            throw 'Bridge mesti membekalkan senarai kaunter fizikal yang sah daripada QMS.'
        }
        foreach ($counter in @($status.counters)) {
            $id = [string]$counter.id
            $numericId = 0
            if ($id -notmatch '^[1-9]\d*$' -or -not [int]::TryParse($id, [ref]$numericId) -or $counterIds.ContainsKey($id)) {
                throw 'Bridge membekalkan ID kaunter tidak sah atau berulang.'
            }
            $counterIds[$id] = $true
        }

        $statusJson = $status | ConvertTo-Json -Compress -Depth 10
        $hash = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($statusJson))
        $heartbeatDue = ((Get-Date) - $lastSent).TotalSeconds -ge 60

        if ($true) { # Renew only through a successful validated status upload, every normal cycle.
            $body = @{
                owner = $OwnerToken
                action = 'setStatus'
                key = $secret
                status = $status
            } | ConvertTo-Json -Compress -Depth 10

            $result = Invoke-RestMethod -Method Post -Uri $uploadUrl -ContentType 'application/json' -Body $body -TimeoutSec 15
            if (-not $result.ok) {
                $reason = [string]$result.error
                if ([string]::IsNullOrWhiteSpace($reason)) { $reason = 'Cloudflare rejected the update.' }
                throw $reason
            }

            $roundTrip = Invoke-RestMethod -Method Get -Uri $statusUrl -TimeoutSec 15
            if (-not $roundTrip.ok -or $null -eq $roundTrip.status) {
                throw 'Upload diterima tetapi portal belum dapat membaca status.'
            }
            # The Worker serialises timestamps to milliseconds; Bridge emits
            # seven fractional digits. Compare the same instant at Worker
            # precision, and keep the queue session tied to this upload.
            $bridgeObservedMs = [DateTimeOffset]::Parse([string]$status.observedAt).ToUnixTimeMilliseconds()
            $portalObservedMs = [DateTimeOffset]::Parse([string]$roundTrip.status.observedAt).ToUnixTimeMilliseconds()
            if ($portalObservedMs -ne $bridgeObservedMs) { throw 'Portal menerima masa snapshot yang berbeza.' }
            if ([string]$roundTrip.status.queueSession -ne [string]$status.queueSession) {
                throw 'Portal masih menyimpan sesi Bridge lain. Semak URL Worker dalam config.'
            }
            if ($roundTrip.status.counterMapping -ne 'physical') {
                throw 'Worker portal belum mengenali mapping kaunter fizikal. Semak versi kod Worker yang dideploy.'
            }
            if ((Get-QueueProof $roundTrip.status) -cne (Get-QueueProof $status)) {
                throw "Snapshot portal berbeza: kaunter Bridge=$(@($status.counters).Count)/portal=$(@($roundTrip.status.counters).Count); panggilan Bridge=$(@($status.calls).Count)/portal=$(@($roundTrip.status.calls).Count); tiket selesai Bridge=$(@($status.servedTickets).Count)/portal=$(@($roundTrip.status.servedTickets).Count)."
            }
            $ownership=Invoke-RestMethod -Uri ([Uri]::new($baseUri,'/api/owner')) -Headers @{Authorization='Bearer '+$secret;'X-RxOTG-Owner'=$OwnerToken} -TimeoutSec 6
            if(-not $ownership.ok -or -not $ownership.active -or -not $ownership.ownedByRequester){
                if($ownership.ok -and $ownership.active){Set-UploadState 'busy';Write-Host 'RxOTG sedang aktif pada PC lain.';exit 3}
                throw 'Pemilikan belum disahkan.'
            }
            Set-UploadState 'live'
            $lastHash = $hash
            $lastSent = Get-Date
            $counterSummary = @($status.counters | Sort-Object { [int]$_.id } | ForEach-Object {
                $display = if ($_.current) { $_.current } elseif ($_.lastCalled) { $_.lastCalled } else { '-' }
                "K$($_.id)=$display"
            }) -join ', '
            # v2.0: log on change, or once a minute, instead of every cycle.
            $printedNow = $false
            if ($counterSummary -ne $lastPrinted -or ((Get-Date) - $lastPrintedAt).TotalSeconds -ge 60) {
                $printedNow = $true
                Write-Host "[$((Get-Date).ToString('HH:mm:ss'))] Upload verified - $counterSummary" -ForegroundColor Green
                $lastPrinted = $counterSummary
                $lastPrintedAt = Get-Date
            }
            if ($status.historyComplete -eq $false -and $printedNow) {
                Write-Host 'Sejarah panggilan sedang dilengkapkan. Portal menggunakan data semasa dan panggilan yang telah direkodkan.' -ForegroundColor Yellow
            }
        }
    } catch {
        $code=''
        $errorBody=$null
        try { $errorBody=($_.ErrorDetails.Message | ConvertFrom-Json); $code=$errorBody.error } catch {}
        if ($code -eq 'OWNER_BUSY') {
            Set-UploadState 'busy'
            Write-Host 'RxOTG sedang aktif pada PC lain. Hentikan RxOTG di PC tersebut sebelum meneruskan.'
            exit 3
        }
        elseif ($code -eq 'INSTANCE_RETIRED') { Set-UploadState 'retired'; Write-Host 'Sesi penghantaran ini telah tamat. Tekan Q dan buka semula RxOTG selepas PC lain berhenti.'; exit 3 }
        elseif ($code -eq 'UPGRADE_REQUIRED') { Set-UploadState 'upgrade'; Write-Host 'Kemas kini kod Worker v2.0.'; exit 4 }
        elseif ($code -eq 'CLOCK_SKEW') {
            # skewSeconds also includes the snapshot's age, so judge the PC
            # clock against the Worker's own time before blaming it.
            $skew = $null
            try { $skew = [int][Math]::Round(([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$errorBody.serverTimeMs) / 1000) } catch {}
            if ($null -ne $skew -and [Math]::Abs($skew) -gt 25) {
                Set-UploadState 'clock' $skew
                Write-Host ("Jam PC tidak tepat ({0} saat berbanding pelayan). Betulkan tarikh dan masa Windows; Uploader akan cuba semula." -f $skew) -ForegroundColor Yellow
            } else {
                Set-UploadState 'unconfirmed'
                Write-Host 'Data Bridge sudah lama dan tidak dihantar. Semak QMS Monitor; Uploader akan cuba semula.'
            }
        }
        else { Set-UploadState 'unconfirmed'; Write-Host 'Penghantaran belum disahkan. Semak sambungan, key dan versi portal.' }
    }

    Start-Sleep -Seconds $interval
}
