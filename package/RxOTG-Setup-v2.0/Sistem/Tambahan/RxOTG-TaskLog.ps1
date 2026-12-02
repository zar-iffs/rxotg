param(
    [string]$Folder = $PSScriptRoot,   # RxOTG operating folder (holds RxOTG-Uploader.config.json)
    [int]$EveryMinutes = 0,            # 0 = run once; e.g. 30 = keep running and save every 30 minutes
    [int]$KeepWeeks = 4,
    [switch]$Install,                  # create the Windows Startup shortcut (runs hidden every 30 min after login) and start it now
    [switch]$Uninstall,                # remove that shortcut and stop the running log
    [string]$StartupDir = [Environment]::GetFolderPath('Startup'),
    [switch]$NoStart                   # with -Install: create the shortcut only (used by tests)
)
# RxOTG 2.0 - weekly task log (separate tool; does not touch the calling path, Launcher, Bridge, Controller or Uploader).
# Reads the portal address and key from RxOTG-Uploader.config.json (read only), fetches /api/tasks, and keeps one CSV per week
# (Monday to Sunday, Malaysian time) in Logs\Tasks. Only the newest $KeepWeeks weekly files are kept.
# Patient name, phone number and patient note are NOT written: the patient is told those are deleted within 7 days.
$ErrorActionPreference = 'Stop'
$logDir = Join-Path $Folder 'Logs\Tasks'
$errFile = Join-Path $logDir 'TaskLog-ralat.txt'
$myt = [TimeSpan]::FromHours(8)
$header = @('Rujukan', 'Dibuat (MYT)', 'Pilihan', 'Sub-pilihan', 'Tiket', 'Status', 'Diurus oleh', 'Masa status (MYT)', 'Catatan staf')
$legacy = @{ vas = 'Perkhidmatan Nilai Tambah Farmasi (ambil ubat tanpa menunggu)'; med_enquiry = 'Pertanyaan ubat'; med_check = 'Semakan ubat'; med_counsel = 'Kaunseling ubat'
    device_counsel = 'Kaunseling peranti ubat'; device_check = 'Semakan peranti ubat'; enquiry = 'Pertanyaan am dan lain-lain'; other = 'Lain-lain' }
$legacySub = @{ pen_insulin = 'Pen insulin'; inhaler = 'Inhaler (pam)'; other = 'Lain-lain' }

function Write-Err([string]$m) {
    try { [void](New-Item -ItemType Directory -Path $logDir -Force); Add-Content -LiteralPath $errFile -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $m) -Encoding UTF8 } catch {}
}
function To-Myt([string]$iso) { if (-not $iso) { return $null }; return ([DateTimeOffset]::Parse($iso, [Globalization.CultureInfo]::InvariantCulture)).ToOffset($myt) }
function Csv([object]$v) { $s = [string]$v; if ($s -match '^[=+\-@]') { $s = "'" + $s }; return '"' + $s.Replace('"', '""') + '"' }   # quote, and stop Excel formulas
function Read-Week([string]$path) {
    $map = [ordered]@{}
    if (Test-Path -LiteralPath $path) {
        foreach ($r in (Import-Csv -LiteralPath $path -Encoding UTF8)) { $map[[string]$r.'Rujukan' + '|' + [string]$r.'Dibuat (MYT)'] = $r }
    }
    return $map
}
function Save-Once {
    $cfgPath = Join-Path $Folder 'RxOTG-Uploader.config.json'
    if (-not (Test-Path -LiteralPath $cfgPath)) { throw 'RxOTG-Uploader.config.json tidak ditemui. Jalankan dari folder operasi RxOTG.' }
    $cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $cfg.uploadUrl -or -not $cfg.secret) { throw 'Konfigurasi tidak lengkap (alamat portal atau key).' }
    $base = ([Uri][string]$cfg.uploadUrl).GetLeftPart([UriPartial]::Authority)
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
    $resp = Invoke-RestMethod -Uri ($base + '/api/tasks') -Headers @{ Authorization = 'Bearer ' + [string]$cfg.secret } -TimeoutSec 30 -UseBasicParsing
    if (-not $resp.ok) { throw 'Portal menolak permintaan senarai tugasan.' }
    [void](New-Item -ItemType Directory -Path $logDir -Force)
    $weeks = @{}
    foreach ($q in @($resp.requests)) {
        $made = To-Myt $q.created_at; if (-not $made) { continue }
        $monday = $made.Date.AddDays( - (([int]$made.DayOfWeek + 6) % 7))
        $file = Join-Path $logDir ('Tugasan-minggu-' + $monday.ToString('yyyy-MM-dd') + '.csv')
        if (-not $weeks.ContainsKey($file)) { $weeks[$file] = Read-Week $file }
        $when = To-Myt $q.handled_at
        $type = if ($q.type_label) { [string]$q.type_label } elseif ($legacy.ContainsKey([string]$q.type)) { $legacy[[string]$q.type] } else { [string]$q.type }
        $sub = if ($q.sub_label) { [string]$q.sub_label } elseif ($q.device_kind -and $legacySub.ContainsKey([string]$q.device_kind)) { $legacySub[[string]$q.device_kind] } else { [string]$q.device_kind }
        $row = [pscustomobject][ordered]@{
            'Rujukan' = [string]$q.ref; 'Dibuat (MYT)' = $made.ToString('yyyy-MM-dd HH:mm'); 'Pilihan' = $type; 'Sub-pilihan' = $sub; 'Tiket' = [string]$q.ticket
            'Status' = @{ baru = 'Baharu'; diurus = 'Diurus'; selesai = 'Selesai' }[[string]$q.status]; 'Diurus oleh' = [string]$q.handled_by
            'Masa status (MYT)' = $(if ($when) { $when.ToString('yyyy-MM-dd HH:mm') } else { '' }); 'Catatan staf' = [string]$q.remark
        }
        $weeks[$file][$row.'Rujukan' + '|' + $row.'Dibuat (MYT)'] = $row   # newest state wins; rows the portal already deleted stay as last seen
    }
    foreach ($file in $weeks.Keys) {
        $lines = New-Object Collections.Generic.List[string]
        $lines.Add(($header | ForEach-Object { Csv $_ }) -join ',')
        foreach ($r in ($weeks[$file].Values | Sort-Object { $_.'Dibuat (MYT)' }, { $_.'Rujukan' })) { $lines.Add((($header | ForEach-Object { Csv $r.$_ }) -join ',')) }
        $tmp = $file + '.tmp'; [IO.File]::WriteAllText($tmp, (($lines -join "`r`n") + "`r`n"), [Text.UTF8Encoding]::new($true)); Move-Item -LiteralPath $tmp -Destination $file -Force
    }
    # housekeeping: keep only the newest weekly files
    $all = @(Get-ChildItem -LiteralPath $logDir -Filter 'Tugasan-minggu-*.csv' -File | Where-Object { $_.Name -match '^Tugasan-minggu-\d{4}-\d{2}-\d{2}\.csv$' } | Sort-Object Name -Descending)
    if ($all.Count -gt $KeepWeeks) { $all | Select-Object -Skip $KeepWeeks | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force } }
    return @($resp.requests).Count
}

$lnkName = 'RxOTG Log Tugasan.lnk'
function Stop-TaskLog {
    try { Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction Stop | Where-Object { $_.CommandLine -like '*RxOTG-TaskLog.ps1*' -and $_.ProcessId -ne $PID } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } } catch {}
}
if ($Install -or $Uninstall) {
    $lnk = Join-Path $StartupDir $lnkName
    if ($Uninstall) {
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
        Stop-TaskLog
        Write-Host 'Log tugasan automatik dibuang. Fail log sedia ada dalam Logs\Tasks tidak dipadam.'; exit 0
    }
    $Folder = (Resolve-Path -LiteralPath $Folder).Path
    if (-not (Test-Path -LiteralPath (Join-Path $Folder 'RxOTG-Uploader.config.json'))) { Write-Host 'RxOTG-Uploader.config.json tidak ditemui. Salin fail log tugasan ke folder operasi RxOTG dahulu.'; exit 1 }
    $self = Join-Path $Folder 'RxOTG-TaskLog.ps1'
    if (-not (Test-Path -LiteralPath $self)) { Write-Host 'RxOTG-TaskLog.ps1 mesti berada dalam folder operasi RxOTG.'; exit 1 }
    $ps = $env:SystemRoot.TrimEnd('\') + '\System32\WindowsPowerShell\v1.0\powershell.exe'
    $runArgs = '-NoLogo -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $self + '" -Folder "' + $Folder + '" -EveryMinutes 30'
    [void](New-Item -ItemType Directory -Path $StartupDir -Force)
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($lnk); $s.TargetPath = $ps; $s.Arguments = $runArgs; $s.WorkingDirectory = $Folder; $s.WindowStyle = 7; $s.Description = 'RxOTG - log tugasan mingguan (setiap 30 minit)'; $s.Save()
    if (-not $NoStart) { Stop-TaskLog; Start-Process -FilePath $ps -ArgumentList $runArgs -WindowStyle Hidden }
    Write-Host 'Log tugasan automatik dipasang. Ia bermula sendiri setiap kali log masuk Windows dan menyimpan log setiap 30 minit.'; exit 0
}

$mutex = New-Object Threading.Mutex($false, 'Local\RxOTG-TaskLog')
$got = $false; try { $got = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $got = $true }   # a force-closed earlier run leaves the mutex abandoned
if (-not $got) { Write-Host 'Log tugasan sudah berjalan.'; exit 0 }
try {
    do {
        try { $n = Save-Once; Write-Host ((Get-Date).ToString('HH:mm') + '  Log tugasan disimpan (' + $n + ' permintaan dalam portal).') }
        catch { $m = $_.Exception.Message; Write-Err $m; Write-Host ('Log tugasan gagal: ' + $m) }
        if ($EveryMinutes -gt 0) { Start-Sleep -Seconds ([Math]::Max(5, $EveryMinutes) * 60) }
    } while ($EveryMinutes -gt 0)
} finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
