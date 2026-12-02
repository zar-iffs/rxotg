param([string]$Sistem, [string]$Work, [string]$Tools)
$ErrorActionPreference = 'Stop'
. (Join-Path $Tools 'setup-sim.ps1') -Sistem $Sistem -Stage None -Tools $Tools
$results = @(); function Check($n, $ok, $d = '') { $script:results += [pscustomobject]@{ name = $n; ok = [bool]$ok; detail = "$d" }; Write-Host (($(if ($ok) { 'PASS ' } else { 'FAIL ' })) + $n + $(if ($d) { ' - ' + $d })) }
New-Item -ItemType Directory -Force $Work | Out-Null
$w = Join-Path $Work 'writable'; New-Item -ItemType Directory -Force $w | Out-Null
$r = Test-OutputFolder $w; Check 'writable folder passes and leaves no test file behind' ($r.Ok -and @(Get-ChildItem -Force $w).Count -eq 0)
$r = Test-OutputFolder (Join-Path $Work 'missing'); Check 'missing folder refused without -CreateIfMissing' ((-not $r.Ok) -and $r.Message -match 'tidak wujud')
$r = Test-OutputFolder (Join-Path $Work 'made/by/setup') -CreateIfMissing; Check 'missing folder created with -CreateIfMissing' ($r.Ok -and (Test-Path (Join-Path $Work 'made/by/setup')))
$r = Test-OutputFolder ''; Check 'blank folder refused' (-not $r.Ok)
$ro = Join-Path $Work 'readonly'; New-Item -ItemType Directory -Force $ro | Out-Null; chmod 555 $ro
if ((id -u) -ne '0') { $r = Test-OutputFolder $ro; Check 'read-only folder refused with a Malay message' ((-not $r.Ok) -and $r.Message -match 'tidak boleh ditulis') }
else { Write-Host 'SKIP read-only folder test (running as root)' }
chmod 755 $ro
foreach ($p in @('C:\Users\Staf\OneDrive\Desktop', 'C:\Users\Staf\OneDrive - KKM\Documents', 'G:\My Drive\RxOTG', 'C:\Users\Staf\Google Drive\x', 'D:\GoogleDrive\RxOTG', 'C:\Users\Staf\Dropbox\a')) {
    Check "sync warning for $p" ((Get-SyncFolderWarning $p) -match 'disegerakkan ke awan')
}
foreach ($p in @('C:\Users\Staf\Desktop', 'C:\RxOTG', 'C:\Users\Public\Documents', 'D:\OneDriveless\x', 'C:\Users\Staf\AppData\Local\RxOTG')) {
    Check "no sync warning for $p" ((Get-SyncFolderWarning $p) -eq '')
}
$env:OneDrive = '/home/sync/OneDrive-KKM'
Check 'sync warning from the OneDrive environment variable (Desktop moved by OneDrive)' ((Get-SyncFolderWarning '/home/sync/OneDrive-KKM/Desktop') -match 'disegerakkan')
Check 'folder next to the OneDrive root is not flagged' ((Get-SyncFolderWarning '/home/sync/OneDrive-KKM-other/x') -eq '')
$env:OneDrive = $null
$values = [pscustomobject]@{ facilityName = 'Farmasi Ujian'; clinicCode = 'KKFU'; qmsHost = '127.0.0.1'; ticketSeries = ''; feedbackUrl = ''; workerUrl = 'https://portal.test/'; secret = ''; outputRoot = $ro; mode = 'new'; sourceRuntime = ''; projectDirectory = '' }
if ((id -u) -ne '0') { chmod 555 $ro; $m = $null; try { New-CloudflarePackage $values | Out-Null } catch { $m = $_.Exception.Message }; chmod 755 $ro; Check 'Setup refuses an unwritable output folder before building anything' ($m -match 'tidak boleh ditulis') $m }
$null = Get-FieldError 'workerUrl' 'x'
Check 'workerUrl error for http' ((Get-FieldError 'workerUrl' 'http://a.workers.dev/') -match 'https://')
Check 'workerUrl without trailing slash is fine' ((Get-FieldError 'workerUrl' 'https://a.workers.dev') -eq '')
Check 'workerUrl with path refused' ((Get-FieldError 'workerUrl' 'https://a.workers.dev/x') -match 'tanpa path')
Check 'clinic code with space refused' ((Get-FieldError 'clinicCode' 'KK S') -match '2 hingga 20')
Check 'clinic code 2-20 chars accepted' ((Get-FieldError 'clinicCode' 'KK-1') -eq '')
Check 'facility name over 80 refused' ((Get-FieldError 'facilityName' ('a' * 81)) -match '80')
Check 'ticket preview single range' ((Get-TicketSeriesPreview '1000-1999') -eq 'Diterima: 1000 hingga 1999. Contoh tiket sah: 1000.') (Get-TicketSeriesPreview '1000-1999')
Check 'ticket preview multiple ranges' ((Get-TicketSeriesPreview '10000-19999; 20000-29999') -match '10000 hingga 19999, 20000 hingga 29999')
$results | ConvertTo-Json | Set-Content (Join-Path $Work 'folder-results.json')
Write-Host ("TOTAL {0} FAIL {1}" -f $results.Count, @($results | ? { -not $_.ok }).Count)
