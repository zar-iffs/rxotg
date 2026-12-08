# Builds the Worker for one live portal, exactly as Setup's "Kod Worker" step would, for the CI deploy.
# - Checks the shipped Baseline files against Sistem/Baseline.sha256.txt and Setup's own hash list.
# - Takes the clinic values (name, ticket series, feedback link) from the portal's live /config.json,
#   so a deploy changes the code only and keeps the clinic's settings.
# - Uses Setup's own Convert-Worker; nothing else in the Worker is touched.
# Writes the Worker to -OutFile and prints expected_label=<label> for the post-deploy check.
param(
    [Parameter(Mandatory)][string]$Sistem,
    [Parameter(Mandatory)][string]$LiveConfig,
    [Parameter(Mandatory)][string]$ExpectedFacility,
    [Parameter(Mandatory)][string]$OutFile
)
$ErrorActionPreference = 'Stop'
function Fail([string]$m) { Write-Host "::error::$m"; exit 1 }

# 1. Baseline.sha256.txt must match every Baseline file, byte for byte.
$baseDir = Join-Path $Sistem 'Baseline'
$listed = @{}
foreach ($line in Get-Content -LiteralPath (Join-Path $Sistem 'Baseline.sha256.txt')) {
    if ($line -notmatch '^\s*([0-9a-f]{64})\s+\*?(.+?)\s*$') { continue }
    $listed[$Matches[2]] = $Matches[1]
}
if (-not $listed.ContainsKey('RxOTG-Worker.js')) { Fail 'Baseline.sha256.txt has no RxOTG-Worker.js entry.' }
foreach ($name in $listed.Keys) {
    $actual = (Get-FileHash -LiteralPath (Join-Path $baseDir $name) -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $listed[$name]) { Fail "Hash mismatch for Baseline/$name (expected $($listed[$name]), got $actual). Not deploying." }
}
Write-Host "Baseline.sha256.txt: all $($listed.Count) files match. Worker sha256 $($listed['RxOTG-Worker.js'])"

# 2. Setup's functions, and Setup's own baseline hash list (must agree with the file above).
. (Join-Path $Sistem 'Setup-RxOTG.ps1') -FunctionsOnly
Assert-Baseline
if ($BaselineHashes['RxOTG-Worker.js'] -ne $listed['RxOTG-Worker.js']) { Fail 'Setup-RxOTG.ps1 and Baseline.sha256.txt disagree on the Worker hash.' }

# 3. Clinic values from the live portal.
$live = Get-Content -LiteralPath $LiveConfig -Raw -Encoding UTF8 | ConvertFrom-Json
if ([string]$live.facilityName -ne $ExpectedFacility) { Fail "Live portal name is '$($live.facilityName)', expected '$ExpectedFacility'. Wrong portal? Not deploying." }
if ([string]$live.counterMode -ne 'auto' -or @($live.counters).Count -ne 0) { Fail 'Live portal is not in auto counter mode with no fixed counters (Setup never writes that). Check it by hand before deploying.' }
$liveFeedback = @($live.links | Where-Object { $_.id -eq 'feedback' } | ForEach-Object { [string]$_.url }) | Select-Object -First 1
$values = [pscustomobject]@{
    facilityName = [string]$live.facilityName
    ticketSeries = (Format-TicketSeries @($live.ticketSeries))
    feedbackUrl  = $(if ($liveFeedback) { [string]$liveFeedback } else { '' })
}
Write-Host "Clinic values from live portal: name='$($values.facilityName)' ticketSeries='$($values.ticketSeries)' feedback=$([bool]$values.feedbackUrl)"

# 4. Same conversion Setup does for the clinic.
$worker = Convert-Worker $values
New-Item -ItemType Directory -Path (Split-Path -Parent $OutFile) -Force | Out-Null
Write-Utf8NoBom $OutFile $worker

# 5. Self-check: the built Worker carries the live clinic values, and the code is the approved build.
$start = $worker.LastIndexOf(',{"facilityName":'); $end = $worker.LastIndexOf(');')
$runtime = $worker.Substring($start + 1, $end - $start - 1) | ConvertFrom-Json
if ([string]$runtime.facilityName -ne [string]$live.facilityName) { Fail 'Built Worker name differs from live.' }
if ((Format-TicketSeries @($runtime.ticketSeries)) -ne (Format-TicketSeries @($live.ticketSeries))) { Fail 'Built Worker ticket series differs from live.' }
if ([string]$runtime.counterMode -ne 'auto' -or @($runtime.counters).Count -ne 0) { Fail 'Built Worker counter mode is not auto.' }
$builtFeedback = @($runtime.links | Where-Object { $_.id -eq 'feedback' } | ForEach-Object { [string]$_.url }) | Select-Object -First 1
if ($liveFeedback -and $builtFeedback -ne $liveFeedback) { Fail 'Built Worker feedback link differs from live.' }
$baseline = Get-Content -LiteralPath (Join-Path $baseDir 'RxOTG-Worker.js') -Raw -Encoding UTF8
$codeEnd = $baseline.IndexOf('export default withLinkEditor(makeWorker(')
$assetsStart = $baseline.IndexOf('{"/index.html":', $codeEnd)
if ($codeEnd -lt 0 -or $worker.Substring(0, $codeEnd) -ne $baseline.Substring(0, $codeEnd)) { Fail 'Worker code before the asset table changed during the build.' }
if ($assetsStart -lt 0) { Fail 'Asset table not found in baseline Worker.' }

$rel = [regex]::Match($baseline, "const RXOTG_RELEASE = '([^']+)'").Groups[1].Value
$rev = [regex]::Match($baseline, "const RXOTG_REVISION = '([^']+)'").Groups[1].Value
if (-not $rel) { Fail 'Release not found in Worker.' }  # revision is optional (builds before b5 have none)
$sha = (Get-FileHash -LiteralPath $OutFile -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Built $OutFile (sha256 $sha), release $rel $rev"
"expected_release=$rel"
"expected_revision=$rev"
"built_sha256=$sha"
