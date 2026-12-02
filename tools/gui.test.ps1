param([string]$Sistem, [string]$Work, [string]$Key, [string]$Tools, [string]$StubCs, [string]$Lab)
$ErrorActionPreference = 'Stop'
. (Join-Path $Tools 'setup-sim.ps1') -Sistem $Sistem -Stage None -Tools $Tools
Add-Type -ReferencedAssemblies 'System.Drawing.Primitives', 'System.Collections', 'System.Runtime' -TypeDefinition (Get-Content -LiteralPath $StubCs -Raw)
function global:New-Object { param([string]$TypeName, $ArgumentList)
    if ($TypeName -eq 'Drawing.Font') { return [pscustomobject]@{ Name = $ArgumentList[0] } }
    if ($ArgumentList) { Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName -ArgumentList $ArgumentList } else { Microsoft.PowerShell.Utility\New-Object -TypeName $TypeName } }
function Set-SetupPlaceholder($Control, [string]$Text) {}
$script:KeyGuiCalls = 0; function Show-PortalKeyGui { param($ConfigurationPath, $Owner) $script:KeyGuiCalls++ }
$script:Started = @(); function Start-Process { param($FilePath, $ArgumentList, $WorkingDirectory) $script:Started += ,@($FilePath, $ArgumentList) }
function Add-Type { param([string]$AssemblyName) }   # assemblies are stubbed

$results = @(); function Check($n, $ok, $d = '') { $script:results += [pscustomobject]@{ name = $n; ok = [bool]$ok; detail = "$d" }; Write-Host (($(if ($ok) { 'PASS ' } else { 'FAIL ' })) + $n + $(if ($d) { ' - ' + $d })) }
function Find($c, [string]$name) { foreach ($x in $c.Controls) { if ($x.Name -eq $name) { return $x }; $r = Find $x $name; if ($r) { return $r } }; return $null }
function Ctl([string]$n) { Find $script:F $n }
function Sleep-Lab($p) { Microsoft.PowerShell.Utility\Invoke-RestMethod ("http://127.0.0.1:8799/" + $p) | Out-Null }

$out = Join-Path $Work 'out'; New-Item -ItemType Directory -Force $out | Out-Null
$driver = {
    param($form)
    $script:F = $form
    $next = Ctl 'btnNext'; $back = Ctl 'btnBack'; $msg = Ctl 'pageMessage'
    Check 'opens on step 1 with the safe defaults' ((Ctl 'page1').Visible -and -not (Ctl 'page2').Visible -and $null -eq (Ctl 'ticketSeries') -and -not $back.Enabled)
    Check 'no feedback option exists in Setup' ($null -eq (Ctl 'chkFeedback') -and $null -eq (Ctl 'feedbackUrl'))
    # Geometry at 100/125/150% Windows scaling. Controls are scaled and rounded like AutoScaleMode Dpi does; a model of the
    # rendered text height (label 17, hint 15 per line) must fit inside its own box, and no two visible controls may overlap.
    function Test-Geometry([double]$S) {
        $rows = @(); foreach ($c in (Ctl 'page1').Controls) { if ($c.Visible) { $rows += [pscustomobject]@{ N = $c.Name; L = [math]::Round($c.Left * $S); T = [math]::Round($c.Top * $S); W = [math]::Round($c.Width * $S); H = [math]::Round($c.Height * $S); Raw = $c } } }
        $bad = @()
        foreach ($a in $rows) { foreach ($b in $rows) { if ($a.N -ne $b.N -and $a.L -lt ($b.L + $b.W) -and $b.L -lt ($a.L + $a.W) -and $a.T -lt ($b.T + $b.H) -and $b.T -lt ($a.T + $a.H)) { $bad += ($a.N + '/' + $b.N) } } }
        foreach ($r in $rows) {
            $need = 0; if ($r.N -like 'label_*') { $need = 17 } elseif ($r.N -like 'hint_*') { $need = 15 }
            if ($r.N -eq 'hint_outputRoot') { $need = 30 }
            if ($need -and $r.H -lt [math]::Ceiling($need * $S)) { $bad += ('text-clipped:' + $r.N) }
        }
        $maxBottom = 0; foreach ($r in $rows) { if (($r.T + $r.H) -gt $maxBottom) { $maxBottom = $r.T + $r.H } }
        return [pscustomobject]@{ Bad = ($bad -join ','); Bottom = $maxBottom }
    }
    foreach ($s in 1.0, 1.25, 1.5) {
        $g = Test-Geometry $s
        Check ("step 1: no overlap and no clipped text at {0}% scaling" -f ($s * 100)) (-not $g.Bad -and $g.Bottom -le [math]::Round(421 * $s)) ($g.Bad + ' bottom=' + $g.Bottom)
    }
    $gaps = @(); foreach ($n in @('facilityName','clinicCode','qmsHost','outputRoot')) { $l = Ctl ('label_' + $n); $bx = Ctl $n; $h = Ctl ('hint_' + $n); $gaps += ($bx.Top - ($l.Top + $l.Height)); $gaps += ($h.Top - ($bx.Top + $bx.Height)) }
    Check 'label-to-box and box-to-hint gaps are identical on every field' ((@(0,2,4,6 | ForEach-Object { $gaps[$_] } | Select-Object -Unique).Count -eq 1) -and (@(1,3,5,7 | ForEach-Object { $gaps[$_] } | Select-Object -Unique).Count -eq 1) -and $gaps[0] -ge 4) ($gaps -join ',')
    Check 'clinic code and QMS address share one row, aligned' ((Ctl 'clinicCode').Top -eq (Ctl 'qmsHost').Top -and (Ctl 'label_clinicCode').Top -eq (Ctl 'label_qmsHost').Top -and ((Ctl 'clinicCode').Left + (Ctl 'clinicCode').Width) -lt (Ctl 'qmsHost').Left)
    $fh = Ctl 'hint_facilityName'; $cl = Ctl 'label_clinicCode'; $rowGap = $cl.Top - ($fh.Top + $fh.Height)
    $ch = Ctl 'hint_clinicCode'; $dv = Ctl 'divider1'; $gapDiv = $dv.Top - ($ch.Top + $ch.Height)
    Check 'generous, even vertical rhythm between rows' ($rowGap -ge 28 -and $gapDiv -ge 20) ("rowGap=$rowGap dividerGap=$gapDiv")
    $browseBtn = Ctl 'btnBrowse'; Check 'Browse button sits on the folder box row' ($browseBtn.Top -ge (Ctl 'outputRoot').Top - 4 -and $browseBtn.Top -le (Ctl 'outputRoot').Top + 4)
    Check 'output folder reminder about Drive is always shown' ((Ctl 'hint_outputRoot').Text -match 'Google Drive atau OneDrive')

    # empty form: Next refuses and marks fields
    $next.PerformClick()
    Check 'Next with empty fields stays on step 1 and shows inline errors' ((Ctl 'page1').Visible -and (Ctl 'hint_facilityName').Text -match 'diperlukan' -and (Ctl 'hint_clinicCode').Text -match '2 hingga 20' -and (Ctl 'hint_qmsHost').Text -match 'IP atau nama hos' -and $msg.Text -match 'Betulkan') ((Ctl 'hint_facilityName').Text)
    Check 'focus moves to the first invalid field' ([System.Windows.Forms.Control]::FocusedName -eq 'facilityName') ([System.Windows.Forms.Control]::FocusedName)

    (Ctl 'facilityName').Text = "Farmasi KK Ma$([char]0x2019)ahad Ujian"; (Ctl 'clinicCode').Text = 'KKUI'; (Ctl 'qmsHost').Text = 'http://127.0.0.1'
    (Ctl 'qmsHost').RaiseLeave()
    Check 'http:// in the QMS host is flagged under its field' ((Ctl 'hint_qmsHost').Text -match 'tanpa http://')
    (Ctl 'qmsHost').Text = '127.0.0.1'
    $ro = Join-Path $Work 'no-such-folder'; (Ctl 'outputRoot').Text = $ro; (Ctl 'outputRoot').RaiseLeave()
    Check 'missing output folder flagged' ((Ctl 'hint_outputRoot').Text -match 'tidak wujud')
    $syncRoot = Join-Path $Work 'OneDrive - Contoh'; New-Item -ItemType Directory -Force $syncRoot | Out-Null
    (Ctl 'outputRoot').Text = $syncRoot
    Check 'cloud-synced output folder gets the sync warning' ((Ctl 'hint_outputRoot').Text -match 'disegerakkan ke awan')
    New-Item -ItemType Directory -Force (Join-Path $Work 'projects') | Out-Null
    (Ctl 'outputRoot').Text = (Join-Path $Work 'projects')
    Check 'plain folder is accepted' ((Ctl 'hint_outputRoot').Text -match 'boleh digunakan')
    # layout dump for the preview renderer (name, kind, text, bounds, colour of text)
    $dump = @(); foreach ($c in (Ctl 'page1').Controls) { if ($c.Visible) { $dump += [pscustomobject]@{ n = $c.Name; k = $c.GetType().Name; t = [string]$c.Text; l = $c.Left; tp = $c.Top; w = $c.Width; h = $c.Height; fc = [string]$c.ForeColor; bc = [string]$c.BackColor } } }
    $dump | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $Work 'page1-dump.json') -Encoding UTF8

    $next.PerformClick()
    Check 'valid step 1 generates code and moves to step 2' ((Ctl 'page2').Visible -and -not (Ctl 'page1').Visible -and $script:Generated -and (Ctl 'step1').Text -match [char]0x2713)
    Check 'fields are locked after generation' ((Ctl 'facilityName').ReadOnly -and (Ctl 'clinicCode').ReadOnly -and -not (Ctl 'btnBrowse').Enabled)
    Check 'step 2: Next is disabled and says why' (-not $next.Enabled -and (Ctl 'gateHint').Text -match 'Tanda ketiga-tiga')
    (Ctl 'btnUtility').PerformClick()
    Check 'Kod & Key Portal opens from step 2' ($script:KeyGuiCalls -eq 1)
    # simulate Cloudflare: load generated Worker into lab, set lab key in pending file
    $proj = Split-Path $script:LastCloudflareFolder
    $pending = Join-Path $proj 'RxOTG/RxOTG-Portal.pending.json'
    $mjs = Join-Path $Work 'gui-worker.mjs'; Copy-Item (Join-Path $script:LastCloudflareFolder 'RxOTG-Worker.txt') $mjs -Force
    Sleep-Lab ('worker?file=' + [uri]::EscapeDataString($mjs))
    $p = Get-Content $pending -Raw | ConvertFrom-Json; $p.secret = $Key; [IO.File]::WriteAllText($pending, ($p | ConvertTo-Json))
    foreach ($n in 'check1', 'check2') { (Ctl $n).Checked = $true }
    (Ctl 'workerUrl').Text = 'https://portal.test'
    Check 'step 2: Next still disabled until all 3 steps are ticked' (-not $next.Enabled)
    (Ctl 'check3').Checked = $true
    Check 'step 2: ready when ticked and URL valid' ($next.Enabled -and (Ctl 'hint_workerUrl').Text -match 'sah')
    (Ctl 'workerUrl').Text = 'http://portal.test/x'
    Check 'step 2: bad portal URL shows an inline error and disables Next' (-not $next.Enabled -and (Ctl 'hint_workerUrl').Text -match 'https://')
    (Ctl 'workerUrl').Text = 'https://portal.test/'
    # going back keeps data and locks
    $next.PerformClick()
    Check 'step 3: portal checked automatically and passes' ((Ctl 'page3').Visible -and (Ctl 'result').Text -match 'Portal disahkan' -and $next.Enabled) ((Ctl 'result').Text -replace "`r`n", ' ')
    Check 'busy bar is hidden again after the check' (-not (Ctl 'busyBar').Visible -and -not $script:Busy)
    $back.PerformClick()
    Check 'Back returns to step 2 with the portal URL kept' ((Ctl 'page2').Visible -and (Ctl 'workerUrl').Text -eq 'https://portal.test/')
    $next.PerformClick()
    Check 'step 3: re-entering after Back re-checks cleanly' ((Ctl 'result').Text -match 'Portal disahkan')
    # wrong key -> failure shown with a next action
    $p = Get-Content $pending -Raw | ConvertFrom-Json; $good = $p.secret; $p.secret = 'x' * 24; [IO.File]::WriteAllText($pending, ($p | ConvertTo-Json))
    $script:VerifiedCandidate = ''; (Ctl 'btnVerify').PerformClick()
    Check 'step 3: wrong key shows a clear failure and blocks Next' ((Ctl 'result').Text -match [char]0x2715 -and (Ctl 'result').Text -match 'Semak semula' -and -not $next.Enabled) ((Ctl 'result').Text -replace "`r`n", ' ')
    $p.secret = $good; [IO.File]::WriteAllText($pending, ($p | ConvertTo-Json))
    (Ctl 'btnVerify').PerformClick()
    Check 'step 3: recovers after the key is fixed' ((Ctl 'result').Text -match 'Portal disahkan' -and $next.Enabled)
    $next.PerformClick()
    Check 'step 4: summary shown, primary button is Jana folder RxOTG' ((Ctl 'page4').Visible -and $next.Text -eq 'Jana folder RxOTG' -and (Ctl 'summary').Text -match 'KKUI' -and (Ctl 'summary').Text -notmatch [regex]::Escape($Key))
    $next.PerformClick()
    $rt = $script:LastRuntimeFolder
    Check 'final folder generated with the same key and 2.0 release' ($script:Finished -and (Test-Path (Join-Path $rt 'RxOTG-Uploader.config.json')) -and ((Get-Content (Join-Path $rt 'RxOTG-Release.json') -Raw | ConvertFrom-Json).release -eq 'v2.0')) $rt
    Check 'finish screen offers shortcut, folder and summary' ((Ctl 'btnShortcut').Visible -and (Ctl 'btnOpenFolder').Visible -and (Ctl 'btnSummary').Visible -and $next.Text -eq 'Tutup' -and -not $back.Enabled)
    $sum = Get-Content $script:SummaryPath -Raw
    Check 'printable summary has clinic details and no key' ($sum -match 'KKUI' -and $sum -match 'portal.test' -and $sum -notmatch [regex]::Escape($Key))
    (Ctl 'btnShortcut').PerformClick()
    Check 'shortcut button starts Cipta Shortcut Desktop.bat from the new folder' (($script:Started | Select-Object -Last 1)[0] -like '*Cipta Shortcut Desktop.bat')
    Check 'finish note warns about Drive and OneDrive' ((Ctl 'finishNote').Text -match 'Google Drive atau OneDrive')
    $bat = [IO.File]::ReadAllText((Join-Path $rt 'Cipta Shortcut Desktop.bat'))
    Check 'operating folder carries the weekly task log, same file as Tambahan' ((Test-Path (Join-Path $rt 'RxOTG-TaskLog.ps1')) -and (Get-FileHash (Join-Path $rt 'RxOTG-TaskLog.ps1')).Hash -eq (Get-FileHash (Join-Path (Join-Path $Sistem 'Tambahan') 'RxOTG-TaskLog.ps1')).Hash)
    Check 'desktop shortcut step also installs the task log Startup shortcut' ($bat -match 'RxOTG-Shortcut\.ps1' -and $bat -match [regex]::Escape('RxOTG-TaskLog.ps1" -Folder "%~dp0." -Install') -and $bat.IndexOf('RxOTG-Shortcut.ps1') -lt $bat.IndexOf('RxOTG-TaskLog.ps1') -and $bat.TrimEnd().EndsWith('pause'))
    Check 'finish note says to place the folder before the shortcut, and mentions the task log' ((Ctl 'finishNote').Text -match 'letakkan folder di lokasi akhir, kemudian klik Cipta pintasan desktop' -and (Ctl 'finishNote').Text -match 'log tugasan')
    $next.PerformClick()
    Check 'Tutup closes the window' $form.Closed
}
Show-SetupGui -Driver $driver

# restart flow, in a second window
$script:Generated = $false
$restartDriver = {
    param($form)
    $script:F = $form; $next = Ctl 'btnNext'
    (Ctl 'facilityName').Text = 'Farmasi Ulang'; (Ctl 'clinicCode').Text = 'ULANG'; (Ctl 'qmsHost').Text = '127.0.0.1'
    (Ctl 'outputRoot').Text = (Join-Path $Work 'projects')
    $next.PerformClick()
    Check 'second window: generates and reaches step 2' ((Ctl 'page2').Visible)
    $dir1 = Split-Path $script:LastCloudflareFolder
    Check 'Mula semula link is visible after generation' ((Ctl 'restartLink').Visible)
    [System.Windows.Forms.MessageBox]::Answer = 'No'; (Ctl 'btnBack').PerformClick()
    (Ctl 'restartLink').PerformClick()
    Check 'Mula semula answered No changes nothing' ($script:Generated -and (Ctl 'facilityName').ReadOnly)
    [System.Windows.Forms.MessageBox]::Answer = 'Yes'; (Ctl 'restartLink').PerformClick()
    Check 'Mula semula answered Yes unlocks step 1 and clears state' ((Ctl 'page1').Visible -and -not (Ctl 'facilityName').ReadOnly -and -not $script:Generated -and -not (Ctl 'restartLink').Visible)
    $next.PerformClick()
    $dir2 = Split-Path $script:LastCloudflareFolder
    Check 'restart creates a new project folder and leaves the old one' ($dir1 -ne $dir2 -and (Test-Path $dir1) -and (Test-Path $dir2)) "$([IO.Path]::GetFileName($dir1)) -> $([IO.Path]::GetFileName($dir2))"
}
Show-SetupGui -Driver $restartDriver
$results | ConvertTo-Json | Set-Content (Join-Path $Work 'gui-results.json')
Check 'wizard asks for GDI text rendering (sharper) before creating any window' (([Windows.Forms.Application]::CompatCalls -ge 1) -and (-not [Windows.Forms.Application]::CompatValue))
Check 'wizard requests DPI awareness (no blurry bitmap scaling) and survives where user32 is absent' (([IO.File]::ReadAllText((Join-Path $Sistem 'Setup-RxOTG.ps1'))) -match 'SetProcessDPIAware')
Write-Host ("TOTAL {0} PASS {1} FAIL {2}" -f $results.Count, @($results | ? ok).Count, @($results | ? { -not $_.ok }).Count)
