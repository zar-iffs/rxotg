param([string]$Sistem, [string]$Pristine, [string]$Work, [string]$Key, [string]$Tools)
$ErrorActionPreference = 'Stop'
. (Join-Path $Tools 'setup-sim.ps1') -Sistem $Sistem -Stage None -Tools $Tools
. (Join-Path $Sistem 'Portal-Key.ps1') -FunctionsOnly
$results = @(); function Check($n, $ok, $d = '') { $script:results += [pscustomobject]@{ name = $n; ok = [bool]$ok; detail = "$d" }; Write-Host (($(if ($ok) { 'PASS ' } else { 'FAIL ' })) + $n + $(if ($d) { ' - ' + $d })) }
function Throws($sb) { try { & $sb | Out-Null; return $null } catch { return $_.Exception.Message } }

# ---- validation ----
Check 'blank ticket series uses the 4-digit default' ((Format-TicketSeries (ConvertTo-TicketSeries '')) -eq '1000-1999, 2000-2999, 3000-3999')
Check 'semicolons and spaces are normalised' ((Format-TicketSeries (ConvertTo-TicketSeries ' 10000 - 19999 ;20000-29999 ')) -eq '10000-19999, 20000-29999')
Check 'single range is accepted' ((Format-TicketSeries (ConvertTo-TicketSeries '100000-199999')) -eq '100000-199999')
foreach ($bad in @('1000-2500, 2000-2999', '0100-0999', '1000-999', '1000-19999', '2999-1000', '123-456', '1234567-1234568', 'abc', ((1..10 | ForEach-Object { "$($_)000-$($_)099" }) -join ','))) {
  $m = Throws { ConvertTo-TicketSeries $bad }
  Check "ticket series '$($bad.Substring(0,[Math]::Min(24,$bad.Length)))' refused" ($m -match 'Siri nombor tiket') $m
}
Check 'blank feedback URL means no feedback section' ((Test-FeedbackUrl '  ') -eq '')
Check 'https Google Form accepted' ((Test-FeedbackUrl 'https://forms.gle/AbC123') -eq 'https://forms.gle/AbC123')
foreach ($bad in @('http://forms.gle/x', 'https://user:pw@forms.gle/x', 'javascript:alert(1)', 'https://localhost/x', 'https://forms.gle/a b', ('https://x.org/' + 'a' * 2100))) {
  $m = Throws { Test-FeedbackUrl $bad }
  Check "feedback URL '$($bad.Substring(0,[Math]::Min(28,$bad.Length)))' refused" ($m -match 'https://') $m
}
$n = ConvertTo-PlainFacilityName "Farmasi KK Ma$([char]0x2019)ahad $([char]0x201C)Baru$([char]0x201D)"
Check 'Word smart quotes become plain quotes' ($n -eq "Farmasi KK Ma'ahad `"Baru`"") $n
foreach ($name in @("Ma'ahad", "Ma$([char]0x2019)ahad", "O$([char]0x2018)Neil''s")) {
  $code = "`$FacilityName = '" + (Escape-PsSingleQuoted $name) + "'"
  $errs = $null; $null = [Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$errs)
  $val = if (-not $errs) { & ([scriptblock]::Create($code + '; $FacilityName')) } else { '' }
  Check "escaped name '$name' parses and keeps its text" ((-not $errs) -and $val -eq $name) $val
}

# ---- upgrade from an R5-shaped installation ----
$old = Join-Path $Work 'old/RxOTG'
Copy-Item (Join-Path $Pristine 'Baseline/RxOTG-Bridge-Automated.ps1') $old -Force
[IO.File]::WriteAllText((Join-Path $old 'RxOTG-Uploader.config.json'), (@{ uploadUrl = 'https://portal.test/'; secret = $Key; updateIntervalSeconds = 3 } | ConvertTo-Json))
[IO.File]::WriteAllText((Join-Path $old 'RxOTG-Clinic.json'), (@{ facilityName = 'Farmasi KK Ujian Lama'; clinicCode = 'KKUL'; qmsHost = '127.0.0.1' } | ConvertTo-Json))
$v = Read-UpgradeValues $old
Check 'R5 metadata without new fields reads with no fixed series and no feedback' (-not $v.ticketSeries -and -not $v.feedbackUrl -and $v.workerUrl -eq 'https://portal.test/' -and $v.secret -eq $Key) ("series=$($v.ticketSeries)")
$v.outputRoot = Join-Path $Work 'out'
$project = New-CloudflarePackage $v
$pending = Join-Path $project 'RxOTG/RxOTG-Portal.pending.json'
Check 'upgrade Cloudflare stage keeps the existing key' ((Get-Content $pending -Raw | ConvertFrom-Json).secret -eq $Key)
$msg = Import-ExistingPortalKey $pending (Join-Path $old 'RxOTG-Uploader.config.json')
$p = Get-Content $pending -Raw | ConvertFrom-Json
Check 'Kod & Key imports old key with provenance' ($msg -match 'berjaya' -and $p.preservedSourceRuntime -eq $old -and $p.preservedBridgeHash) $msg
$workerTxt = Join-Path $project 'Cloudflare/RxOTG-Worker.txt'
$mjs = Join-Path $Work 'upgrade-worker.mjs'; Copy-Item $workerTxt $mjs -Force
# R6 Setup must refuse a portal still on R5 code
Microsoft.PowerShell.Utility\Invoke-RestMethod ("http://127.0.0.1:8799/worker?file=" + [uri]::EscapeDataString((Join-Path $Tools 'worker-r5.mjs'))) | Out-Null
$t = Test-PortalOnline 'https://portal.test/' 'Farmasi KK Ujian Lama' $Key ''
Check 'R6 Setup refuses a portal still running R5 Worker code' ((-not $t.Ok) -and $t.Message -match 'Deploy kod Worker RxOTG 2\.0') $t.Message
Microsoft.PowerShell.Utility\Invoke-RestMethod ("http://127.0.0.1:8799/worker?file=" + [uri]::EscapeDataString($mjs)) | Out-Null
$t = Test-PortalOnline 'https://portal.test/' 'Farmasi KK Ujian Lama' $Key ''
Check 'portal check passes once the generated R6 Worker is deployed' $t.Ok $t.Message
$t = Test-PortalOnline 'https://portal.test/' 'Farmasi KK Ujian Lama' $Key '1000-1999'
Check 'an explicit series that the Worker does not carry is still refused' ((-not $t.Ok) -and $t.Message -match 'Siri nombor tiket') $t.Message
$t2 = Test-PortalOnline 'https://portal.test/' 'Farmasi KK Ujian Lama' $Key '10000-19999'
Check 'portal check catches a series mismatch' ((-not $t2.Ok) -and $t2.Message -match 'Siri') $t2.Message
$v2 = Read-UpgradeValues $old; $v2.outputRoot = $v.outputRoot; $v2.projectDirectory = $project
$rt = New-FinalPackage $v2
$h = { param($f) (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash }
Check 'upgrade keeps the old Bridge byte-identical' ((& $h (Join-Path $rt 'RxOTG-Bridge-Automated.ps1')) -eq (& $h (Join-Path $old 'RxOTG-Bridge-Automated.ps1')))
$cfg = Get-Content (Join-Path $rt 'RxOTG-Uploader.config.json') -Raw | ConvertFrom-Json
Check 'upgraded runtime uses the same key and URL' ($cfg.secret -eq $Key -and $cfg.uploadUrl.TrimEnd('/') -eq 'https://portal.test')
$rel = Get-Content (Join-Path $rt 'RxOTG-Release.json') -Raw | ConvertFrom-Json
Check 'release file says v2.0' ($rel.release -eq 'v2.0') ($rel | ConvertTo-Json -Compress)
Check 'old installation left untouched' ((Get-ChildItem $old).Count -eq 3)
$results | ConvertTo-Json | Set-Content (Join-Path $Work 'setup-fn-results.json')
