# Setup simulation on PowerShell 7 (Linux). Windows-only pieces are replaced by named adapters:
#   portal.test URLs -> local Worker lab; cscript -> node WScript shim; System.Drawing -> Pillow + header reader.
param(
    [Parameter(Mandatory)][string]$Sistem,      # copy of the package's Sistem folder (test copy lives here)
    [string]$ValuesFile,
    [ValidateSet('Cloudflare','Final','None')][string]$Stage,
    [string]$Tools = $PSScriptRoot
)
$ErrorActionPreference = 'Stop'
$SimStage = $Stage; $SimValuesFile = $ValuesFile; $SimSistem = $Sistem

function global:Convert-TestUri($u) { ([string]$u) -replace '^https://[a-z0-9.-]+\.test', 'http://127.0.0.1:8787' }
function global:Invoke-RestMethod {
    [CmdletBinding()] param([Parameter(Position=0)]$Uri, [string]$Method = 'Get', $Headers, $Body, [string]$ContentType, [int]$TimeoutSec = 10)
    $p = @{ Uri = (Convert-TestUri $Uri); Method = $Method; TimeoutSec = $TimeoutSec }
    if ($Headers) { $p.Headers = $Headers }; if ($Body) { $p.Body = $Body }; if ($ContentType) { $p.ContentType = $ContentType }
    Microsoft.PowerShell.Utility\Invoke-RestMethod @p
}

# Test copy: image reads go through a PNG/BMP header reader instead of System.Drawing.
$src = Get-Content -LiteralPath (Join-Path $Sistem 'Setup-RxOTG.ps1') -Raw
$test = $src.Replace('[System.Drawing.Image]::FromFile', 'Get-TestImage').Replace('[Drawing.Image]::FromFile', 'Get-TestImage')
$testPath = Join-Path $Sistem 'Setup-RxOTG.sim.ps1'
[IO.File]::WriteAllText($testPath, $test)
try {
    . $testPath -FunctionsOnly
} finally { Remove-Item -LiteralPath $testPath -Force }

function global:Get-TestImage($Path) {
    $b = [IO.File]::ReadAllBytes($Path)
    if ($b[0] -eq 0x89) { $w = [int][Net.IPAddress]::NetworkToHostOrder([BitConverter]::ToInt32($b, 16)); $h = [int][Net.IPAddress]::NetworkToHostOrder([BitConverter]::ToInt32($b, 20)) }
    else { $w = [BitConverter]::ToInt32($b, 18); $h = [Math]::Abs([BitConverter]::ToInt32($b, 22)) }
    $o = [pscustomobject]@{ Width = $w; Height = $h }
    $o | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
    return $o
}
function New-QRImages { param([string]$PortalUrl, [string]$RuntimeDirectory)
    $url = ([string]$PortalUrl).TrimEnd('/') + '/'
    if ($url -notmatch '^https://[\x20-\x7e]+/$') { throw 'URL untuk Kod QR mesti URL HTTPS ASCII yang sah.' }
    $folder = Join-Path $RuntimeDirectory 'Kod QR'; New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $m = Join-Path $folder 'matrix.tmp'
    & node (Join-Path $Tools 'qr-wsh.cjs') (Join-Path $PSScriptRoot_Sistem 'Assets/RxOTG-QRMatrix.js') $url | Set-Content -LiteralPath $m
    if ($LASTEXITCODE -ne 0) { throw 'Penjana Kod QR gagal menghasilkan matriks yang sah.' }
    & python3 (Join-Path $Tools 'qr-render.py') $m $folder; Remove-Item -LiteralPath $m -Force
    return $folder
}
function New-SimPoster([string]$Png, [int]$W, [int]$H) {
    & python3 -c "from PIL import Image; Image.new('RGB',($W,$H),'white').save('$Png')"
    [IO.File]::WriteAllBytes(($Png -replace '\.png$', '.pdf'), [Text.Encoding]::ASCII.GetBytes('%PDF-1.4' + (' ' * 1200) + '%%EOF'))
}
function New-ClinicPoster { param($Values, [string]$RuntimeDirectory)
    $p = Join-Path $RuntimeDirectory 'Kod QR/Poster-Klinik-A4.png'; New-SimPoster $p 2480 3508; return $p }
function New-AdditionalPosters($Values, [string]$RuntimeDirectory) {
    New-SimPoster (Join-Path $RuntimeDirectory 'Kod QR/Poster-02-Portrait-A4.png') 2480 3508
    New-SimPoster (Join-Path $RuntimeDirectory 'Kod QR/Poster-03-Landscape-A4.png') 3508 2480 }
$PSScriptRoot_Sistem = $SimSistem

if ($SimStage -eq 'None') { return }
$values = Get-Content -LiteralPath $SimValuesFile -Raw | ConvertFrom-Json
if ($SimStage -eq 'Cloudflare') {
    $project = New-CloudflarePackage $values
    [pscustomobject]@{ stage = 'Cloudflare'; project = $project; facilityName = $values.facilityName; ticketSeries = $values.ticketSeries; feedbackUrl = $values.feedbackUrl } | ConvertTo-Json -Compress
} else {
    $rt = New-FinalPackage $values
    [pscustomobject]@{ stage = 'Final'; runtime = $rt } | ConvertTo-Json -Compress
}
