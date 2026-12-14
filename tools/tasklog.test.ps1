param([string]$Script, [string]$Key, [string]$Work)
# Weekly task log against the lab Worker (real Worker code, D1 simulated). Prints PASS/FAIL lines and a TOTAL.
$ErrorActionPreference = 'Stop'; $B = 'http://127.0.0.1:8787'
$results = @(); function Check($n, $ok, $d = '') { $script:results += [pscustomobject]@{ ok = [bool]$ok }; Write-Host (($(if ($ok) { 'PASS ' } else { 'FAIL ' })) + $n + $(if ($d) { ' - ' + $d })) }
Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue; [void](New-Item -ItemType Directory -Path (Join-Path $Work 'Logs') -Force)
'{"uploadUrl":"' + $B + '/","secret":"' + $Key + '","updateIntervalSeconds":3}' | Set-Content -LiteralPath (Join-Path $Work 'RxOTG-Uploader.config.json') -Encoding UTF8
$opts = (Invoke-RestMethod "$B/api/link-editor" -Headers @{ Authorization = "Bearer $Key" }).content.assistance.options
$vas = $opts | Where-Object id -eq 'vas'
Invoke-RestMethod 'http://127.0.0.1:8799/live?on=1&reset=1' | Out-Null   # live queue: requests need a ticket in it (SEC-003)
$seed = { param($body, $ip) Invoke-RestMethod "$B/api/request" -Method Post -ContentType 'application/json' -Headers @{ 'cf-connecting-ip' = $ip } -Body ($body | ConvertTo-Json -Compress) }
$a = & $seed @{ consent = $true; type = 'vas'; sub = $vas.subs[0].id; ticket = '2064'; name = 'Siti Rahsia'; phone = '0123456789'; note = 'nota pesakit rahsia' } '10.3.0.1'
$r2 = & $seed @{ consent = $true; type = 'med_enquiry'; ticket = '2066'; name = 'Ali Rahsia'; note = '=HYPERLINK("x")' } '10.3.0.2'
$list = (Invoke-RestMethod "$B/api/tasks" -Headers @{ Authorization = "Bearer $Key" }).requests
$idA = ($list | Where-Object ref -eq $a.ref).id
Invoke-RestMethod "$B/api/tasks/update" -Method Post -ContentType 'application/json' -Headers @{ Authorization = "Bearer $Key" } -Body (@{ id = $idA; status = 'diurus'; handledBy = 'Aini' } | ConvertTo-Json) | Out-Null
# five old weekly files + an unrelated file: housekeeping must keep the newest 4 weeks only and leave other files alone
$td = Join-Path $Work 'Logs\Tasks'; [void](New-Item -ItemType Directory -Path $td -Force)
foreach ($d in '2025-01-06', '2025-01-13', '2025-01-20', '2025-01-27', '2025-02-03') { 'x' | Set-Content -LiteralPath (Join-Path $td "Tugasan-minggu-$d.csv") }
'keep me' | Set-Content -LiteralPath (Join-Path $td 'nota-saya.txt')
$out = & pwsh -NoProfile -File $Script -Folder $Work 2>&1 | Out-String
Check 'runs once and reports the number of requests' ($out -match 'Log tugasan disimpan \(2 permintaan') $out.Trim()
$now = [DateTimeOffset]::UtcNow.ToOffset([TimeSpan]::FromHours(8)); $mon = $now.Date.AddDays( - (([int]$now.DayOfWeek + 6) % 7)).ToString('yyyy-MM-dd')
$file = Join-Path $td "Tugasan-minggu-$mon.csv"
Check 'weekly file named after the Monday of this week (Malaysian time)' (Test-Path -LiteralPath $file) $file
$raw = [IO.File]::ReadAllText($file); $bytes = [IO.File]::ReadAllBytes($file)
Check 'UTF-8 with BOM so Excel shows Malay text correctly' ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)
$rows = @(Import-Csv -LiteralPath $file -Encoding UTF8)
Check 'one row per request' ($rows.Count -eq 2) "$($rows.Count)"
$ra = $rows | Where-Object Rujukan -eq $a.ref
Check 'row carries option, sub-option, ticket, status and staff' ($ra.Pilihan -eq $vas.label -and $ra.'Sub-pilihan' -eq $vas.subs[0].label -and $ra.Tiket -eq '2064' -and $ra.Status -eq 'Diurus' -and $ra.'Diurus oleh' -eq 'Aini') ($ra | ConvertTo-Json -Compress)
Check 'patient name, phone and note are never written' (-not ($raw -match 'Rahsia|0123456789|rahsia|HYPERLINK'))
Check 'no portal key in any log file' (-not ((Get-ChildItem -LiteralPath $td -File | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join '' ).Contains($Key))
Invoke-RestMethod "$B/api/tasks/update" -Method Post -ContentType 'application/json' -Headers @{ Authorization = "Bearer $Key" } -Body (@{ id = $idA; status = 'selesai'; remark = '=1+1 beri leaflet' } | ConvertTo-Json) | Out-Null
& pwsh -NoProfile -File $Script -Folder $Work | Out-Null
$rows = @(Import-Csv -LiteralPath $file -Encoding UTF8); $ra = $rows | Where-Object Rujukan -eq $a.ref
Check 'second run updates the same row (no duplicates)' ($rows.Count -eq 2 -and $ra.Status -eq 'Selesai') "$($rows.Count) $($ra.Status)"
Check 'staff remark logged, and a leading = is neutralised for Excel' ($ra.'Catatan staf' -eq "'=1+1 beri leaflet") $ra.'Catatan staf'
$left = @(Get-ChildItem -LiteralPath $td -Filter 'Tugasan-minggu-*.csv' | Sort-Object Name | ForEach-Object Name)
Check 'housekeeping keeps only the newest 4 weekly files' ($left.Count -eq 4 -and $left[-1] -eq "Tugasan-minggu-$mon.csv" -and -not ($left -contains 'Tugasan-minggu-2025-01-06.csv')) ($left -join ', ')
Check 'other files in the folder are left alone' (Test-Path -LiteralPath (Join-Path $td 'nota-saya.txt'))
# rows deleted by the portal (24 h after Selesai / 7 days) stay in the weekly log
$wk = Join-Path $td "Tugasan-minggu-$mon.csv"; $keep = [IO.File]::ReadAllText($wk)
'{"uploadUrl":"' + $B + '/","secret":"KEY_SALAH_UNTUK_UJIAN","updateIntervalSeconds":3}' | Set-Content -LiteralPath (Join-Path $Work 'RxOTG-Uploader.config.json') -Encoding UTF8
$o2 = & pwsh -NoProfile -File $Script -Folder $Work 2>&1 | Out-String
Check 'wrong key: clear message, error noted, existing log untouched' ($o2 -match 'gagal' -and (Test-Path (Join-Path $td 'TaskLog-ralat.txt')) -and [IO.File]::ReadAllText($wk) -eq $keep) $o2.Trim()
Check 'error note does not contain the key' (-not ([IO.File]::ReadAllText((Join-Path $td 'TaskLog-ralat.txt'))).Contains('KEY_SALAH_UNTUK_UJIAN'))
Remove-Item -LiteralPath (Join-Path $Work 'RxOTG-Uploader.config.json')
$o3 = & pwsh -NoProfile -File $Script -Folder $Work 2>&1 | Out-String
Check 'missing config: clear message' ($o3 -match 'tidak ditemui') $o3.Trim()
# auto-start: Startup shortcut (WScript.Shell is faked here; real COM only exists on Windows)
function New-Object { param([string]$TypeName, [string]$ComObject, [object[]]$ArgumentList)
    if ($ComObject -eq 'WScript.Shell') { $o = [pscustomobject]@{}; $o | Add-Member ScriptMethod CreateShortcut { param($p) $l = [pscustomobject]@{ Path = $p; TargetPath = ''; Arguments = ''; WorkingDirectory = ''; WindowStyle = 1; Description = '' }; $l | Add-Member ScriptMethod Save { $this | ConvertTo-Json | Set-Content -LiteralPath $this.Path }; return $l }; return $o }
    if ($ArgumentList) { Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName -ArgumentList $ArgumentList } else { Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName } }
$env:SystemRoot = 'C:\Windows'; $su = Join-Path $Work 'Startup'; [void](New-Item -ItemType Directory -Path $su -Force)
'{"uploadUrl":"' + $B + '/","secret":"' + $Key + '","updateIntervalSeconds":3}' | Set-Content -LiteralPath (Join-Path $Work 'RxOTG-Uploader.config.json') -Encoding UTF8
Copy-Item -LiteralPath $Script -Destination (Join-Path $Work 'RxOTG-TaskLog.ps1') -Force
'jangan sentuh' | Set-Content -LiteralPath (Join-Path $su 'Lain.lnk')
$i1 = & (Join-Path $Work 'RxOTG-TaskLog.ps1') -Folder ($Work + '/.') -Install -StartupDir $su -NoStart 6>&1 | Out-String
$lnk = Join-Path $su 'RxOTG Log Tugasan.lnk'; $L = if (Test-Path -LiteralPath $lnk) { Get-Content -LiteralPath $lnk -Raw | ConvertFrom-Json }
Check 'install makes a Startup shortcut that runs the log hidden every 30 minutes' ($L -and $L.TargetPath -like '*WindowsPowerShell*powershell.exe' -and $L.Arguments -match '-WindowStyle Hidden' -and $L.Arguments -match '-EveryMinutes 30' -and $L.Arguments.Contains('-File "' + (Join-Path $Work 'RxOTG-TaskLog.ps1') + '"') -and $L.WorkingDirectory -eq (Resolve-Path $Work).Path -and $L.WindowStyle -eq 7) ($L | ConvertTo-Json -Compress)
Check 'install message is clear and carries no key' ($i1 -match 'dipasang' -and -not $i1.Contains($Key)) $i1.Trim()
& (Join-Path $Work 'RxOTG-TaskLog.ps1') -Folder $Work -Install -StartupDir $su -NoStart 6>&1 | Out-Null
Check 'installing twice keeps one shortcut' (@(Get-ChildItem -LiteralPath $su -Filter 'RxOTG*').Count -eq 1)
$u = & (Join-Path $Work 'RxOTG-TaskLog.ps1') -Folder $Work -Uninstall -StartupDir $su 6>&1 | Out-String
Check 'remove deletes only our shortcut and keeps the logs' (-not (Test-Path -LiteralPath $lnk) -and (Test-Path -LiteralPath (Join-Path $su 'Lain.lnk')) -and (Test-Path -LiteralPath $wk) -and $u -match 'dibuang') $u.Trim()
$e = Join-Path $Work 'kosong'; [void](New-Item -ItemType Directory -Path $e -Force)
$i2 = & (Join-Path $Work 'RxOTG-TaskLog.ps1') -Folder $e -Install -StartupDir $su -NoStart 6>&1 | Out-String
Check 'install outside the operating folder refuses with a clear message' (-not (Test-Path -LiteralPath $lnk) -and $i2 -match 'tidak ditemui') $i2.Trim()
Write-Host ("TOTAL {0} PASS {1} FAIL {2}" -f $results.Count, @($results | ? ok).Count, @($results | ? { -not $_.ok }).Count)
