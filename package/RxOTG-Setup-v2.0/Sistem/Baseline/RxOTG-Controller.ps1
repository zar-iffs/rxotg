[CmdletBinding()]
param(
    [switch]$Simulation,
    [int]$SimulationCycles = 4
)

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'RxOTG - Farmasi KK Sungkai'

$FacilityName = 'Farmasi KK Sungkai'
$DebugPort = 9222
$BridgeStatusUrl = 'http://127.0.0.1:8080/status'
$BridgeHealthUrl = 'http://127.0.0.1:8080/health'
$MonitorUrl = 'http://10.138.2.77/QMS400i/servlet/my.com.gms.qms.mnt4.servlets.CSignOn?param=UI&txtUsrId=&urlRedirect='
$EdgeProfileBase = Join-Path $env:LOCALAPPDATA 'RxOTG\EdgeDebugProfile'

$BridgeScript = Join-Path $PSScriptRoot 'RxOTG-Bridge-Automated.ps1'
$UploaderScript = Join-Path $PSScriptRoot 'RxOTG-Uploader.ps1'
$UploaderConfig = Join-Path $PSScriptRoot 'RxOTG-Uploader.config.json'
$LogDirectory = Join-Path $PSScriptRoot 'Logs'
# Contract with the portal Worker (docs/CONTRACT.md). The build number is NOT compared any more: a PC refuses a Worker only when the
# contract cannot work (Worker protocol below what this PC needs, or this PC older than the Worker's minClient). A Worker without
# a protocol field is a 1.13/R5 Worker, i.e. protocol 1.
$RxOTGProtocol = 2
$RxOTGMinWorkerProtocol = 1

$script:BridgeProcess = $null
$script:UploaderProcess = $null
$script:BridgeOwned = $false
$script:UploaderOwned = $false
$script:StopRequested = $false
$script:LastControllerMessage = 'Memulakan RxOTG...'
$script:ActiveEdgeProfile = $null
$script:MonitorOwned = $false

$script:OwnerToken = [guid]::NewGuid().ToString('N')
$script:MonitorLaunched = $false
$script:HadQmsData = $false
$script:MonitorState = 'unknown'
$script:MonitorMessage = 'Sedang menyemak Monitor RxOTG. Sila tunggu.'
$script:LastMonitorNotice = ''
$script:NextLabel = [datetime]::MinValue
$script:UploadBlocked = $false
$script:ControllerMutex = $null
$script:ClockNotice = ''
$script:ClockOffsetSeconds = $null

function Test-OwnerBeforeStart {
    try {
        $cfg=Get-Content -LiteralPath $UploaderConfig -Raw -Encoding UTF8 | ConvertFrom-Json
        $r=Invoke-RestMethod -Uri ([Uri]::new([Uri]$cfg.uploadUrl,'/api/owner')) -Headers @{Authorization='Bearer '+$cfg.secret} -TimeoutSec 6
    } catch { throw 'Pemilikan portal belum dapat disemak. Semak sambungan, key dan kod Worker v2.0.' }
    if (-not $r.ok) { throw 'Pemilikan portal belum dapat disemak. Semak sambungan, key dan kod Worker v2.0.' }
    $workerProtocol = if ($null -ne $r.protocol) { [int]$r.protocol } else { 1 }
    $workerMinClient = if ($null -ne $r.minClient) { [int]$r.minClient } else { 1 }
    if ($workerProtocol -lt $RxOTGMinWorkerProtocol) { throw 'Kod Worker portal terlalu lama untuk pakej PC ini. Deploy kod Worker v2.0 sebelum menjalankan RxOTG.' }
    if ($RxOTGProtocol -lt $workerMinClient) { throw 'Pakej RxOTG pada PC ini terlalu lama untuk Worker portal. Kemas kini folder operasi PC ini.' }
    # v2.0: the Worker rejects snapshots from a PC clock more than 30 s fast
    # or 90 s slow. Stop here with a clear instruction instead of failing later.
    if ($null -ne $r.serverTimeMs) {
        $pcOffset = [Math]::Round(([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$r.serverTimeMs) / 1000)
        $script:ClockOffsetSeconds = $pcOffset
        if ([Math]::Abs($pcOffset) -gt 25) {
            throw ("Jam PC berbeza {0} saat daripada pelayan RxOTG. Betulkan tarikh dan masa Windows (Settings > Time & language > Date & time > Sync now), kemudian buka semula RxOTG." -f $pcOffset)
        }
    }
    if ($r.active) { throw 'RxOTG sedang aktif pada PC lain. Hentikan RxOTG di PC tersebut sebelum meneruskan.' }
}
function Confirm-LocalOwner {
    try{
        $cfg=Get-Content -LiteralPath $UploaderConfig -Raw -Encoding UTF8|ConvertFrom-Json
        $r=Invoke-RestMethod -Uri ([Uri]::new([Uri]$cfg.uploadUrl,'/api/owner')) -Headers @{Authorization='Bearer '+$cfg.secret;'X-RxOTG-Owner'=$script:OwnerToken} -TimeoutSec 6
        if($r.ok -and $r.active -and -not $r.ownedByRequester){$script:UploadBlocked=$true;$script:BlockedReason='busy'}
        return $r.ok -and $r.active -and $r.ownedByRequester
    }catch{return $false}
}

function Release-PortalOwner {
    param([string]$Owner = $script:OwnerToken)
    try {
        $cfg=Get-Content -LiteralPath $UploaderConfig -Raw | ConvertFrom-Json
        $body=@{owner=$Owner} | ConvertTo-Json -Compress
        $null=Invoke-RestMethod -Method Post -Uri ([Uri]::new([Uri]$cfg.uploadUrl,'/api/owner/release')) -Headers @{Authorization='Bearer '+$cfg.secret} -ContentType 'application/json' -Body $body -TimeoutSec 6
    } catch { Write-ControllerLog 'Pelepasan portal belum disahkan; pemilikan luput selepas 60 saat tanpa penghantaran berjaya.' }
}

function Get-UploadReceipt {
    try {
        $r=Get-Content -LiteralPath (Join-Path $LogDirectory 'Uploader-state.json') -Raw | ConvertFrom-Json
        if ($r.owner -ne $script:OwnerToken) { return $null }
        if ($r.state -in @('busy','retired','upgrade')) { $script:UploadBlocked=$true;$script:BlockedReason=$r.state }
        $script:ClockNotice = if ($r.state -eq 'clock') { [string]$r.detail } else { '' }
        return $r
    } catch { return $null }
}

function Invoke-RxOTGHousekeeping {
    # v2.0: keep old Monitor profiles and logs from growing without limit.
    param([int]$ProfileDays = 7, [int]$LogDays = 30, [long]$ControllerLogMaxBytes = 5MB)
    $removedProfiles = 0; $removedLogs = 0
    try {
        $sessions = $EdgeProfileBase + '-Sessions'
        if (Test-Path -LiteralPath $sessions) {
            $cut = (Get-Date).AddDays(-$ProfileDays)
            foreach ($d in @(Get-ChildItem -LiteralPath $sessions -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Name -notmatch '^[a-f0-9]{32}$' -or $d.LastWriteTime -gt $cut) { continue }
                if (Test-EdgeProfileInUse -ProfilePath $d.FullName) { continue }
                Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $d.FullName)) { $removedProfiles++ }
            }
        }
    } catch {}
    try {
        if (Test-Path -LiteralPath $LogDirectory) {
            $cut = (Get-Date).AddDays(-$LogDays)
            foreach ($f in @(Get-ChildItem -LiteralPath $LogDirectory -File -Filter '*.log' -ErrorAction SilentlyContinue)) {
                if ($f.Name -eq 'RxOTG-Controller.log' -or $f.LastWriteTime -gt $cut) { continue }
                Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $f.FullName)) { $removedLogs++ }
            }
            $main = Join-Path $LogDirectory 'RxOTG-Controller.log'
            if ((Test-Path -LiteralPath $main) -and (Get-Item -LiteralPath $main).Length -gt $ControllerLogMaxBytes) {
                Move-Item -LiteralPath $main -Destination (Join-Path $LogDirectory 'RxOTG-Controller.previous.log') -Force
            }
        }
    } catch {}
    if ($removedProfiles -gt 0 -or $removedLogs -gt 0) {
        Write-ControllerLog ("Penyelenggaraan: {0} profil Monitor lama dan {1} fail log lama dipadam." -f $removedProfiles, $removedLogs)
    }
    return [pscustomobject]@{ Profiles = $removedProfiles; Logs = $removedLogs }
}

function Stop-OrphanedRxOTG {
    # v2.0: this Controller holds the per-PC mutex, so an RxOTG Uploader or
    # RxOTG Monitor still running was left by a Controller closed without Q.
    # Only RxOTG's own processes are matched; staff Edge is never touched.
    $stopped = 0
    for ($i = 0; $i -lt 5; $i++) {
        $p = @(Get-ScriptProcess -ScriptPath $UploaderScript) | Select-Object -First 1
        if ($null -eq $p) { break }
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
        Wait-Process -Id $p.ProcessId -Timeout 3 -ErrorAction SilentlyContinue
        $stopped++
    }
    if ($stopped -gt 0) {
        try {
            $old = Get-Content -LiteralPath (Join-Path $LogDirectory 'Uploader-state.json') -Raw | ConvertFrom-Json
            if ([string]$old.owner -match '^[a-f0-9]{32}$') { Release-PortalOwner -Owner ([string]$old.owner) }
        } catch {}
        Write-ControllerLog ("Uploader lama yang tertinggal dihentikan ({0}) dan pemilikan portal dilepaskan." -f $stopped)
    }
    $edgeStopped = 0
    $sessions = [regex]::Escape($EdgeProfileBase + '-Sessions' + [IO.Path]::DirectorySeparatorChar)
    foreach ($e in @(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match ('--user-data-dir="?' + $sessions) })) {
        Stop-Process -Id $e.ProcessId -Force -ErrorAction SilentlyContinue
        $edgeStopped++
    }
    if ($edgeStopped -gt 0) {
        Write-ControllerLog ("Monitor RxOTG lama yang tertinggal ditutup ({0} proses). Edge staf tidak disentuh." -f $edgeStopped)
        Start-Sleep -Seconds 1
    }
    return [pscustomobject]@{ Uploaders = $stopped; EdgeProcesses = $edgeStopped }
}

function Write-ControllerLog {
    param([string]$Message)

    if (-not (Test-Path $LogDirectory)) {
        New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
    }

    $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Add-Content -LiteralPath (Join-Path $LogDirectory 'RxOTG-Controller.log') -Value $line -Encoding UTF8
}

function Get-EdgePath {
    $candidates = @(
        "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
        "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
    )

    return $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

function Get-RxOTGEdgeProcesses {
    param([string]$ProfilePath = $script:ActiveEdgeProfile)

    if ([string]::IsNullOrWhiteSpace($ProfilePath)) {
        return @()
    }

    $escapedProfile = [Regex]::Escape($ProfilePath)
    $profilePattern = '--user-data-dir=(?:"' + $escapedProfile + '"|' + $escapedProfile + ')(?:\s|$)'

    return @(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match $profilePattern })
}

function Test-EdgeProfileInUse {
    param([Parameter(Mandatory = $true)][string]$ProfilePath)

    return @(Get-RxOTGEdgeProcesses -ProfilePath $ProfilePath).Count -gt 0
}

function Get-FreeEdgeProfile {
    $candidates = @($EdgeProfileBase)
    for ($index = 2; $index -le 10; $index++) {
        $candidates += "$EdgeProfileBase-$index"
    }

    foreach ($candidate in $candidates) {
        if (-not (Test-EdgeProfileInUse -ProfilePath $candidate)) {
            return $candidate
        }
    }

    throw 'Semua profil Edge debug RxOTG sedang digunakan. Tutup window Edge RxOTG lama dan cuba semula.'
}

function Test-DebuggerReady {
    try {
        $version = Invoke-RestMethod -Uri "http://127.0.0.1:$DebugPort/json/version" -TimeoutSec 2
        return -not [string]::IsNullOrWhiteSpace([string]$version.webSocketDebuggerUrl)
    }
    catch {
        return $false
    }
}

function Test-QmsMonitorPage {
    try {
        $pages = @(Invoke-RestMethod -Uri "http://127.0.0.1:$DebugPort/json/list" -TimeoutSec 2)
        return $null -ne ($pages | Where-Object { $u=$null;[Uri]::TryCreate([string]$_.url,[UriKind]::Absolute,[ref]$u) -and $u.Host -eq ([Uri]$MonitorUrl).Host -and $u.AbsolutePath -like '*QMS400i*' } | Select-Object -First 1)
    }
    catch {
        return $false
    }
}

function Start-MonitorProcess {
    param([System.Diagnostics.ProcessStartInfo]$StartInfo)
    return [System.Diagnostics.Process]::Start($StartInfo)
}

function Test-MonitorPortFree {
    $listener=New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback,$DebugPort)
    try {$listener.Start();return $true} catch {return $false} finally {$listener.Stop()}
}

function Open-QmsMonitorWindow {
    param(
        [Parameter(Mandatory = $true)][string]$EdgePath,
        [Parameter(Mandatory = $true)][string]$ProfilePath
    )

    # Use one quoted argument string, matching the previously proven BAT
    # launcher. A dedicated --user-data-dir forces a separate Edge instance
    # even while the staff's ordinary Edge profile is already open.
    $arguments = @(
        '--remote-debugging-address=127.0.0.1',
        "--remote-debugging-port=$DebugPort",
        "--user-data-dir=`"$ProfilePath`"",
        '--profile-directory=Default',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-background-mode',
        '--disable-features=msEdgeFirstRunExperience,msStartupBoost',
        '--disable-session-crashed-bubble',
        '--new-window',
        "`"$MonitorUrl`""
    ) -join ' '

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $EdgePath
    $startInfo.Arguments = $arguments
    $startInfo.UseShellExecute = $true

    if (@(Get-RxOTGEdgeProcesses -ProfilePath $ProfilePath).Count -eq 0) { $script:MonitorOwned=$true }
    $process = Start-MonitorProcess -StartInfo $startInfo
    if ($null -eq $process) {
        throw 'Edge QMS Monitor tidak dapat dibuka.'
    }
}

function Write-MonitorNotice {
    param([string]$Code,[string]$Message)
    if ($script:LastMonitorNotice -ne $Code) {
        Write-ControllerLog $Message
        $script:LastMonitorNotice=$Code
    }
}

function Get-MonitorObservation {
    # Failed process enumeration is unknown, never evidence of a closed monitor.
    try {
        $processes=@(Get-CimInstance Win32_Process -Filter "Name='msedge.exe'" -ErrorAction Stop)
        $escaped=[regex]::Escape($script:ActiveEdgeProfile)
        $pattern='--user-data-dir=(?:"'+$escaped+'"|'+$escaped+')(?:\s|$)'
        $owned=@($processes|Where-Object {$_.CommandLine -and $_.CommandLine -match $pattern})
    } catch {return [pscustomobject]@{Kind='unknown';Pages=@()}}
    if ($owned.Count -eq 0) {
        if ($script:MonitorLaunched) {return [pscustomobject]@{Kind='closed';Pages=@()}}
        return [pscustomobject]@{Kind='unknown';Pages=@()}
    }
    try {
        $pages=@(Invoke-RestMethod -Uri "http://127.0.0.1:$DebugPort/json/list" -TimeoutSec 2)
        $tabs=@($pages|Where-Object {$_.type -eq 'page'})
        if ($tabs.Count -eq 0) {return [pscustomobject]@{Kind='closed';Pages=@()}}
        return [pscustomobject]@{Kind='open';Pages=$tabs}
    } catch {return [pscustomobject]@{Kind='unknown';Pages=@()}}
}

function Set-MonitorLabel {
    param($Pages)
    if ($script:StopRequested -or (Get-Date) -lt $script:NextLabel) {return}
    $script:NextLabel=(Get-Date).AddSeconds(10)
    $eligible=0
    foreach ($page in @($Pages)) {
        $u=$null
        if ($page.type -ne 'page' -or -not $page.webSocketDebuggerUrl -or
            -not [Uri]::TryCreate([string]$page.url,[UriKind]::Absolute,[ref]$u)) {continue}
        # Dedicated profile only; same QMS origin, including login redirects.
        $qms=[Uri]$MonitorUrl
        if ($u.Host -ne $qms.Host -or $u.Port -ne $qms.Port -or $u.Scheme -ne $qms.Scheme) {continue}
        $eligible++
        $ws=New-Object Net.WebSockets.ClientWebSocket
        $cts=New-Object Threading.CancellationTokenSource
        $cts.CancelAfter(2500)
        try {
            $ws.ConnectAsync([Uri]$page.webSocketDebuggerUrl,$cts.Token).GetAwaiter().GetResult()
            $expression=@'
(()=>{const title='RxOTG — Monitor Sistem | MONITOR RxOTG — JANGAN TUTUP';const framed=document.body&&document.body.tagName==='FRAMESET';const wanted=title+(framed?' | Boleh minimumkan. QMS di window lain tidak menggantikan monitor ini.':'');if(document.title!==wanted)document.title=wanted;if(!document.body||framed)return 'title-only';if(!document.getElementById('rxotg-monitor-label')){const n=document.createElement('div');n.id='rxotg-monitor-label';n.setAttribute('role','note');n.style.cssText='position:relative;z-index:2147483647;background:#eef8fa;color:#12374d;padding:10px 16px;font:14px Arial;text-align:center;pointer-events:none;';const strong=document.createElement('strong');strong.textContent='MONITOR RxOTG — JANGAN TUTUP';n.append(strong,document.createElement('br'),document.createTextNode('Boleh minimumkan. QMS di window lain tidak menggantikan monitor ini.'));document.body.prepend(n);}return 'labelled';})()
'@
            $json=@{id=912;method='Runtime.evaluate';params=@{expression=$expression;returnByValue=$true}}|ConvertTo-Json -Compress -Depth 5
            $bytes=[Text.Encoding]::UTF8.GetBytes($json)
            $ws.SendAsync([ArraySegment[byte]]::new($bytes),[Net.WebSockets.WebSocketMessageType]::Text,$true,$cts.Token).GetAwaiter().GetResult()
            # Events can arrive before our reply. Read the matching response, not one arbitrary frame.
            do {
                $buffer=New-Object byte[] 8192
                $stream=New-Object IO.MemoryStream
                try {
                    do {$r=$ws.ReceiveAsync([ArraySegment[byte]]::new($buffer),$cts.Token).GetAwaiter().GetResult();$stream.Write($buffer,0,$r.Count)} while(-not $r.EndOfMessage -and $stream.Length -lt 65536)
                    $reply=[Text.Encoding]::UTF8.GetString($stream.ToArray())|ConvertFrom-Json
                } finally {$stream.Dispose()}
            } while($reply.id -ne 912)
            if ($reply.error -or $reply.result.exceptionDetails) {throw 'label-evaluation'}
            Write-MonitorNotice 'label-ok' 'Label Monitor RxOTG dipasang pada halaman QMS yang sesuai.'
        } catch {
            Write-MonitorNotice 'label-wait' 'Label Monitor belum dapat dipasang; QMS diteruskan. Tajuk/label akan dicuba semula tanpa membuka window.'
        } finally {$ws.Dispose();$cts.Dispose()}
    }
    if ($eligible -eq 0) {Write-MonitorNotice 'label-page-wait' 'Menunggu halaman QMS untuk label Monitor. Tiada window tambahan dibuka.'}
}

function Update-MonitorState {
    if ($script:StopRequested) {return}
    $observation=Get-MonitorObservation
    $script:MonitorState='unknown'
    $script:MonitorMessage='Sedang menyemak Monitor RxOTG. Sila tunggu.'
    if ($observation.Kind -eq 'closed') {
        $script:MonitorState='closed'
        $script:MonitorMessage='Monitor RxOTG telah ditutup. Tekan Q, kemudian buka semula RxOTG melalui shortcut.'
    } elseif ($observation.Kind -eq 'open') {
        $local=Get-BridgeStatus
        if ($local -and -not $local.error -and @(Get-CounterRows -Status $local).Count -gt 0) {
            $script:HadQmsData=$true;$script:MonitorState='connected'
            $script:MonitorMessage='Sambungan QMS disahkan.'
        } elseif ($script:HadQmsData) {
            $script:MonitorState='disconnected'
            $script:MonitorMessage='Sambungan QMS terputus. Jika telah logout atau sesi tamat, tekan Q, kemudian buka semula RxOTG melalui shortcut dan login QMS.'
        } else {
            $script:MonitorState='login'
            $script:MonitorMessage='Sila login QMS dalam Monitor RxOTG.'
        }
        Set-MonitorLabel -Pages $observation.Pages
    }
}

function Start-QmsMonitorSafely {
    if ($script:MonitorLaunched -or $script:StopRequested) {return}
    $edgePath=Get-EdgePath
    if ([string]::IsNullOrWhiteSpace([string]$edgePath)) {throw 'Microsoft Edge tidak ditemui.'}
    if (Test-DebuggerReady) {throw "Sesi debug port $DebugPort masih digunakan. Hentikan Controller lama melalui Q atau tutup Monitor RxOTG lama, kemudian cuba semula. Edge staf tidak ditutup."}
    if (-not (Test-MonitorPortFree)) {throw "Port $DebugPort sedang digunakan. Hentikan sesi debug lama atau rujuk pentadbir; Edge staf tidak ditutup."}
    # A clean per-run RxOTG profile prevents old tabs/session restore from copied installations.
    $script:ActiveEdgeProfile=Join-Path ($EdgeProfileBase+'-Sessions') $script:OwnerToken
    $default=Join-Path $script:ActiveEdgeProfile 'Default'
    [void](New-Item -ItemType Directory -Path $default -Force)
    [IO.File]::WriteAllText((Join-Path $default 'Preferences'),'{"session":{"restore_on_startup":5,"startup_urls":[]},"browser":{"has_seen_welcome_page":true}}',[Text.UTF8Encoding]::new($false))
    Open-QmsMonitorWindow -EdgePath $edgePath -ProfilePath $script:ActiveEdgeProfile
    $script:MonitorLaunched=$true
    $deadline=(Get-Date).AddSeconds(30)
    while ((Get-Date) -lt $deadline) {
        if (Read-QuitKey) {$script:StopRequested=$true;return}
        if ((Test-DebuggerReady) -and (Test-EdgeProfileInUse -ProfilePath $script:ActiveEdgeProfile)) {return}
        Start-Sleep -Milliseconds 750
    }
    # Leave the one launched window available; continue status checks without relaunching.
    Write-ControllerLog 'Monitor telah dilancarkan sekali; debugger belum disahkan. Semak Monitor dan tunggu, atau tekan Q untuk mula semula.'
}


function Get-ScriptProcess {
    param([Parameter(Mandatory = $true)][string]$ScriptPath)

    $escapedPath = [Regex]::Escape([IO.Path]::GetFullPath($ScriptPath))
    return @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.CommandLine -match $escapedPath } |
        Select-Object -First 1)
}

function Start-HiddenPowerShellScript {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [Parameter(Mandatory = $true)][string]$LogPrefix
    )

    if (-not (Test-Path -LiteralPath $ScriptPath)) {
        throw "Fail tidak ditemui: $([IO.Path]::GetFileName($ScriptPath))"
    }

    if (-not (Test-Path -LiteralPath $LogDirectory)) {
        New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
    }

    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $stdout = Join-Path $LogDirectory "$LogPrefix-$stamp.log"
    $stderr = Join-Path $LogDirectory "$LogPrefix-$stamp-error.log"
    $arguments = @(
        '-NoLogo',
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-File', "`"$ScriptPath`""
    )

    if ($ScriptPath -eq $UploaderScript) { $arguments += @('-OwnerToken',$script:OwnerToken,'-ControllerPid',$PID) }
    return Start-Process -FilePath 'powershell.exe'  `
        -ArgumentList $arguments `
        -WindowStyle Hidden `
        -RedirectStandardOutput $stdout `
        -RedirectStandardError $stderr `
        -PassThru
}

function Test-BridgeReady {
    try {
        $health = Invoke-RestMethod -Uri $BridgeHealthUrl -TimeoutSec 2
        if ($null -ne $health.ok) {
            return [bool]$health.ok
        }
        return $true
    }
    catch {
        try {
            $null = Invoke-RestMethod -Uri $BridgeStatusUrl -TimeoutSec 2
            return $true
        }
        catch {
            return $false
        }
    }
}

function Get-BridgeStatus {
    try {
        return Invoke-RestMethod -Uri $BridgeStatusUrl -TimeoutSec 3
    }
    catch {
        return $null
    }
}

function Get-FirstPropertyValue {
    param(
        $Object,
        [string[]]$Names
    )

    if ($null -eq $Object) { return $null }

    foreach ($name in $Names) {
        $property = $Object.PSObject.Properties[$name]
        if ($null -ne $property -and $null -ne $property.Value -and ($property.Value -isnot [string] -or [string]$property.Value -ne '')) {
            return $property.Value
        }
    }

    return $null
}

function Unwrap-StatusObject {
    param($Object)

    $current = $Object
    for ($i = 0; $i -lt 4; $i++) {
        if ($null -eq $current) { break }
        $next = Get-FirstPropertyValue -Object $current -Names @('status', 'data', 'snapshot', 'payload')
        if ($null -eq $next -or $next -is [string] -or $next -is [ValueType]) { break }
        $current = $next
    }
    return $current
}

function Get-CounterRows {
    param($Status)

    $statusObject = Unwrap-StatusObject -Object $Status
    if ($null -eq $statusObject) { return @() }

    $counterCollection = Get-FirstPropertyValue -Object $statusObject -Names @(
        'counters', 'counterStatus', 'counterStatuses', 'CounterStatusList'
    )

    # Read a real wrapper property; array member enumeration can return null entries.
    $wrappedCounters = Get-FirstPropertyValue -Object $counterCollection -Names @('CounterStatus')
    if ($null -ne $wrappedCounters) {
        $counterCollection = $wrappedCounters
    }

    $rows = @()
    foreach ($counter in @($counterCollection)) {
        if ($null -eq $counter) { continue }

        $number = Get-FirstPropertyValue -Object $counter -Names @(
            'counterNo', 'number', 'CounterNo', 'counterNumber', 'id'
        )
        $current = Get-FirstPropertyValue -Object $counter -Names @(
            'current', 'currTicket', 'CurrTicket', 'currentNumber', 'CurrTicketStr'
        )

        # Bridge normalization v3 keeps the latest physical call in
        # lastCalled after the active QMS value returns to null. This is also
        # the value shown by the patient portal.
        if ($null -eq $current -or [string]$current -eq '-' -or [string]$current -eq '') {
            $current = Get-FirstPropertyValue -Object $counter -Names @('lastCalled')
        }

        if ($null -eq $number) {
            $nestedCounter = Get-FirstPropertyValue -Object $counter -Names @('counter', 'IndCounter')
            $number = Get-FirstPropertyValue -Object $nestedCounter -Names @('counterNo', 'CounterNo', 'number')
        }

        if ($null -eq $number) { continue }
        if ($null -eq $current -or [string]$current -eq '-' -or [string]$current -eq '') { $current = 0 }

        $sortNumber = 9999
        $parsedNumber = 0
        if ([int]::TryParse([string]$number, [ref]$parsedNumber)) { $sortNumber = $parsedNumber }

        $rows += [pscustomobject]@{
            Number = [string]$number
            Current = [string]$current
            SortNumber = $sortNumber
        }
    }

    if ($rows.Count -eq 0) {
        $singleCounter = Get-FirstPropertyValue -Object $statusObject -Names @('currentCounter')
        $singleNumber = Get-FirstPropertyValue -Object $statusObject -Names @('currentNumber')
        if ($null -ne $singleCounter) {
            $counterDigits = [Regex]::Match([string]$singleCounter, '\d+').Value
            if ([string]::IsNullOrWhiteSpace($counterDigits)) { $counterDigits = [string]$singleCounter }
            if ($null -eq $singleNumber -or [string]$singleNumber -eq '') { $singleNumber = 0 }
            $rows += [pscustomobject]@{ Number = $counterDigits; Current = [string]$singleNumber; SortNumber = 9999 }
        }
    }

    return @($rows | Sort-Object SortNumber, Number)
}

function Get-CounterSignature {
    param($Status)

    $rows = @(Get-CounterRows -Status $Status)
    if ($rows.Count -eq 0) { return '' }
    return (($rows | ForEach-Object { 'K{0}={1}' -f $_.Number, $_.Current }) -join '|')
}

function Get-WorkerStatusUrl {
    if (-not (Test-Path -LiteralPath $UploaderConfig)) { return $null }

    try {
        $config = Get-Content -LiteralPath $UploaderConfig -Raw -Encoding UTF8 | ConvertFrom-Json
        $uploadUrl = [string]$config.uploadUrl
        $secret = [string]$config.secret
        $uri = $null

        if (-not [Uri]::TryCreate($uploadUrl, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
            throw 'uploadUrl tidak sah.'
        }
        if ($secret.Length -lt 24) {
            throw 'Secret uploader tidak sah.'
        }

        return [Uri]::new($uri, '/api/status').AbsoluteUri
    }
    catch {
        throw 'Konfigurasi Uploader tidak sah. Semak melalui Kod & Key Portal RxOTG.'
    }
}

function Get-RemoteStatus {
    param([string]$StatusUrl)

    if ([string]::IsNullOrWhiteSpace($StatusUrl)) { return $null }
    try {
        return Invoke-RestMethod -Uri $StatusUrl -TimeoutSec 6
    }
    catch {
        return $null
    }
}

function Test-ProcessAlive {
    param($Process)

    if ($null -eq $Process) { return $false }
    try {
        return $null -ne (Get-Process -Id $Process.Id -ErrorAction Stop)
    }
    catch {
        return $false
    }
}

function Write-StateLine {
    param(
        [string]$Label,
        [string]$State,
        [ConsoleColor]$Color
    )

    Write-Host (' {0,-18}' -f $Label) -NoNewline
    Write-Host ('{0}' -f $State) -ForegroundColor $Color
}

function Show-ControllerScreen {
    param(
        [bool]$MonitorReady,
        [bool]$BridgeReady,
        [bool]$UploaderRunning,
        [bool]$PortalOnline,
        [bool]$UploadMatched,
        $LocalStatus
    )

    Clear-Host
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host ' RxOTG - Your pharmacy queue, on the go.' -ForegroundColor Cyan
    Write-Host " $FacilityName" -ForegroundColor White
    Write-Host '==================================================' -ForegroundColor DarkCyan
    Write-Host ''

    switch ($script:MonitorState) {
        'connected' { Write-StateLine 'QMS Monitor' '[ BERSAMBUNG ]' Green }
        'closed' { Write-StateLine 'QMS Monitor' '[ DITUTUP ]' Red }
        'disconnected' { Write-StateLine 'QMS Monitor' '[ TERPUTUS ]' Yellow }
        'login' { Write-StateLine 'QMS Monitor' '[ MENUNGGU LOGIN ]' Yellow }
        default { Write-StateLine 'QMS Monitor' '[ MENUNGGU SEMAKAN ]' Yellow }
    }

    if ($BridgeReady) {
        Write-StateLine 'QMS Bridge' '[ BERJALAN ]' Green
    }
    else {
        Write-StateLine 'QMS Bridge' '[ MENYAMBUNG... ]' Yellow
    }

    if ($UploaderRunning -and $UploadMatched) {
        Write-StateLine 'Cloud Uploader' '[ LIVE ]' Green
    }
    elseif ($UploaderRunning) {
        Write-StateLine 'Cloud Uploader' '[ BERJALAN ]' Yellow
    }
    else {
        Write-StateLine 'Cloud Uploader' '[ TERHENTI ]' Red
    }

    if ($PortalOnline) {
        Write-StateLine 'Portal' '[ ONLINE ]' Green
    }
    else {
        Write-StateLine 'Portal' '[ BELUM DISAHKAN ]' Yellow
    }

    Write-Host ''
    Write-Host ' Nombor panggilan semasa' -ForegroundColor Cyan
    Write-Host ' ------------------------'

    $rows = @(Get-CounterRows -Status $LocalStatus)
    if ($rows.Count -eq 0) {
        Write-Host ' Menunggu data kaunter...' -ForegroundColor Yellow
    }
    else {
        foreach ($row in $rows) {
            Write-Host (' Kaunter {0,-8}: {1}' -f $row.Number, $row.Current) -ForegroundColor White
        }
    }

    Write-Host ''
    Write-Host (' Kemas kini Controller: {0}' -f (Get-Date -Format 'dd/MM/yyyy HH:mm:ss')) -ForegroundColor DarkGray
    Write-Host (' {0}' -f $script:LastControllerMessage) -ForegroundColor DarkGray
    if ($script:MonitorState -ne 'connected') { Write-Host (' {0}' -f $script:MonitorMessage) -ForegroundColor Yellow }
    Write-Host ''
    Write-Host ' Jangan tutup Controller dan Monitor RxOTG.' -ForegroundColor DarkGray
    Write-Host ' Boleh minimumkan kedua-duanya.' -ForegroundColor DarkGray
    Write-Host ' Jalankan RxOTG pada satu PC sahaja.' -ForegroundColor DarkGray
    Write-Host ' Tekan Q untuk hentikan RxOTG.' -ForegroundColor DarkGray
}

function Read-QuitKey {
    try {
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            return $key.Key -eq [ConsoleKey]::Q
        }
    }
    catch { }
    return $false
}

function Stop-OwnedProcesses {
    if ($script:MonitorOwned) {
        foreach ($p in @(Get-RxOTGEdgeProcesses)) {
            Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
            Wait-Process -Id $p.ProcessId -Timeout 3 -ErrorAction SilentlyContinue
        }
    }
    if ($script:UploaderOwned -and (Test-ProcessAlive -Process $script:UploaderProcess)) {
        Stop-Process -Id $script:UploaderProcess.Id -Force -ErrorAction SilentlyContinue
        try {$null=$script:UploaderProcess.WaitForExit(3000);$script:UploaderProcess.Dispose()} catch {}
    }
    if ($script:BridgeOwned -and (Test-ProcessAlive -Process $script:BridgeProcess)) {
        Stop-Process -Id $script:BridgeProcess.Id -Force -ErrorAction SilentlyContinue
        try {$null=$script:BridgeProcess.WaitForExit(3000);$script:BridgeProcess.Dispose()} catch {}
    }
}

function Invoke-Simulation {
    # Verify the exact bridge/Worker schema used in production. The Worker
    # wraps the uploaded bridge snapshot inside the status property.
    $localSchemaSample = [pscustomobject]@{ counters = @(
        [pscustomobject]@{ id = '1'; open = $true; current = $null; lastCalled = '2010' },
        [pscustomobject]@{ id = '2'; open = $false; current = $null; lastCalled = $null },
        [pscustomobject]@{ id = '3'; open = $false; current = $null; lastCalled = $null }
    ) }
    $remoteSchemaSample = [pscustomobject]@{
        ok = $true
        stale = $false
        status = $localSchemaSample
    }
    $expectedSignature = 'K1=2010|K2=0|K3=0'
    $localSchemaSignature = Get-CounterSignature -Status $localSchemaSample
    $remoteSchemaSignature = Get-CounterSignature -Status $remoteSchemaSample
    if ($localSchemaSignature -ne $expectedSignature -or $remoteSchemaSignature -ne $expectedSignature) {
        throw "Simulasi parser gagal. Local=$localSchemaSignature Remote=$remoteSchemaSignature"
    }

    $states = @(
        [pscustomobject]@{ Monitor = $true; Bridge = $false; Uploader = $false; Portal = $false; Match = $false; Counters = @() },
        [pscustomobject]@{ Monitor = $true; Bridge = $true; Uploader = $true; Portal = $false; Match = $false; Counters = @(
            [pscustomobject]@{ counterNo = 1; current = 0 },
            [pscustomobject]@{ counterNo = 2; current = 2019 },
            [pscustomobject]@{ counterNo = 3; current = 0 }
        ) },
        [pscustomobject]@{ Monitor = $true; Bridge = $true; Uploader = $true; Portal = $true; Match = $true; Counters = @(
            [pscustomobject]@{ number = 1; current = 0 },
            [pscustomobject]@{ number = 2; current = 2019 },
            [pscustomobject]@{ number = 3; current = 0 }
        ) },
        [pscustomobject]@{ Monitor = $true; Bridge = $true; Uploader = $true; Portal = $true; Match = $true; Counters = @(
            [pscustomobject]@{ CounterNo = 1; CurrTicket = 2063 },
            [pscustomobject]@{ CounterNo = 2; CurrTicket = 2019 },
            [pscustomobject]@{ CounterNo = 3; CurrTicketStr = '-' }
        ) }
    )

    $count = [Math]::Max(1, [Math]::Min($SimulationCycles, $states.Count))
    for ($i = 0; $i -lt $count; $i++) {
        $state = $states[$i]
        $status = [pscustomobject]@{ counters = $state.Counters }
        $script:LastControllerMessage = 'SIMULASI - tiada proses sebenar dilancarkan.'
        Show-ControllerScreen -MonitorReady $state.Monitor -BridgeReady $state.Bridge `
            -UploaderRunning $state.Uploader -PortalOnline $state.Portal `
            -UploadMatched $state.Match -LocalStatus $status
        Start-Sleep -Milliseconds 500
    }

    Write-Host ''
    Write-Host ' SIMULASI LULUS' -ForegroundColor Green
    return
}

if ($Simulation) {
    Invoke-Simulation
    exit 0
}

try {
    foreach ($requiredFile in @($BridgeScript, $UploaderScript, $UploaderConfig)) {
        if (-not (Test-Path -LiteralPath $requiredFile)) {
            throw "Fail diperlukan tidak ditemui: $([IO.Path]::GetFileName($requiredFile))"
        }
    }

    $script:ControllerMutex=New-Object Threading.Mutex($false,'Local\RxOTG-Controller-9222')
    if (-not $script:ControllerMutex.WaitOne(0)) { $script:ControllerMutex.Dispose();$script:ControllerMutex=$null;throw 'RxOTG sudah berjalan pada PC ini.' }
    $null = Invoke-RxOTGHousekeeping
    $null = Stop-OrphanedRxOTG
    $workerStatusUrl = Get-WorkerStatusUrl
    Test-OwnerBeforeStart

    $script:LastControllerMessage = 'Membuka QMS Monitor...'
    Show-ControllerScreen -MonitorReady $false -BridgeReady $false -UploaderRunning $false `
        -PortalOnline $false -UploadMatched $false -LocalStatus $null

    Start-QmsMonitorSafely
    if($script:StopRequested){return}
    Write-ControllerLog 'Edge QMS Monitor dan debugger port 9222 disahkan.'

    $existingBridge = @(Get-ScriptProcess -ScriptPath $BridgeScript) | Select-Object -First 1
    if ($null -ne $existingBridge -and (Test-BridgeReady)) {
        $script:BridgeProcess = Get-Process -Id $existingBridge.ProcessId -ErrorAction SilentlyContinue
        $script:BridgeOwned = $true
        $script:LastControllerMessage = 'Bridge sedia ada digunakan semula.'
    }
    else {
        if ($null -ne $existingBridge) {
            Stop-Process -Id $existingBridge.ProcessId -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
        $script:BridgeProcess = Start-HiddenPowerShellScript -ScriptPath $BridgeScript -LogPrefix 'Bridge'
        $script:BridgeOwned = $true
        $script:LastControllerMessage = 'Login QMS jika diminta. Menunggu Bridge...'
    }

    $nextBridgeRestart = (Get-Date).AddSeconds(20)

    while (-not (Test-BridgeReady)) {
        Update-MonitorState
        if($script:StopRequested){break}
        Show-ControllerScreen -MonitorReady (Test-DebuggerReady) -BridgeReady $false `
            -UploaderRunning $false -PortalOnline $false -UploadMatched $false -LocalStatus $null

        if (Read-QuitKey) { $script:StopRequested = $true; break }

        if ((Get-Date) -ge $nextBridgeRestart) {
            if ($script:BridgeOwned -and (Test-ProcessAlive -Process $script:BridgeProcess)) {
                Stop-Process -Id $script:BridgeProcess.Id -Force -ErrorAction SilentlyContinue
            }
            $script:BridgeProcess = Start-HiddenPowerShellScript -ScriptPath $BridgeScript -LogPrefix 'Bridge'
            $script:BridgeOwned = $true
            $nextBridgeRestart = (Get-Date).AddSeconds(20)
            Write-ControllerLog 'Bridge belum sedia; cubaan sambungan semula dibuat.'
        }

        Start-Sleep -Seconds 2
    }

    if ($script:StopRequested) { return }
    Write-ControllerLog 'QMS Bridge disahkan melalui endpoint tempatan.'

    $existingUploader = @(Get-ScriptProcess -ScriptPath $UploaderScript) | Select-Object -First 1
    if ($null -ne $existingUploader) {
        throw 'Uploader terdahulu masih berjalan. Hentikan Controller lama melalui Q dahulu.'
    }
    else {
        $script:UploaderProcess = Start-HiddenPowerShellScript -ScriptPath $UploaderScript -LogPrefix 'Uploader'
        $script:UploaderOwned = $true
        $script:LastControllerMessage = 'Bridge bersambung. Menunggu pengesahan upload...'
        Write-ControllerLog 'Cloud Uploader dimulakan di background.'
    }

    $lastBridgeRestart = Get-Date
    $lastUploaderRestart = Get-Date
    while (-not $script:StopRequested) {
        Update-MonitorState
        if($script:StopRequested){break}
        $receipt=Get-UploadReceipt
        $monitorReady = (Test-DebuggerReady) -and (@(Get-RxOTGEdgeProcesses).Count -gt 0)
        $bridgeReady = Test-BridgeReady

        if (-not $bridgeReady -and ((Get-Date) - $lastBridgeRestart).TotalSeconds -ge 15) {
            $runningBridge = @(Get-ScriptProcess -ScriptPath $BridgeScript) | Select-Object -First 1
            if ($null -ne $runningBridge) {
                Stop-Process -Id $runningBridge.ProcessId -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 1
            }
            $script:BridgeProcess = Start-HiddenPowerShellScript -ScriptPath $BridgeScript -LogPrefix 'Bridge'
            $script:BridgeOwned = $true
            $lastBridgeRestart = Get-Date
            $script:LastControllerMessage = 'Bridge terputus. Cubaan sambungan semula dibuat.'
            Write-ControllerLog 'Bridge terputus dan telah dimulakan semula.'
        }

        $localStatus = if ($bridgeReady) { Get-BridgeStatus } else { $null }

        $uploaderRunning = Test-ProcessAlive -Process $script:UploaderProcess
        if (-not $script:UploadBlocked -and -not $uploaderRunning -and ((Get-Date) - $lastUploaderRestart).TotalSeconds -ge 10) {
            $script:UploaderProcess = Start-HiddenPowerShellScript -ScriptPath $UploaderScript -LogPrefix 'Uploader'
            $script:UploaderOwned = $true
            $lastUploaderRestart = Get-Date
            $uploaderRunning = $true
            $script:LastControllerMessage = 'Uploader dimulakan semula secara automatik.'
            Write-ControllerLog 'Uploader terhenti dan telah dimulakan semula.'
        }

        $remoteStatus = Get-RemoteStatus -StatusUrl $workerStatusUrl
        $portalOnline = $null -ne $remoteStatus
        $remoteStaleProperty = if ($portalOnline) { $remoteStatus.PSObject.Properties['stale'] } else { $null }
        $remoteFresh = $portalOnline -and ($null -eq $remoteStaleProperty -or -not [bool]$remoteStaleProperty.Value)

        # Bridge, Uploader and Controller each poll on their own cycle. Exact
        # counter snapshots can therefore be one cycle apart even while the
        # patient portal is updating correctly. Treat the upload as LIVE when
        # the complete chain is running and the Worker confirms fresh data.
        $receiptFresh=$null -ne $receipt -and $receipt.state -eq 'live' -and ([DateTime]::UtcNow-[DateTime]::Parse($receipt.at).ToUniversalTime()).TotalSeconds -lt 15
        $ownerConfirmed=Confirm-LocalOwner
        $uploadMatched = ($script:MonitorState -eq 'connected') -and $bridgeReady -and $uploaderRunning -and $remoteFresh -and $receiptFresh -and $ownerConfirmed -and -not $script:UploadBlocked

        if ($script:UploadBlocked) {
            $script:LastControllerMessage=switch($script:BlockedReason){
                'busy' {'RxOTG sedang aktif pada PC lain. Hentikan PC tersebut, tekan Q di sini dan buka semula.'}
                'retired' {'Sesi ini telah tamat. Tekan Q dan buka semula RxOTG selepas PC lain berhenti.'}
                'upgrade' {'Versi penghantaran tidak sepadan. Tekan Q dan semak pakej serta kod Worker v2.0.'}
                default {'Penghantaran belum disahkan. Tekan Q dan semak sambungan.'}
            }
        }
        elseif ($script:ClockNotice) {
            $script:LastControllerMessage = ("Jam PC tidak tepat ({0} saat). Betulkan tarikh dan masa Windows: Settings > Time & language > Sync now." -f $script:ClockNotice)
        }
        elseif ($uploadMatched) {
            $script:LastControllerMessage = 'Semua sistem berjalan. Upload telah disahkan.'
        }
        elseif ($uploaderRunning -and $portalOnline) {
            $script:LastControllerMessage = 'Uploader berjalan. Data sedang diselaraskan.'
        }
        elseif (-not $bridgeReady) {
            $script:LastControllerMessage = 'Sambungan Bridge terputus. Semak QMS Monitor.'
        }
        else{$script:LastControllerMessage='Penghantaran belum disahkan. Semak sambungan portal dan login Monitor QMS.'}

        Show-ControllerScreen -MonitorReady $monitorReady -BridgeReady $bridgeReady `
            -UploaderRunning $uploaderRunning -PortalOnline $portalOnline `
            -UploadMatched $uploadMatched -LocalStatus $localStatus

        if (Read-QuitKey) { $script:StopRequested = $true; break }
        Start-Sleep -Seconds 3
    }
}
catch {
    Write-ControllerLog "RALAT: $($_.Exception.Message)"
    Write-Host ''
    Write-Host '==================================================' -ForegroundColor Red
    Write-Host ' RxOTG TIDAK DAPAT DIMULAKAN' -ForegroundColor Red
    Write-Host '==================================================' -ForegroundColor Red
    Write-Host ''
    Write-Host $_.Exception.Message -ForegroundColor Yellow
    Write-Host ''
    Write-Host 'Semak log dalam folder Logs, log masuk QMS Monitor, kemudian buka Start-RxOTG-Controller.bat semula.' -ForegroundColor Gray
    Write-Host ''
    Read-Host 'Tekan ENTER untuk tutup'
    exit 1
}
finally {
    $script:StopRequested=$true
    if ($script:ControllerMutex) {
        Stop-OwnedProcesses
        Release-PortalOwner
        $script:ControllerMutex.ReleaseMutex();$script:ControllerMutex.Dispose()
        Write-ControllerLog 'Controller dihentikan oleh pengguna.'
    }
}
