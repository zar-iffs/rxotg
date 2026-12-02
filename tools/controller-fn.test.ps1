param([string]$Controller, [string]$Work, [string]$Key)
$ErrorActionPreference = 'Stop'
$ast = [Management.Automation.Language.Parser]::ParseFile($Controller, [ref]$null, [ref]$null)
$want = 'Test-OwnerBeforeStart','Invoke-RxOTGHousekeeping','Stop-OrphanedRxOTG','Release-PortalOwner','Get-UploadReceipt','Test-EdgeProfileInUse','Get-RxOTGEdgeProcesses'
foreach ($f in $ast.FindAll({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) { if ($f.Name -in $want) { . ([scriptblock]::Create($f.Extent.Text)) } }
$results = @(); function Check($n, $ok, $d = '') { $script:results += [pscustomobject]@{ name = $n; ok = [bool]$ok; detail = "$d" }; Write-Host (($(if ($ok) { 'PASS ' } else { 'FAIL ' })) + $n + $(if ($d) { ' - ' + $d })) }
$script:Log = @(); function Write-ControllerLog($Message) { $script:Log += $Message }
function Convert-TestUri($u) { ([string]$u) -replace '^https://[a-z0-9.-]+\.test', 'http://127.0.0.1:8787' }
function Invoke-RestMethod { param($Uri, $Method = 'Get', $Headers, $Body, $ContentType, $TimeoutSec = 10)
  $p = @{ Uri = (Convert-TestUri $Uri); Method = $Method; TimeoutSec = $TimeoutSec }; if ($Headers) { $p.Headers = $Headers }; if ($Body) { $p.Body = $Body; $p.ContentType = $ContentType }
  Microsoft.PowerShell.Utility\Invoke-RestMethod @p }

$root = Join-Path $Work 'RxOTG'; $LogDirectory = Join-Path $root 'Logs'; New-Item -ItemType Directory -Force $LogDirectory | Out-Null
$UploaderScript = Join-Path $root 'RxOTG-Uploader.ps1'; $UploaderConfig = Join-Path $root 'RxOTG-Uploader.config.json'
@{ uploadUrl = 'https://portal.test/api/update'; secret = $Key } | ConvertTo-Json | Set-Content $UploaderConfig
$EdgeProfileBase = Join-Path $Work 'EdgeDebugProfile'; $sess = $EdgeProfileBase + '-Sessions'
$script:OwnerToken = 'c' * 32

# ---- housekeeping ----
$old = (Get-Date).AddDays(-10)
$mk = { param($n, $t) $d = New-Item -ItemType Directory -Force (Join-Path $sess $n); (Get-Item $d).LastWriteTime = $t; $d.FullName }
$pOldFree = & $mk ('a' * 32) $old; $pOldBusy = & $mk ('b' * 32) $old; $pNew = & $mk ('d' * 32) (Get-Date); $pOther = & $mk 'Keep-Me' $old
$script:EdgeProcs = @([pscustomobject]@{ ProcessId = 999001; CommandLine = "msedge.exe --user-data-dir=`"$pOldBusy`" --type=renderer" })
function Get-CimInstance { param($ClassName, $Filter, $ErrorAction) if ($Filter -match 'msedge') { $script:EdgeProcs } else { $script:PsProcs } }
foreach ($n in 'Bridge-old.log','Uploader-new.log','RxOTG-Controller.log') { Set-Content (Join-Path $LogDirectory $n) 'x' }
(Get-Item (Join-Path $LogDirectory 'Bridge-old.log')).LastWriteTime = (Get-Date).AddDays(-40)
(Get-Item (Join-Path $LogDirectory 'RxOTG-Controller.log')).LastWriteTime = (Get-Date).AddDays(-40)
$fs = [IO.File]::OpenWrite((Join-Path $LogDirectory 'RxOTG-Controller.log')); $fs.SetLength(6MB); $fs.Close()
$h = Invoke-RxOTGHousekeeping
Check 'housekeeping removes only an old, unused 32-hex Monitor profile' ((-not (Test-Path $pOldFree)) -and (Test-Path $pOldBusy) -and (Test-Path $pNew) -and (Test-Path $pOther) -and $h.Profiles -eq 1) ("removed $($h.Profiles)")
Check 'housekeeping removes logs older than 30 days, keeps recent ones' ((-not (Test-Path (Join-Path $LogDirectory 'Bridge-old.log'))) -and (Test-Path (Join-Path $LogDirectory 'Uploader-new.log')) -and $h.Logs -eq 1)
Check 'controller log over 5 MB rotates to .previous.log (never deleted)' ((Test-Path (Join-Path $LogDirectory 'RxOTG-Controller.previous.log')) -and -not (Test-Path (Join-Path $LogDirectory 'RxOTG-Controller.log')))

# ---- orphan cleanup ----
$script:Stopped = @()
function Stop-Process { param($Id, [switch]$Force, $ErrorAction) $script:Stopped += $Id; if ($script:PsProcs -and $script:PsProcs[0].ProcessId -eq $Id) { $script:PsProcs = @() } }
function Wait-Process { param($Id, $Timeout, $ErrorAction) }
function Start-Sleep { param($Seconds, $Milliseconds) }
function Get-ScriptProcess { param($ScriptPath) $esc = [Regex]::Escape([IO.Path]::GetFullPath($ScriptPath)); @($script:PsProcs | Where-Object { $_.CommandLine -match $esc } | Select-Object -First 1) }
$orphanOwner = if ($env:ORPHAN_OWNER) { $env:ORPHAN_OWNER } else { 'aaaaaaaaaaaaaaaaaaaaaaaaaaaa0003' }
@{ owner = $orphanOwner; state = 'live' } | ConvertTo-Json | Set-Content (Join-Path $LogDirectory 'Uploader-state.json')
$script:PsProcs = @([pscustomobject]@{ ProcessId = 777; CommandLine = "powershell.exe -File `"$UploaderScript`" -OwnerToken $orphanOwner" })
$script:EdgeProcs = @(
  [pscustomobject]@{ ProcessId = 801; CommandLine = "msedge.exe --remote-debugging-port=9222 --user-data-dir=`"$sess$([IO.Path]::DirectorySeparatorChar)$('e'*32)`" --new-window" },
  [pscustomobject]@{ ProcessId = 802; CommandLine = 'msedge.exe --profile-directory=Default' },
  [pscustomobject]@{ ProcessId = 803; CommandLine = "msedge.exe --user-data-dir=`"$EdgeProfileBase`"" })
$before = Microsoft.PowerShell.Utility\Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/owner' -Headers @{ Authorization = 'Bearer ' + $Key }
$o = Stop-OrphanedRxOTG
$after = Microsoft.PowerShell.Utility\Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/owner' -Headers @{ Authorization = 'Bearer ' + $Key }
Check 'orphan Uploader from this folder is stopped' (($script:Stopped -contains 777) -and $o.Uploaders -eq 1)
Check 'old portal owner is released' ($before.active -and -not $after.active) ("before active=$($before.active) after active=$($after.active)")
Check 'only RxOTG session Monitor Edge closed; staff Edge and legacy profile untouched' (($script:Stopped -contains 801) -and -not ($script:Stopped -contains 802) -and -not ($script:Stopped -contains 803)) ("stopped " + ($script:Stopped -join ','))
$script:Stopped = @(); $script:PsProcs = @([pscustomobject]@{ ProcessId = 778; CommandLine = 'powershell.exe -File "D:\Other\RxOTG-Uploader.ps1"' }); $script:EdgeProcs = @()
$o2 = Stop-OrphanedRxOTG
Check 'Uploader from another folder is not touched' ($script:Stopped.Count -eq 0 -and $o2.Uploaders -eq 0)

# ---- clock check ----
$r = Microsoft.PowerShell.Utility\Invoke-RestMethod -Uri 'http://127.0.0.1:8787/api/owner' -Headers @{ Authorization = 'Bearer ' + $Key }
$err = $null; try { Test-OwnerBeforeStart } catch { $err = $_.Exception.Message }
Check 'start check passes with a correct clock and free portal' ($null -eq $err) "$err offset=$script:ClockOffsetSeconds"
Microsoft.PowerShell.Utility\Invoke-RestMethod 'http://127.0.0.1:8799/clock?offsetMs=-60000' | Out-Null   # Worker 60 s behind = PC 60 s fast
$err = $null; try { Test-OwnerBeforeStart } catch { $err = $_.Exception.Message }
Check 'start stops with a Malay Sync-now instruction when PC clock is 60 s off' ($err -match 'Jam PC berbeza' -and $err -match 'Sync now') "$err"
Microsoft.PowerShell.Utility\Invoke-RestMethod 'http://127.0.0.1:8799/clock?offsetMs=-20000' | Out-Null
$err = $null; try { Test-OwnerBeforeStart } catch { $err = $_.Exception.Message }
Check 'a 20 s difference is tolerated' ($null -eq $err) "$err offset=$script:ClockOffsetSeconds"
Microsoft.PowerShell.Utility\Invoke-RestMethod 'http://127.0.0.1:8799/clock?offsetMs=0' | Out-Null
@{ owner = $script:OwnerToken; state = 'clock'; detail = '59' } | ConvertTo-Json | Set-Content (Join-Path $LogDirectory 'Uploader-state.json')
$null = Get-UploadReceipt
Check 'Uploader clock state reaches the Controller screen notice' ($script:ClockNotice -eq '59')
$results | ConvertTo-Json | Set-Content (Join-Path $Work 'controller-fn-results.json')
