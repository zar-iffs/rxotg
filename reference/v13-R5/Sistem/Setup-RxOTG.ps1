[CmdletBinding()]
param(
    [string]$ConfigFile,
    [switch]$FunctionsOnly,
    [ValidateSet('Cloudflare','Final','All')]
    [string]$Stage = 'All'
)

$ErrorActionPreference = 'Stop'
$BaselineDirectory = Join-Path $PSScriptRoot 'Baseline'
$AssetDirectory = Join-Path $PSScriptRoot 'Assets'
$BaselineHashes = [ordered]@{
    'RxOTG-Bridge-Automated.ps1' = 'a0682c997b0d1dd2685c4398e989b8b2276e5ecf18956ca92d7ef95945464f5c'
    'RxOTG-Controller.ps1' = '1a1ea39ade7cbceb98736cea370d863ad2a047371576b751d781270bd9312bac'
    'RxOTG-Uploader.config.example.json' = '2c0e7d82430b88108b7745428cc666820ae430e34271f987395ef0fd00fbffdc'
    'RxOTG-Uploader.ps1' = '3d995fdbefc6a463ee9793692a5215988ee1fc2c50823a67116dfe5056fc558a'
    'RxOTG-Worker.js' = 'c8cd689534ea48a3a41bebc5ae09a8ac9d14864e4a38505d3afbd3ea61506b7f'
    'Start-RxOTG-Controller.bat' = '53bc8c2749745f9c1ec1ebb907f22aa270ee8e208c69540182fba60c6b7770dd'
}

function Get-Sha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Assert-Baseline {
    foreach ($entry in $BaselineHashes.GetEnumerator()) {
        $path = Join-Path $BaselineDirectory $entry.Key
        if (-not (Test-Path -LiteralPath $path)) { throw "Baseline tiada: $($entry.Key)" }
        $actual = Get-Sha256 -Path $path
        if ($actual -ne $entry.Value) {
            throw "Baseline berubah atau tersalah salinan: $($entry.Key). Setup dihentikan."
        }
    }
}

function Replace-Exact {
    param(
        [Parameter(Mandatory=$true)][string]$Text,
        [Parameter(Mandatory=$true)][string]$Old,
        [Parameter(Mandatory=$true)][AllowEmptyString()][string]$New,
        [int]$Expected = 1
    )
    $count = [regex]::Matches($Text, [regex]::Escape($Old)).Count
    if ($count -ne $Expected) {
        throw "Template tidak sepadan untuk penggantian terkawal. Dijangka $Expected, dijumpai $count."
    }
    return $Text.Replace($Old, $New)
}

function Escape-PsSingleQuoted {
    param([string]$Value)
    return $Value.Replace("'", "''")
}

function New-StrongSecret {
    # 18 random bytes become exactly 24 Base64URL characters without padding.
    $bytes = New-Object byte[] 18
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+','-').Replace('/','_')
}

function Test-SetupValues {
    param($Values, [switch]$RequireWorkerUrl)

    if ([string]::IsNullOrWhiteSpace([string]$Values.facilityName) -or
        ([string]$Values.facilityName).Length -gt 80 -or
        [string]$Values.facilityName -match '[\r\n]') {
        throw 'Nama farmasi diperlukan dan mesti kurang daripada 81 aksara.'
    }
    if ([string]$Values.clinicCode -notmatch '^[A-Za-z0-9-]{2,20}$') {
        throw 'Kod fasiliti mesti 2-20 aksara: huruf, nombor atau sempang sahaja.'
    }
    if ([string]$Values.qmsHost -notmatch '^[A-Za-z0-9.-]+$') {
        throw 'Alamat QMS mesti IP atau hostname tanpa http:// dan tanpa path.'
    }

    if ($RequireWorkerUrl) {
        $worker = $null
        if (-not [Uri]::TryCreate([string]$Values.workerUrl, [UriKind]::Absolute, [ref]$worker) -or
            $worker.Scheme -ne 'https' -or $worker.AbsolutePath -ne '/' -or $worker.Query -or $worker.Fragment -or $worker.UserInfo) {
            throw 'Gunakan URL asal Portal RxOTG yang bermula https://, tanpa path, query atau maklumat login.'
        }
    }
    if ([string]::IsNullOrWhiteSpace([string]$Values.outputRoot)) { throw 'Folder output diperlukan.' }
}

function Convert-Controller {
    param($Values)
    $text = Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Controller.ps1') -Raw -Encoding UTF8
    $name = Escape-PsSingleQuoted ([string]$Values.facilityName)
    $monitor = "http://$($Values.qmsHost)/QMS400i/servlet/my.com.gms.qms.mnt4.servlets.CSignOn?param=UI&txtUsrId=&urlRedirect="
    $text = Replace-Exact $text "`$Host.UI.RawUI.WindowTitle = 'RxOTG - Farmasi KK Sungkai'" "`$Host.UI.RawUI.WindowTitle = 'RxOTG - $name'"
    $text = Replace-Exact $text "`$FacilityName = 'Farmasi KK Sungkai'" "`$FacilityName = '$name'"
    $text = Replace-Exact $text "`$MonitorUrl = 'http://10.138.2.77/QMS400i/servlet/my.com.gms.qms.mnt4.servlets.CSignOn?param=UI&txtUsrId=&urlRedirect='" "`$MonitorUrl = '$monitor'"
    return $text
}

function Convert-Bridge {
    param($Values)
    $text = Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Bridge-Automated.ps1') -Raw -Encoding UTF8
    $clinicComment = '# ' + ([string]$Values.clinicCode).ToUpperInvariant() + ' - ' + [string]$Values.facilityName
    $text = Replace-Exact $text '# Sungkai' $clinicComment
    $text = Replace-Exact $text '10.138.2.77' ([string]$Values.qmsHost) 4
    return $text
}

function Convert-Uploader {
    param($Values)
    return (Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Uploader.ps1') -Raw -Encoding UTF8)
}

function Convert-Worker {
    param($Values)
    $worker = Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Worker.js') -Raw -Encoding UTF8
    $indexPattern = '"/index\.html":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"text/html; charset=utf-8"\}'
    $configPattern = '"/config\.json":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"application/json"\}'
    $indexMatch = [regex]::Match($worker, $indexPattern)
    $configMatch = [regex]::Match($worker, $configPattern)
    if (-not $indexMatch.Success -or -not $configMatch.Success) { throw 'Aset Cloudflare Worker baseline tidak dapat dikenal pasti.' }

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $indexHtml = $utf8.GetString([Convert]::FromBase64String($indexMatch.Groups['b64'].Value))
    if ([regex]::Matches($indexHtml, [regex]::Escape('Farmasi KK Sungkai')).Count -lt 1) {
        throw 'Nama farmasi baseline tiada dalam index portal.'
    }
    $indexHtml = $indexHtml.Replace('Farmasi KK Sungkai', [System.Net.WebUtility]::HtmlEncode([string]$Values.facilityName))
    $newIndexB64 = [Convert]::ToBase64String($utf8.GetBytes($indexHtml))
    $worker = $worker.Remove($indexMatch.Groups['b64'].Index, $indexMatch.Groups['b64'].Length).Insert($indexMatch.Groups['b64'].Index, $newIndexB64)

    $configMatch = [regex]::Match($worker, $configPattern)
    $configJson = $utf8.GetString([Convert]::FromBase64String($configMatch.Groups['b64'].Value))
    $config = $configJson | ConvertFrom-Json
    $config.facilityName = [string]$Values.facilityName
    $config.counterMode = 'auto'
    $config.counters = @()
    $newConfigJson = $config | ConvertTo-Json -Compress -Depth 20
    $newConfigB64 = [Convert]::ToBase64String($utf8.GetBytes($newConfigJson))
    $worker = $worker.Remove($configMatch.Groups['b64'].Index, $configMatch.Groups['b64'].Length).Insert($configMatch.Groups['b64'].Index, $newConfigB64)

    # Both queue runtime and editor wrapper must use the same clinic config.
    $exportStart = $worker.IndexOf('export default withLinkEditor(makeWorker(')
    $runtimeStart = $worker.IndexOf(',{"facilityName":', $exportStart)
    if ($exportStart -lt 0 -or $runtimeStart -lt $exportStart) { throw 'Konfigurasi runtime Worker editor tidak ditemui.' }
    $worker = $worker.Substring(0, $runtimeStart) + ',' + $newConfigJson + '),' + $newConfigJson + ');'

    $manifestPattern = '"/manifest\.webmanifest":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"application/manifest\+json"\}'
    $manifestMatch = [regex]::Match($worker, $manifestPattern)
    if (-not $manifestMatch.Success) { throw 'Manifest webapp tiada dalam Worker baseline.' }
    $manifest = $utf8.GetString([Convert]::FromBase64String($manifestMatch.Groups['b64'].Value)) | ConvertFrom-Json
    $manifest.name = [string]$Values.facilityName + ' | RxOTG'
    $manifestJson = $manifest | ConvertTo-Json -Compress -Depth 20
    $manifestB64 = [Convert]::ToBase64String($utf8.GetBytes($manifestJson))
    $worker = $worker.Remove($manifestMatch.Groups['b64'].Index, $manifestMatch.Groups['b64'].Length).Insert($manifestMatch.Groups['b64'].Index, $manifestB64)

    return $worker
}

function Write-Utf8NoBom {
    param([string]$Path, [string]$Content)
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($Path, $Content, $encoding)
}

function Test-PowerShellSyntax {
    param([string]$Path)
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    if (@($errors).Count -gt 0) {
        throw "Sintaks PowerShell gagal: $([IO.Path]::GetFileName($Path)): $($errors[0].Message)"
    }
}

function New-QRImages {
    param([string]$PortalUrl, [string]$RuntimeDirectory)
    $url = ([string]$PortalUrl).TrimEnd('/') + '/'
    if ($url -notmatch '^https://[\x20-\x7e]+/$') { throw 'URL untuk Kod QR mesti URL HTTPS ASCII yang sah.' }
    $scriptPath = Join-Path $PSScriptRoot 'Assets\RxOTG-QRMatrix.js'
    $cscript = Join-Path $env:SystemRoot 'System32\cscript.exe'
    if (-not (Test-Path -LiteralPath $scriptPath) -or -not (Test-Path -LiteralPath $cscript)) {
        throw 'Komponen QR Windows tidak ditemui dalam pakej setup.'
    }
    $output = @(& $cscript '//nologo' '//E:JScript' $scriptPath $url 2>&1)
    $firstLine = if ($output.Count -gt 0) { [string]$output[0] } else { '' }
    $header = [regex]::Match($firstLine, '^RxOTGQR:(\d+)$')
    if ($LASTEXITCODE -ne 0 -or $output.Count -lt 2 -or -not $header.Success) {
        throw 'Penjana Kod QR gagal menghasilkan matriks yang sah.'
    }
    $n = [int]$header.Groups[1].Value
    $rows = @($output | Select-Object -Skip 1 | ForEach-Object { [string]$_ })
    if ($n -lt 21 -or $n -gt 177 -or $rows.Count -ne $n) { throw 'Saiz matriks Kod QR tidak sah.' }
    foreach ($row in $rows) {
        if ($row.Length -ne $n -or $row -notmatch '^[01]+$') { throw 'Data matriks Kod QR rosak.' }
    }

    Add-Type -AssemblyName System.Drawing
    $folder = Join-Path $RuntimeDirectory 'Kod QR'
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $formats = @(
        @{ Name='RxOTG-Poster-A4-1800px.png'; Pixels=1800; Type=[System.Drawing.Imaging.ImageFormat]::Png },
        @{ Name='RxOTG-Tiket-100px.bmp'; Pixels=100; Type=[System.Drawing.Imaging.ImageFormat]::Bmp },
        @{ Name='RxOTG-Tiket-140px.bmp'; Pixels=140; Type=[System.Drawing.Imaging.ImageFormat]::Bmp },
        @{ Name='RxOTG-Tiket-180px.bmp'; Pixels=180; Type=[System.Drawing.Imaging.ImageFormat]::Bmp }
    )
    foreach ($item in $formats) {
        $pixels = [int]$item.Pixels
        $scale = [int][math]::Floor($pixels / ($n + 8))
        if ($scale -lt 1) { throw "Kod QR terlalu padat untuk imej $($item.Name)." }
        $margin = [int][math]::Floor(($pixels - $n * $scale) / 2)
        $bitmap = [System.Drawing.Bitmap]::new($pixels, $pixels, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
        try {
            $canvas = [System.Drawing.Graphics]::FromImage($bitmap)
            try {
                $canvas.Clear([System.Drawing.Color]::White)
                for ($y = 0; $y -lt $n; $y++) {
                    for ($x = 0; $x -lt $n; $x++) {
                        if ($rows[$y][$x] -eq '1') {
                            $canvas.FillRectangle([System.Drawing.Brushes]::Black, ($margin + $x * $scale), ($margin + $y * $scale), $scale, $scale)
                        }
                    }
                }
            } finally { $canvas.Dispose() }
            $bitmap.Save((Join-Path $folder $item.Name), $item.Type)
        } finally { $bitmap.Dispose() }
    }
    return $folder
}

function Write-PosterPdf {
    param([string]$Path, [System.Drawing.Bitmap]$Bitmap)
    if (-not ('RxOTGPosterPdf' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Text;
using System.Globalization;
public static class RxOTGPosterPdf {
    static void Text(Stream s,string value) { byte[] b=Encoding.ASCII.GetBytes(value);s.Write(b,0,b.Length); }
    public static void Save(string path, byte[] jpeg,int width,int height) {
        using(var s=new FileStream(path,FileMode.Create,FileAccess.Write)) {
            string pw=width>height?"841.89":"595.28",ph=width>height?"595.28":"841.89";long[] offsets=new long[6];Text(s,"%PDF-1.4\n");
            offsets[1]=s.Position;Text(s,"1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");
            offsets[2]=s.Position;Text(s,"2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n");
            offsets[3]=s.Position;Text(s,"3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 "+pw+" "+ph+"] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>\nendobj\n");
            offsets[4]=s.Position;Text(s,"4 0 obj\n<< /Type /XObject /Subtype /Image /Width "+width+" /Height "+height+" /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length "+jpeg.Length+" >>\nstream\n");s.Write(jpeg,0,jpeg.Length);Text(s,"\nendstream\nendobj\n");
            byte[] content=Encoding.ASCII.GetBytes("q\n"+pw+" 0 0 "+ph+" 0 0 cm\n/Im0 Do\nQ\n");offsets[5]=s.Position;Text(s,"5 0 obj\n<< /Length "+content.Length+" >>\nstream\n");s.Write(content,0,content.Length);Text(s,"endstream\nendobj\n");
            long xref=s.Position;Text(s,"xref\n0 6\n0000000000 65535 f \n");for(int i=1;i<=5;i++)Text(s,offsets[i].ToString("D10",CultureInfo.InvariantCulture)+" 00000 n \n");Text(s,"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF\n");
        }
    }
}
'@
    }
    $memory = New-Object IO.MemoryStream
    $encoder = @([System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' })[0]
    $parameters = New-Object System.Drawing.Imaging.EncoderParameters(1)
    $parameters.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]95)
    try {
        $Bitmap.Save($memory, $encoder, $parameters)
        [RxOTGPosterPdf]::Save($Path,$memory.ToArray(),$Bitmap.Width,$Bitmap.Height)
    } finally { $parameters.Dispose(); $memory.Dispose() }
}

function New-ClinicPoster {
    param($Values, [string]$RuntimeDirectory)
    Add-Type -AssemblyName System.Drawing
    $folder = Join-Path $RuntimeDirectory 'Kod QR'
    $templatePath = Join-Path $PSScriptRoot 'Assets/RxOTG-Poster-Template.png'
    $qrPath = Join-Path $folder 'RxOTG-Poster-A4-1800px.png'
    if (-not (Test-Path -LiteralPath $templatePath) -or -not (Test-Path -LiteralPath $qrPath)) { throw 'Template poster atau QR tidak ditemui.' }
    $template = [System.Drawing.Image]::FromFile($templatePath)
    $qr = [System.Drawing.Image]::FromFile($qrPath)
    $poster = [System.Drawing.Bitmap]::new(2480,3508,[System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $poster.SetResolution(300,300)
    $g = [System.Drawing.Graphics]::FromImage($poster)
    $navy = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0,26,50))
    $blue = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0,91,227))
    $format = New-Object System.Drawing.StringFormat
    $format.Alignment = [System.Drawing.StringAlignment]::Near
    $format.LineAlignment = [System.Drawing.StringAlignment]::Center
    $format.Trimming = [System.Drawing.StringTrimming]::None
    $font = $null
    try {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($template,0,0,2480,3508)
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $sx = 2480.0 / 1055.0; $sy = 3508.0 / 1491.0
        $name = ([string]$Values.facilityName).Trim()
        $x = [single](635*$sx); $w = [single](291*$sx)
        if ($name -match '^Farmasi\s+(.+)$') {
            $prefixFont = [System.Drawing.Font]::new('Segoe UI', [single](28*$sy), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
            try { $g.DrawString('Farmasi',$prefixFont,$navy,[System.Drawing.RectangleF]::new($x,[single](20*$sy),$w,[single](34*$sy)),$format) } finally { $prefixFont.Dispose() }
            $name = $Matches[1]
            $rect = [System.Drawing.RectangleF]::new($x,[single](53*$sy),$w,[single](49*$sy))
        } else { $rect = [System.Drawing.RectangleF]::new($x,[single](21*$sy),$w,[single](81*$sy)) }
        for ($size = 30; $size -ge 8; $size--) {
            if ($font) { $font.Dispose() }
            $font = [System.Drawing.Font]::new('Segoe UI',[single]($size*$sy),[System.Drawing.FontStyle]::Bold,[System.Drawing.GraphicsUnit]::Pixel)
            $measured = $g.MeasureString($name,$font,[int]$rect.Width,$format)
            if ($measured.Height -le $rect.Height -and $measured.Width -le $rect.Width) { break }
        }
        if ($measured.Height -gt $rect.Height -or $measured.Width -gt $rect.Width) { throw 'Nama farmasi terlalu panjang untuk poster. Gunakan nama ringkas hingga 80 aksara.' }
        $g.DrawString($name,$font,$blue,$rect,$format)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::NearestNeighbor
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
        $qrSize = [int][math]::Floor(323*$sx)
        $qrRect = [System.Drawing.Rectangle]::new([int](373*$sx),[int](502*$sy),$qrSize,$qrSize)
        $g.DrawImage($qr,$qrRect)
        $png = Join-Path $folder 'Poster-Klinik-A4.png'
        $pdf = Join-Path $folder 'Poster-Klinik-A4.pdf'
        $poster.Save($png,[System.Drawing.Imaging.ImageFormat]::Png)
        Write-PosterPdf $pdf $poster
        return $png
    } finally {
        if ($font) { $font.Dispose() }
        $format.Dispose(); $navy.Dispose(); $blue.Dispose(); $g.Dispose(); $poster.Dispose(); $qr.Dispose(); $template.Dispose()
    }
}

function Test-GeneratedPackage {
    param($Values, [string]$RuntimeDirectory, [string]$WorkerPath)
    $required = @(
        'Start-RxOTG-Controller.bat','RxOTG-Controller.ps1','RxOTG-Bridge-Automated.ps1',
        'RxOTG-Uploader.ps1','RxOTG-Uploader.config.json','RxOTG-Logo.ico','Cipta Shortcut Desktop.bat','RxOTG-Shortcut.ps1'
    )
    foreach ($name in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $RuntimeDirectory $name))) { throw "Fail akhir tiada: $name" }
    }
    foreach ($name in @('RxOTG-Controller.ps1','RxOTG-Bridge-Automated.ps1','RxOTG-Uploader.ps1','RxOTG-Shortcut.ps1')) {
        Test-PowerShellSyntax (Join-Path $RuntimeDirectory $name)
    }
    $uploaderConfig = Get-Content -LiteralPath (Join-Path $RuntimeDirectory 'RxOTG-Uploader.config.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$uploaderConfig.uploadUrl -ne ([string]$Values.workerUrl).TrimEnd('/') + '/' -or
        [string]$uploaderConfig.secret -ne [string]$Values.secret -or
        [int]$uploaderConfig.updateIntervalSeconds -ne 3) {
        throw 'Konfigurasi Uploader akhir tidak sepadan.'
    }
    $bridge = Get-Content -LiteralPath (Join-Path $RuntimeDirectory 'RxOTG-Bridge-Automated.ps1') -Raw -Encoding UTF8
    $uploader = Get-Content -LiteralPath (Join-Path $RuntimeDirectory 'RxOTG-Uploader.ps1') -Raw -Encoding UTF8
    if ($bridge -notmatch [regex]::Escape([string]$Values.qmsHost)) { throw 'Alamat QMS tiada dalam Bridge.' }
    if ($bridge -notmatch 'function Get-PhysicalCounterRecords' -or $bridge -notmatch 'PhysicalCounterIds') { throw 'Pengesanan kaunter Bridge tidak tersedia.' }
    if ($uploader -notmatch 'counterIds.ContainsKey') { throw 'Pengesahan ID kaunter Uploader tidak tersedia.' }

    $worker = Get-Content -LiteralPath $WorkerPath -Raw -Encoding UTF8
    $runtimeStart = $worker.LastIndexOf(',{"facilityName":')
    $runtimeEnd = $worker.LastIndexOf(');')
    $runtimeConfig = $worker.Substring($runtimeStart + 1, $runtimeEnd - $runtimeStart - 1) | ConvertFrom-Json
    if ([string]$runtimeConfig.facilityName -ne [string]$Values.facilityName -or
        [string]$runtimeConfig.counterMode -ne 'auto' -or @($runtimeConfig.counters).Count -ne 0) {
        throw 'Konfigurasi Cloudflare Worker tidak sepadan.'
    }
    $editorPattern = '"/editor":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"text/html; charset=utf-8"\}'
    if (-not [regex]::IsMatch($worker, $editorPattern) -or $worker -notmatch 'export default withLinkEditor\(makeWorker\(') { throw 'Worker editor tidak lengkap.' }
    $baselineWorker = Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Worker.js') -Raw -Encoding UTF8
    $configPattern = '"/config\.json":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"application/json"\}'
    $baselineConfigMatch = [regex]::Match($baselineWorker, $configPattern)
    if (-not $baselineConfigMatch.Success) { throw 'Konfigurasi Worker baseline tidak ditemui.' }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $baselineConfig = $utf8.GetString([Convert]::FromBase64String($baselineConfigMatch.Groups['b64'].Value)) | ConvertFrom-Json
    $expectedFeedback = @($baselineConfig.links | Where-Object { $_.id -eq 'feedback' })
    $actualFeedback = @($runtimeConfig.links | Where-Object { $_.id -eq 'feedback' })
    if ($expectedFeedback.Count -ne 1 -or $actualFeedback.Count -ne 1 -or
        [string]$actualFeedback[0].url -ne [string]$expectedFeedback[0].url) {
        throw 'Pautan maklum balas tetap dalam Worker tidak sepadan dengan baseline.'
    }
    $appPattern = '"/app\.js":\{"base64":"(?<b64>[A-Za-z0-9+/=]+)","type":"text/javascript; charset=utf-8"\}'
    $appMatch = [regex]::Match($worker, $appPattern)
    $baselineAppMatch = [regex]::Match($baselineWorker, $appPattern)
    if (-not $appMatch.Success -or -not $baselineAppMatch.Success -or
        $appMatch.Groups['b64'].Value -ne $baselineAppMatch.Groups['b64'].Value) {
        throw 'Kod aplikasi Worker tidak sepadan dengan baseline terbaru.'
    }
    $qrFolder = Join-Path $RuntimeDirectory 'Kod QR'
    foreach ($spec in @(
        @{Name='RxOTG-Poster-A4-1800px.png'; Pixels=1800},
        @{Name='RxOTG-Tiket-100px.bmp'; Pixels=100},
        @{Name='RxOTG-Tiket-140px.bmp'; Pixels=140},
        @{Name='RxOTG-Tiket-180px.bmp'; Pixels=180}
    )) {
        $path = Join-Path $qrFolder $spec.Name
        if (-not (Test-Path -LiteralPath $path)) { throw "Imej Kod QR tiada: $($spec.Name)" }
        $img = [System.Drawing.Image]::FromFile($path)
        try {
            if ($img.Width -ne $spec.Pixels -or $img.Height -ne $spec.Pixels) {
                throw "Saiz imej Kod QR tidak sepadan: $($spec.Name)"
            }
        } finally { $img.Dispose() }
    }
    $posterPath = Join-Path $qrFolder 'Poster-Klinik-A4.png'
    $posterPdf = Join-Path $qrFolder 'Poster-Klinik-A4.pdf'
    if (-not (Test-Path -LiteralPath $posterPath) -or -not (Test-Path -LiteralPath $posterPdf)) { throw 'Poster klinik tidak lengkap.' }
    $posterImage = [System.Drawing.Image]::FromFile($posterPath)
    try { if ($posterImage.Width -ne 2480 -or $posterImage.Height -ne 3508) { throw 'Saiz poster A4 tidak sepadan.' } } finally { $posterImage.Dispose() }
    $pdfBytes = [IO.File]::ReadAllBytes($posterPdf)
    if ($pdfBytes.Length -lt 1000 -or [Text.Encoding]::ASCII.GetString($pdfBytes,0,8) -ne '%PDF-1.4') { throw 'PDF poster tidak sah.' }
    foreach($spec in @(@{N='02-Portrait';W=2480;H=3508},@{N='03-Landscape';W=3508;H=2480})){
        $base=Join-Path $qrFolder ('Poster-'+$spec.N+'-A4')
        foreach($extension in @('.png','.pdf')){if(-not(Test-Path -LiteralPath ($base+$extension))){throw 'Poster tambahan tidak lengkap.'}}
        $img=[Drawing.Image]::FromFile($base+'.png')
        try{if($img.Width -ne $spec.W -or $img.Height -ne $spec.H){throw 'Saiz poster tambahan tidak sepadan.'}}finally{$img.Dispose()}
        $bytes=[IO.File]::ReadAllBytes($base+'.pdf')
        if($bytes.Length -lt 1000 -or [Text.Encoding]::ASCII.GetString($bytes,0,8) -ne '%PDF-1.4'){throw 'PDF poster tambahan tidak sah.'}
    }
    $cf=Join-Path (Split-Path $RuntimeDirectory) 'Cloudflare'
    Test-PowerShellSyntax (Join-Path $cf 'Portal-Key.ps1')
    if((Get-Sha256 (Join-Path $cf 'RxOTG-Logo.png')) -ne (Get-Sha256 (Join-Path $AssetDirectory 'RxOTG-Logo.png'))){throw 'Logo utiliti portal tidak lengkap.'}
    if(-not(Test-Path -LiteralPath (Join-Path $cf 'Kod & Key Portal RxOTG.bat'))){throw 'Utiliti portal tidak lengkap.'}
    foreach($n in @('RxOTG-Panduan-Pemasangan-Setup.pdf','RxOTG-Panduan-Harian-Editor.pdf')){
        $p=Join-Path (Split-Path $RuntimeDirectory) $n
        $bytes=[IO.File]::ReadAllBytes($p)
        if($bytes.Length -lt 1000 -or [Text.Encoding]::ASCII.GetString($bytes,0,5) -ne '%PDF-'){throw 'Panduan PDF tidak sah.'}
    }
    return $true
}

# Unified setup: v11 helper foundations and retained v13 workflow.
. (Join-Path $PSScriptRoot 'Portal-Key.ps1') -PortalFunctionsOnly

function Write-SetupJson([string]$Path,$Value) {
    $temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        [IO.File]::WriteAllText($temp,($Value|ConvertTo-Json -Depth 20),[Text.UTF8Encoding]::new($false))
        if(Test-Path -LiteralPath $Path){[IO.File]::Replace($temp,$Path,$temp+'.bak')}else{[IO.File]::Move($temp,$Path)}
    }finally{foreach($p in @($temp,($temp+'.bak'))){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}}
}
function Assert-SetupDependencies([string]$SystemDirectory=$PSScriptRoot) {
    foreach($n in @('RxOTG-Panduan-Pemasangan-Setup.pdf','RxOTG-Panduan-Harian-Editor.pdf')){
        $p=Join-Path (Split-Path $SystemDirectory) $n
        if(-not(Test-Path -LiteralPath $p) -or ([IO.File]::ReadAllBytes($p)).Length -lt 1000){throw 'Panduan PDF tidak lengkap. Extract semula ZIP penuh.'}
    }
    foreach($n in @('Portal-Key.ps1','RxOTG-Shortcut.ps1','AdditionalPosters.ps1')){
        if(-not(Test-Path -LiteralPath (Join-Path $SystemDirectory $n))){throw 'Komponen setup tidak lengkap. Extract semula ZIP penuh.'}
    }
}
function Get-ReleaseFingerprint {
    $items=@(Get-ChildItem -LiteralPath $PSScriptRoot -Recurse -File|Where-Object {$_.Extension -in @('.ps1','.js','.png','.ico','.json')})
    foreach($n in @('RxOTG-Panduan-Pemasangan-Setup.pdf','RxOTG-Panduan-Harian-Editor.pdf')){$items+=Get-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot) $n)}
    $lines=@($items|Sort-Object FullName|ForEach-Object { $_.FullName.Substring((Split-Path $PSScriptRoot).Length+1)+':'+(Get-Sha256 $_.FullName) }) -join "`n"
    $sha=[Security.Cryptography.SHA256]::Create()
    try{return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($lines)))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}
}

function New-ValuesObject {
    return [pscustomobject][ordered]@{facilityName='';clinicCode='';qmsHost='';workerUrl='';secret='';outputRoot=[Environment]::GetFolderPath('Desktop');mode='new';sourceRuntime='';projectDirectory=''}
}
function Get-ProjectDirectory($Values) {
    if(-not $Values.projectDirectory){
        $base=Join-Path $Values.outputRoot ('RxOTG-'+$Values.clinicCode.ToUpperInvariant())
        $p=$base;$index=2
        while(Test-Path -LiteralPath $p){$p=$base+' ('+$index+')';$index++}
        $Values | Add-Member -NotePropertyName projectDirectory -NotePropertyValue $p -Force
    }
    return $Values.projectDirectory
}
function Save-State($Values,[string]$ProjectDirectory) {
    $state=[ordered]@{facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost;workerUrl=$Values.workerUrl;version='1.13'}
    Write-SetupJson (Join-Path $ProjectDirectory 'RxOTG-Setup.state.json') $state
}
function Read-UpgradeValues([string]$RuntimeDirectory) {
    $v=New-ValuesObject;$v.mode='upgrade';$v.sourceRuntime=[IO.Path]::GetFullPath($RuntimeDirectory)
    $cfg=Join-Path $RuntimeDirectory 'RxOTG-Uploader.config.json'
    if(Test-Path -LiteralPath $cfg){try{$c=Get-Content -LiteralPath $cfg -Raw -Encoding UTF8|ConvertFrom-Json;$v.workerUrl=[string]$c.uploadUrl;$v.secret=[string]$c.secret}catch{throw 'Konfigurasi lama tidak dapat dibaca. Baiki JSON atau pilih folder operasi yang betul.'}}
    $meta=Join-Path $RuntimeDirectory 'RxOTG-Clinic.json'
    if(-not(Test-Path -LiteralPath $meta)){$meta=Join-Path (Split-Path $RuntimeDirectory) 'RxOTG-Setup.state.json'}
    if(Test-Path -LiteralPath $meta){try{$m=Get-Content -LiteralPath $meta -Raw -Encoding UTF8|ConvertFrom-Json;foreach($n in @('facilityName','clinicCode','qmsHost')){if($m.$n){$v.$n=[string]$m.$n}}}catch{throw 'Metadata lama tidak dapat dibaca. Pilih folder operasi yang lengkap.'}}
    $p=Join-Path $RuntimeDirectory 'RxOTG-Controller.ps1'
    if(Test-Path -LiteralPath $p){
        $s=Get-Content -LiteralPath $p -Raw -Encoding UTF8
        $m=[regex]::Match($s,'(?m)^\$FacilityName\s*=\s*''((?:''''|[^''])*)''')
        if($m.Success -and -not $v.facilityName){$v.facilityName=$m.Groups[1].Value.Replace("''","'")}
        $m=[regex]::Match($s,'(?m)^\$MonitorUrl\s*=\s*''http://([^/]+)/')
        if($m.Success -and -not $v.qmsHost){$v.qmsHost=$m.Groups[1].Value}
    }
    if(-not(Test-Path -LiteralPath (Join-Path $RuntimeDirectory 'RxOTG-Bridge-Automated.ps1'))){throw 'Pilih folder operasi yang mengandungi fail Bridge.'}
    return $v
}
function New-CloudflarePackage($Values) {
    Test-SetupValues $Values;Assert-Baseline;Assert-SetupDependencies
    if(-not $Values.secret){if($Values.mode -eq 'upgrade'){throw 'Masukkan key aktif.'};$Values.secret=New-StrongSecret}
    if($Values.secret.Length -lt 24 -or $Values.secret.Length -gt 512 -or $Values.secret -match '[\r\n]'){throw 'Key tidak sah.'}
    $project=Get-ProjectDirectory $Values
    $cf=Join-Path $project 'Cloudflare';$rt=Join-Path $project 'RxOTG'
    New-Item -ItemType Directory -Path $cf,$rt -Force|Out-Null
    if(Test-Path -LiteralPath (Join-Path $rt 'RxOTG-Uploader.config.json')){throw 'Folder ini sudah siap. Mulakan setup semula untuk hasil baharu.'}
    Write-Utf8NoBom (Join-Path $cf 'RxOTG-Worker.txt') (Convert-Worker $Values)
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Portal-Key.ps1') -Destination (Join-Path $cf 'Portal-Key.ps1') -Force
    Copy-Item -LiteralPath (Join-Path $AssetDirectory 'RxOTG-Logo.png') -Destination (Join-Path $cf 'RxOTG-Logo.png') -Force
    Write-Utf8NoBom (Join-Path $cf 'Kod & Key Portal RxOTG.bat') "@echo off`r`nsetlocal`r`n`"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Minimized -File `"%~dp0Portal-Key.ps1`"`r`nset `"RESULT=%ERRORLEVEL%`"`r`nif not `"%RESULT%`"==`"0`" (`r`n    `"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoLogo -NoProfile -WindowStyle Normal -Command `"exit 0`"`r`n    pause`r`n)`r`nexit /b %RESULT%`r`n"
    Write-SetupJson (Join-Path $rt 'RxOTG-Portal.pending.json') @{uploadUrl=$Values.workerUrl;secret=$Values.secret;updateIntervalSeconds=3}
    Write-SetupJson (Join-Path $cf 'RxOTG-Candidate.json') @{build='1.13';sourceFingerprint=(Get-ReleaseFingerprint);workerSha256=(Get-Sha256 (Join-Path $cf 'RxOTG-Worker.txt'));facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost}
    Save-State $Values $project
    return $project
}
function Test-PortalOnline([string]$PortalUrl,[string]$FacilityName,[string]$Secret) {
    $r=Test-PortalKey $PortalUrl $Secret
    if(-not $r.ok){return [pscustomobject]@{Ok=$false;Message=$r.message}}
    try{
        $h=Invoke-RestMethod -Uri ([Uri]::new([Uri]$PortalUrl,'/health')) -TimeoutSec 8
        $c=Invoke-RestMethod -Uri ([Uri]::new([Uri]$PortalUrl,'/config.json')) -TimeoutSec 8
        if($h.build -ne '1.13'){return [pscustomobject]@{Ok=$false;Message='Deploy kod Worker v1.13 pada Worker sedia ada, kemudian semak semula.'}}
        if($c.facilityName -ne $FacilityName -or $c.counterMode -ne 'auto'){return [pscustomobject]@{Ok=$false;Message='Nama farmasi atau konfigurasi portal tidak sepadan.'}}
        return [pscustomobject]@{Ok=$true;Message='Key diterima. Portal v1.13 disahkan.'}
    }catch{return [pscustomobject]@{Ok=$false;Message='Portal tidak dapat dihubungi. Semak sambungan dan cuba lagi.'}}
}
function New-FinalPackage($Values) {
    Test-SetupValues $Values -RequireWorkerUrl;Assert-Baseline;Assert-SetupDependencies
    $project=Get-ProjectDirectory $Values
    $rt=Join-Path $project 'RxOTG';$cf=Join-Path $project 'Cloudflare'
    $pendingPath=Join-Path $rt 'RxOTG-Portal.pending.json'
    if(Test-Path -LiteralPath (Join-Path $rt 'RxOTG-Uploader.config.json')){throw 'Folder ini sudah diaktifkan. Mulakan setup baharu untuk hasil lain.'}
    if(-not(Test-Path -LiteralPath $pendingPath)){throw 'Konfigurasi persediaan tiada. Jana kod dan key portal dahulu.'}
    try{$pending=Get-Content -LiteralPath $pendingPath -Raw -Encoding UTF8|ConvertFrom-Json}catch{throw 'Konfigurasi persediaan tidak lengkap. Jana kod dan key portal semula.'}
    if(([string]$pending.uploadUrl).TrimEnd('/') -ne $Values.workerUrl.TrimEnd('/')){throw 'URL persediaan tidak sepadan. Jana kod dan key portal semula.'}
    $Values.secret=[string]$pending.secret
    if($pending.preservedWorkerUrl -and ([string]$pending.preservedWorkerUrl).TrimEnd('/') -ne $Values.workerUrl.TrimEnd('/')){throw 'URL portal asal tidak sepadan dengan konfigurasi lama.'}
    if($pending.preservedSourceRuntime){
        $Values.mode='upgrade';$Values.sourceRuntime=[string]$pending.preservedSourceRuntime
        $old=Read-UpgradeValues $Values.sourceRuntime
        if($old.qmsHost -and $old.qmsHost -ne $Values.qmsHost){throw 'IP / hostname QMS tidak sepadan dengan pemasangan lama. Semak maklumat farmasi.'}
        $b=Join-Path $Values.sourceRuntime 'RxOTG-Bridge-Automated.ps1'
        if(-not $pending.preservedBridgeHash -or (Get-Sha256 $b) -ne ([string]$pending.preservedBridgeHash).ToLowerInvariant()){throw 'Bridge lama berubah atau tidak lengkap. Pilih konfigurasi lama semula.'}
    }
    $pendingHash=Get-Sha256 $pendingPath
    $candidate=Get-Content -LiteralPath (Join-Path $cf 'RxOTG-Candidate.json') -Raw -Encoding UTF8|ConvertFrom-Json
    if($candidate.sourceFingerprint -ne (Get-ReleaseFingerprint) -or $candidate.workerSha256 -ne (Get-Sha256 (Join-Path $cf 'RxOTG-Worker.txt')) -or $candidate.facilityName -ne $Values.facilityName -or $candidate.clinicCode -ne $Values.clinicCode -or $candidate.qmsHost -ne $Values.qmsHost){throw 'Fail persediaan berubah. Jana kod dan key portal semula.'}
    $check=Test-PortalOnline $Values.workerUrl $Values.facilityName $Values.secret
    if(-not $check.Ok){throw $check.Message}
    $stage=Join-Path $project ('.RxOTG-preparing-'+[guid]::NewGuid().ToString('N'))
    $savedPending=Join-Path $project ('.RxOTG-pending-'+[guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $stage)
    try{
        [IO.File]::WriteAllText((Join-Path $stage 'RxOTG-Controller.ps1'),(Convert-Controller $Values),[Text.UTF8Encoding]::new($true))
        if($Values.mode -eq 'upgrade'){
            $oldBridge=Join-Path $Values.sourceRuntime 'RxOTG-Bridge-Automated.ps1'
            Copy-Item -LiteralPath $oldBridge -Destination $stage
            if((Get-Sha256 $oldBridge) -ne (Get-Sha256 (Join-Path $stage 'RxOTG-Bridge-Automated.ps1'))){throw 'Salinan Bridge tidak sepadan.'}
        }else{Write-Utf8NoBom (Join-Path $stage 'RxOTG-Bridge-Automated.ps1') (Convert-Bridge $Values)}
        [IO.File]::WriteAllText((Join-Path $stage 'RxOTG-Uploader.ps1'),(Convert-Uploader $Values),[Text.UTF8Encoding]::new($true))
        Copy-Item -LiteralPath (Join-Path $BaselineDirectory 'Start-RxOTG-Controller.bat') -Destination $stage
        Copy-Item -LiteralPath (Join-Path $AssetDirectory 'RxOTG-Logo.ico') -Destination $stage
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'RxOTG-Shortcut.ps1') -Destination $stage
        Write-Utf8NoBom (Join-Path $stage 'Cipta Shortcut Desktop.bat') "@echo off`r`npowershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"%~dp0RxOTG-Shortcut.ps1`"`r`npause`r`n"
        Write-SetupJson (Join-Path $stage 'RxOTG-Uploader.config.json') @{uploadUrl=$Values.workerUrl.TrimEnd('/')+'/';secret=$Values.secret;updateIntervalSeconds=3}
        Write-SetupJson (Join-Path $stage 'RxOTG-Clinic.json') @{facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost}
        [void](New-QRImages $Values.workerUrl $stage);[void](New-ClinicPoster $Values $stage);New-AdditionalPosters $Values $stage
        foreach($n in @('RxOTG-Panduan-Pemasangan-Setup.pdf','RxOTG-Panduan-Harian-Editor.pdf')){Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot) $n) -Destination $project -Force}
        [void](Test-GeneratedPackage $Values $stage (Join-Path $cf 'RxOTG-Worker.txt'))
        $check=Test-PortalOnline $Values.workerUrl $Values.facilityName $Values.secret
        if(-not $check.Ok){throw $check.Message}
        if((Get-Sha256 $pendingPath) -ne $pendingHash){throw 'Konfigurasi berubah semasa semakan. Tutup utiliti key dan cuba Semak & siapkan semula.'}
        Save-State $Values $project
        $files=@(Get-ChildItem -LiteralPath $stage -Recurse -File|Where-Object {$_.Name -ne 'RxOTG-Uploader.config.json'}|ForEach-Object{@{path=$_.FullName.Substring($stage.Length+1);sha256=(Get-Sha256 $_.FullName)}})
        Write-SetupJson (Join-Path $stage 'RxOTG-Release.json') @{build='1.13';release='v13';sourceFingerprint=$candidate.sourceFingerprint;portalVerifiedAt=[DateTime]::UtcNow.ToString('o');workerSha256=$candidate.workerSha256;files=$files}
        # Promote only after every operation that can fail has passed. Restore pending on rename failure.
        [IO.Directory]::Move($rt,$savedPending)
        try{[IO.Directory]::Move($stage,$rt)}catch{[IO.Directory]::Move($savedPending,$rt);throw}
        # Commit already succeeded; cleanup failure must not turn a valid release into a reported failure.
        Remove-Item -LiteralPath $savedPending -Recurse -Force -ErrorAction SilentlyContinue
        return $rt
    }finally{if(Test-Path -LiteralPath $stage){Remove-Item -LiteralPath $stage -Recurse -Force}}
}

function Set-SetupPlaceholder($Control,[string]$Text) {
    if(-not ('RxOTGCueBanner' -as [type])){
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RxOTGCueBanner {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, string lParam);
}
'@
    }
    [void][RxOTGCueBanner]::SendMessage($Control.Handle,0x1501,[IntPtr]1,$Text)
}
function Set-CandidatePortalUrl($Values) {
    Test-SetupValues $Values -RequireWorkerUrl
    $p=Join-Path (Get-ProjectDirectory $Values) 'RxOTG/RxOTG-Portal.pending.json'
    $c=Read-PortalConfiguration $p
    if($c.preservedWorkerUrl -and ([string]$c.preservedWorkerUrl).TrimEnd('/') -ne $Values.workerUrl.TrimEnd('/')){throw 'Gunakan URL portal asal yang sepadan dengan konfigurasi lama.'}
    if(([string]$c.uploadUrl).TrimEnd('/') -ne $Values.workerUrl.TrimEnd('/')){$c.uploadUrl=$Values.workerUrl;Write-SetupJson $p $c}
    $Values.secret=[string]$c.secret
}
function Show-SetupGui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    if (-not ('RxOTGCueBanner' -as [type])) {
        Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class RxOTGCueBanner {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, string lParam);
}
"@
    }

    $form.Text = 'RxOTG - Full Setup'
    $form.ClientSize = New-Object System.Drawing.Size(764,660)
    $form.StartPosition = 'CenterScreen'
    $form.Font = New-Object System.Drawing.Font('Segoe UI',10)
    $form.MaximizeBox = $false
    $form.FormBorderStyle = 'FixedDialog'
    $form.AutoScroll = $true

    $header = New-Object System.Windows.Forms.Panel
    $header.Location = New-Object System.Drawing.Point(0,0)
    $header.Size = New-Object System.Drawing.Size(764,72)
    $header.BackColor = [System.Drawing.Color]::FromArgb(24,51,75)
    $form.Controls.Add($header)

    $logoPath = Join-Path $PSScriptRoot 'Assets\RxOTG-Logo.png'
    if (Test-Path -LiteralPath $logoPath) {
        $logo = New-Object System.Windows.Forms.PictureBox
        $logo.Location = New-Object System.Drawing.Point(24,8)
        $logo.Size = New-Object System.Drawing.Size(54,54)
        $logo.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
        $logo.ImageLocation = $logoPath
        $header.Controls.Add($logo)
    }

    $title = New-Object System.Windows.Forms.Label
    $title.Text = 'RxOTG - Full Setup'
    $title.Font = New-Object System.Drawing.Font('Segoe UI Semibold',16)
    $title.ForeColor = [System.Drawing.Color]::White
    $title.BackColor = [System.Drawing.Color]::Transparent
    $title.AutoSize = $true; $title.Location = New-Object System.Drawing.Point(96,8)
    $header.Controls.Add($title)

    $subtitle = New-Object System.Windows.Forms.Label
    $subtitle.Text = 'Portal RxOTG disiarkan melalui Cloudflare. Ikut panduan PDF dalam folder setup.'
    $subtitle.ForeColor = [System.Drawing.Color]::LightGray
    $subtitle.BackColor = [System.Drawing.Color]::Transparent
    $subtitle.AutoSize = $true; $subtitle.Location = New-Object System.Drawing.Point(98,42)
    $header.Controls.Add($subtitle)

    $step1 = New-Object System.Windows.Forms.GroupBox
    $step1.Text = 'LANGKAH 1 - Maklumat farmasi'
    $step1.Font = New-Object System.Drawing.Font('Segoe UI Semibold',10,[System.Drawing.FontStyle]::Bold)
    $step1.Location = New-Object System.Drawing.Point(20,85)
    $step1.Size = New-Object System.Drawing.Size(720,224)
    $form.Controls.Add($step1)

    $fields = @(
        @('Nama farmasi (maks. 80 aksara)','facilityName',31),
        @('Kod fasiliti - nama folder','clinicCode',67),
        @('IP / hostname QMS','qmsHost',103),
        @('Folder output','outputRoot',139)
    )
    $boxes = @{}
    foreach ($field in $fields) {
        $fieldY = [int]$field[2]
        $boxY = $fieldY - 3
        $label = New-Object System.Windows.Forms.Label
        $label.Text = $field[0]; $label.Location = New-Object System.Drawing.Point(15,$fieldY); $label.Size = New-Object System.Drawing.Size(285,29)
        $step1.Controls.Add($label)
        $box = New-Object System.Windows.Forms.TextBox
        $box.Location = New-Object System.Drawing.Point(305,$boxY); $box.Size = New-Object System.Drawing.Size(385,28)
        $boxes[$field[1]] = $box; $step1.Controls.Add($box)
    }
    $boxes['facilityName'].MaxLength = 80
    $boxes['outputRoot'].Text = [Environment]::GetFolderPath('Desktop')
    [void][RxOTGCueBanner]::SendMessage($boxes['facilityName'].Handle,0x1501,[IntPtr]1,'Contoh: Farmasi KK Sungkai')
    [void][RxOTGCueBanner]::SendMessage($boxes['clinicCode'].Handle,0x1501,[IntPtr]1,'Contoh: KKS')
    [void][RxOTGCueBanner]::SendMessage($boxes['qmsHost'].Handle,0x1501,[IntPtr]1,'Contoh: 10.138.2.77')
    $browse = New-Object System.Windows.Forms.Button
    $browse.Text='Pilih...'; $browse.Location=New-Object System.Drawing.Point(610,136); $browse.Size=New-Object System.Drawing.Size(80,30)
    $boxes['outputRoot'].Size = New-Object System.Drawing.Size(295,28)
    $browse.Add_Click({
        $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
        if ($dialog.ShowDialog() -eq 'OK') { $boxes['outputRoot'].Text = $dialog.SelectedPath }
    })
    $step1.Controls.Add($browse)

    $button1 = New-Object System.Windows.Forms.Button
    $button1.UseMnemonic=$false;$button1.Text='Jana kod & key portal'; $button1.Location=New-Object System.Drawing.Point(305,178); $button1.Size=New-Object System.Drawing.Size(385,34)
    $step1.Controls.Add($button1)

    foreach ($control in $step1.Controls) { $control.Font = $form.Font }

    $step2 = New-Object System.Windows.Forms.GroupBox
    $step2.Text = 'LANGKAH 2 - Sediakan Cloudflare dan jana folder RxOTG'
    $step2.Font = New-Object System.Drawing.Font('Segoe UI Semibold',10,[System.Drawing.FontStyle]::Bold)
    $step2.Location = New-Object System.Drawing.Point(20,323)
    $step2.Size = New-Object System.Drawing.Size(720,222)
    $form.Controls.Add($step2)

    $workerLabel = New-Object System.Windows.Forms.Label
    $workerLabel.Text='URL Portal RxOTG (HTTPS)'; $workerLabel.Location=New-Object System.Drawing.Point(15,31); $workerLabel.Size=New-Object System.Drawing.Size(285,25)
    $step2.Controls.Add($workerLabel)
    $workerBox = New-Object System.Windows.Forms.TextBox
    $workerBox.Location=New-Object System.Drawing.Point(305,28); $workerBox.Size=New-Object System.Drawing.Size(385,28)
    $boxes['workerUrl']=$workerBox; $step2.Controls.Add($workerBox)
    [void][RxOTGCueBanner]::SendMessage($workerBox.Handle,0x1501,[IntPtr]1,'Contoh: https://rxotg.farmasikksungkai.workers.dev/')

    $secretLabel = New-Object System.Windows.Forms.Label
    $secretLabel.Text='Kod Worker dan UPDATE_KEY';$secretLabel.Location=New-Object System.Drawing.Point(15,66);$secretLabel.Size=New-Object System.Drawing.Size(285,25);$step2.Controls.Add($secretLabel)
    $utility=New-Object System.Windows.Forms.Button
    $utility.UseMnemonic=$false;$utility.Text='Kod & Key Portal RxOTG';$utility.Location=New-Object System.Drawing.Point(305,61);$utility.Size=New-Object System.Drawing.Size(385,32);$utility.Enabled=$false;$step2.Controls.Add($utility)

    $verifyPortal = New-Object System.Windows.Forms.Button
    $verifyPortal.Text='Semak portal'; $verifyPortal.Location=New-Object System.Drawing.Point(305,102); $verifyPortal.Size=New-Object System.Drawing.Size(158,32); $verifyPortal.Enabled=$false
    $step2.Controls.Add($verifyPortal)

    $button2 = New-Object System.Windows.Forms.Button
    $button2.Text='Jana folder RxOTG'; $button2.Location=New-Object System.Drawing.Point(471,102); $button2.Size=New-Object System.Drawing.Size(219,32); $button2.Enabled=$false
    $step2.Controls.Add($button2)

    $portalCheck = New-Object System.Windows.Forms.Label
    $portalCheck.Text="Sebelum klik Semak portal: isi URL di atas, deploy kod Worker, sediakan DB`r`ndan simpan UPDATE_KEY di Cloudflare. Ikuti panduan PDF untuk langkah penuh."; $portalCheck.Location=New-Object System.Drawing.Point(15,144); $portalCheck.Size=New-Object System.Drawing.Size(690,66); $portalCheck.AutoEllipsis=$false; $portalCheck.TextAlign=[System.Drawing.ContentAlignment]::TopLeft
    $step2.Controls.Add($portalCheck)
    foreach ($control in $step2.Controls) { $control.Font = $form.Font }

    $status = New-Object System.Windows.Forms.Label
    $status.UseMnemonic=$false;$status.Text='Sedia.'; $status.Location=New-Object System.Drawing.Point(28,555); $status.Size=New-Object System.Drawing.Size(690,55)
    $form.Controls.Add($status)

    $script:v=New-ValuesObject
    $script:LastCloudflareFolder='';$script:LastRuntimeFolder='';$script:VerifiedCandidate=''
    $getValues = {
        foreach($n in @('facilityName','clinicCode','qmsHost','outputRoot','workerUrl')){$script:v.$n=$boxes[$n].Text.Trim()}
        return $script:v
    }
    $refreshCandidate = {
        $v=& $getValues
        $pending=Join-Path (Get-ProjectDirectory $v) 'RxOTG/RxOTG-Portal.pending.json'
        if(-not(Test-Path -LiteralPath $pending)){throw 'Klik Jana kod & key portal di Langkah 1 dahulu.'}
        $c=Read-PortalConfiguration $pending
        $v.secret=[string]$c.secret
        return $v
    }
    $invalidatePortal = {
        $script:VerifiedCandidate='';$button2.Enabled=$false
        $verifyPortal.Enabled=[bool]$script:LastCloudflareFolder
        $status.ForeColor=[System.Drawing.Color]::DarkOrange
        $status.Text='Lengkapkan Cloudflare mengikut panduan PDF, kemudian klik Semak portal.'
    }
    $workerBox.Add_TextChanged($invalidatePortal)
    $button1.Add_Click({
        try {
            $form.UseWaitCursor=$true;$v=& $getValues
            $project=New-CloudflarePackage $v
            $script:LastCloudflareFolder=Join-Path $project 'Cloudflare';$utility.Enabled=$true
            foreach($n in @('facilityName','clinicCode','qmsHost','outputRoot')){$boxes[$n].ReadOnly=$true}
            $browse.Enabled=$false;$button1.Enabled=$false
            & $invalidatePortal;$status.ForeColor=[System.Drawing.Color]::DarkGreen
            $status.Text='Kod dan key portal siap. Teruskan ke Langkah 2; buka Kod & Key Portal RxOTG untuk menyalin kod dan key.'
            [void][System.Windows.Forms.MessageBox]::Show("Kod dan key portal berjaya dijana.`r`n`r`nTeruskan ke Langkah 2:`r`n1. Buka Kod & Key Portal RxOTG untuk menyalin kod dan key.`r`n2. Lengkapkan Cloudflare mengikut panduan PDF.`r`n3. Masukkan URL portal dan klik Semak portal.",'Langkah 1 siap')
        }catch{$status.ForeColor=[System.Drawing.Color]::DarkRed;$status.Text=$_.Exception.Message}
        finally{$form.UseWaitCursor=$false}
    })
    $utility.Add_Click({
        try{
            Show-PortalKeyGui -ConfigurationPath (Join-Path (Split-Path $script:LastCloudflareFolder) 'RxOTG/RxOTG-Portal.pending.json') -Owner $form
            & $invalidatePortal
        }catch{$status.Text=$_.Exception.Message}
    })
    $verifyPortal.Add_Click({
        try{
            $form.UseWaitCursor=$true;$verifyPortal.Enabled=$false
            $v=& $refreshCandidate;Set-CandidatePortalUrl $v
            $check=Test-PortalOnline $v.workerUrl $v.facilityName $v.secret
            if(-not $check.Ok){throw $check.Message}
            $script:VerifiedCandidate=Get-Sha256 (Join-Path $v.projectDirectory 'RxOTG/RxOTG-Portal.pending.json')
            $button2.Enabled=$true;$status.ForeColor=[System.Drawing.Color]::DarkGreen;$status.Text='Portal disahkan. Klik Jana folder RxOTG untuk menyiapkan pemasangan.'
        }catch{$script:VerifiedCandidate='';$button2.Enabled=$false;$status.ForeColor=[System.Drawing.Color]::DarkRed;$status.Text=$_.Exception.Message}
        finally{$form.UseWaitCursor=$false;$verifyPortal.Enabled=$true}
    })
    $button2.Add_Click({
        try{
            $form.UseWaitCursor=$true;$v=& $refreshCandidate
            if($script:VerifiedCandidate -ne (Get-Sha256 (Join-Path $v.projectDirectory 'RxOTG/RxOTG-Portal.pending.json'))){throw 'Konfigurasi berubah. Klik Semak portal semula.'}
            $runtime=New-FinalPackage $v
            $script:LastRuntimeFolder=$runtime;$button2.Enabled=$false;$verifyPortal.Enabled=$false;$utility.Enabled=$true
            $status.ForeColor=[System.Drawing.Color]::DarkGreen;$status.Text='LULUS. Folder RxOTG siap. Letakkan di lokasi akhir dan jalankan Cipta Shortcut Desktop.'
            Start-Process explorer.exe -ArgumentList "`"$(Split-Path $runtime)`""
        }catch{$status.ForeColor=[System.Drawing.Color]::DarkRed;$status.Text=$_.Exception.Message}
        finally{$form.UseWaitCursor=$false}
    })
    $guide=New-Object System.Windows.Forms.LinkLabel
    $guide.Text='Buka panduan PDF';$guide.Location=New-Object System.Drawing.Point(28,620);$guide.Size=New-Object System.Drawing.Size(300,28)
    $guide.Add_LinkClicked({Start-Process (Join-Path (Split-Path $PSScriptRoot) 'RxOTG-Panduan-Pemasangan-Setup.pdf')});$form.Controls.Add($guide)
    $close=New-Object System.Windows.Forms.Button
    $close.FlatStyle='Flat';$close.FlatAppearance.BorderSize=1;$close.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(155,180,195);$close.UseVisualStyleBackColor=$false;$close.BackColor=[Drawing.Color]::White;
    $close.Text='Tutup';$close.Location=New-Object System.Drawing.Point(620,615);$close.Size=New-Object System.Drawing.Size(100,32);$close.Add_Click({$form.Close()});$form.Controls.Add($close)
    try{[void]$form.ShowDialog()}finally{$form.Dispose()}
}

. (Join-Path $PSScriptRoot 'AdditionalPosters.ps1')

if ($FunctionsOnly) { return }
try {
    if (-not [string]::IsNullOrWhiteSpace($ConfigFile)) {
        $values = Get-Content -LiteralPath $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($Stage -in @('Cloudflare','All')) { [void](New-CloudflarePackage $values) }
        if ($Stage -in @('Final','All')) { [void](New-FinalPackage $values) }
        Write-Host 'RxOTG setup LULUS.' -ForegroundColor Green
    } else {
        Show-SetupGui
    }
} catch {
    throw
}
