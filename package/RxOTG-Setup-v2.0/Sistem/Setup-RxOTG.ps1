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
    'RxOTG-Controller.ps1' = 'd2e362ce16c003f22be07b19cd05835f427016d202110dc5a57da6cb4bb8d73b'
    'RxOTG-Uploader.config.example.json' = '70f172787f1ce2259633cf0c497c6aaa90519ac4bcfac2a5c9f1e9729b37a242'
    'RxOTG-Uploader.ps1' = 'd7b61178d024422c396475c7664f582267dfe45f2e474b93c27e0b57fcf62aa3'
    'RxOTG-Worker.js' = '2f61122a27ac018a7979ac0a8fedc552dc08c2fa9faacfc5e6f1745df2cb1c9e'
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
    # PowerShell also treats typographic single quotes as quote characters.
    return ($Value -replace '[''\u2018\u2019\u201A\u201B]', '$0$0')
}

$DefaultTicketSeries = '1000-1999, 2000-2999, 3000-3999'

function ConvertTo-PlainFacilityName {
    param([string]$Value)
    # Names pasted from Word often carry typographic quotes; store plain ones.
    return (($Value -replace '[\u2018\u2019\u201A\u201B\u2032]', "'") -replace '[\u201C\u201D\u201E\u201F\u2033]', '"')
}

function ConvertTo-TicketSeries {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { $Text = $DefaultTicketSeries }
    $items = @($Text -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($items.Count -lt 1 -or $items.Count -gt 9) { throw 'Siri nombor tiket: masukkan 1 hingga 9 julat, contoh 1000-1999, 2000-2999.' }
    $series = @()
    foreach ($item in $items) {
        $m = [regex]::Match($item, '^(\d{4,6})\s*-\s*(\d{4,6})$')
        if (-not $m.Success) { throw "Siri nombor tiket tidak sah: '$item'. Gunakan format 1000-1999." }
        $digits = $m.Groups[1].Value.Length
        $min = [int]$m.Groups[1].Value; $max = [int]$m.Groups[2].Value
        if ($m.Groups[2].Value.Length -ne $digits -or $min -lt [int][math]::Pow(10, $digits - 1) -or $min -gt $max) {
            throw "Siri nombor tiket tidak sah: '$item'. Nombor awal mesti lebih kecil daripada nombor akhir, dengan bilangan digit yang sama."
        }
        foreach ($s in $series) { if ($min -le $s.max -and $max -ge $s.min) { throw "Siri nombor tiket bertindih: '$item'." } }
        $series += [pscustomobject][ordered]@{ min = $min; max = $max }
    }
    return ,$series
}

function Format-TicketSeries {
    param($Series)
    return (@($Series) | Where-Object { $_ } | ForEach-Object { '{0}-{1}' -f $_.min, $_.max }) -join ', '
}

function Test-FeedbackUrl {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '' }
    $Value = $Value.Trim()
    $u = $null
    if ($Value.Length -gt 2048 -or $Value -match '\s' -or -not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$u) -or
        $u.Scheme -ne 'https' -or $u.UserInfo -or $u.Host -notmatch '\.') {
        throw 'URL borang maklum balas mesti bermula https:// (contoh: alamat Google Form klinik).'
    }
    return $Value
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

    foreach ($n in @('ticketSeries','feedbackUrl')) {
        if (-not ($Values.PSObject.Properties.Name -contains $n)) { $Values | Add-Member -NotePropertyName $n -NotePropertyValue '' }
    }
    $Values.facilityName = ConvertTo-PlainFacilityName ([string]$Values.facilityName)
    # Blank = no fixed range: the portal accepts any 4 to 6 digit ticket number, so it follows the clinic's own QMS numbering.
    if (-not [string]::IsNullOrWhiteSpace([string]$Values.ticketSeries)) { $Values.ticketSeries = Format-TicketSeries (ConvertTo-TicketSeries ([string]$Values.ticketSeries)) } else { $Values.ticketSeries = '' }
    $Values.feedbackUrl = Test-FeedbackUrl ([string]$Values.feedbackUrl)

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
    if ([string]::IsNullOrWhiteSpace([string]$Values.ticketSeries)) { $config.ticketSeries = @() } else { $config.ticketSeries = ConvertTo-TicketSeries ([string]$Values.ticketSeries) }
    # The feedback section always ships with the baseline link; the clinic changes or removes it later in /editor.
    if ($Values.feedbackUrl) {
        foreach ($link in @($config.links)) { if ($link.id -eq 'feedback') { $link.url = [string]$Values.feedbackUrl } }
    }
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
        'RxOTG-Uploader.ps1','RxOTG-Uploader.config.json','RxOTG-Logo.ico','Cipta Shortcut Desktop.bat','RxOTG-Shortcut.ps1','RxOTG-TaskLog.ps1'
    )
    foreach ($name in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $RuntimeDirectory $name))) { throw "Fail akhir tiada: $name" }
    }
    foreach ($name in @('RxOTG-Controller.ps1','RxOTG-Bridge-Automated.ps1','RxOTG-Uploader.ps1','RxOTG-Shortcut.ps1','RxOTG-TaskLog.ps1')) {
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
    $expectedFeedbackUrl = if ($Values.feedbackUrl) { [string]$Values.feedbackUrl } elseif ($expectedFeedback.Count -eq 1) { [string]$expectedFeedback[0].url } else { '' }
    if ($expectedFeedback.Count -ne 1 -or $actualFeedback.Count -ne 1 -or
        [string]$actualFeedback[0].url -ne $expectedFeedbackUrl -or
        $actualFeedback[0].enabled -eq $false) {
        throw 'Pautan maklum balas dalam Worker tidak sepadan dengan tetapan Setup.'
    }
    $expectedSeries = if ([string]::IsNullOrWhiteSpace([string]$Values.ticketSeries)) { '' } else { Format-TicketSeries (ConvertTo-TicketSeries ([string]$Values.ticketSeries)) }
    if ((Format-TicketSeries @($runtimeConfig.ticketSeries)) -ne $expectedSeries) {
        throw 'Siri nombor tiket dalam Worker tidak sepadan dengan tetapan Setup.'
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
    foreach($n in @('Portal-Key.ps1','RxOTG-Shortcut.ps1','AdditionalPosters.ps1','Tambahan/RxOTG-TaskLog.ps1')){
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
    return [pscustomobject][ordered]@{facilityName='';clinicCode='';qmsHost='';ticketSeries='';feedbackUrl='';workerUrl='';secret='';outputRoot=[Environment]::GetFolderPath('Desktop');mode='new';sourceRuntime='';projectDirectory=''}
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
    $state=[ordered]@{facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost;ticketSeries=$Values.ticketSeries;feedbackUrl=$Values.feedbackUrl;workerUrl=$Values.workerUrl;version='2.0';release='v2.0'}
    Write-SetupJson (Join-Path $ProjectDirectory 'RxOTG-Setup.state.json') $state
}
function Read-UpgradeValues([string]$RuntimeDirectory) {
    $v=New-ValuesObject;$v.mode='upgrade';$v.sourceRuntime=[IO.Path]::GetFullPath($RuntimeDirectory)
    $cfg=Join-Path $RuntimeDirectory 'RxOTG-Uploader.config.json'
    if(Test-Path -LiteralPath $cfg){try{$c=Get-Content -LiteralPath $cfg -Raw -Encoding UTF8|ConvertFrom-Json;$v.workerUrl=[string]$c.uploadUrl;$v.secret=[string]$c.secret}catch{throw 'Konfigurasi lama tidak dapat dibaca. Baiki JSON atau pilih folder operasi yang betul.'}}
    $meta=Join-Path $RuntimeDirectory 'RxOTG-Clinic.json'
    if(-not(Test-Path -LiteralPath $meta)){$meta=Join-Path (Split-Path $RuntimeDirectory) 'RxOTG-Setup.state.json'}
    if(Test-Path -LiteralPath $meta){try{$m=Get-Content -LiteralPath $meta -Raw -Encoding UTF8|ConvertFrom-Json;foreach($n in @('facilityName','clinicCode','qmsHost','ticketSeries','feedbackUrl')){if($m.$n){$v.$n=[string]$m.$n}}}catch{throw 'Metadata lama tidak dapat dibaca. Pilih folder operasi yang lengkap.'}}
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
    $outputCheck=Test-OutputFolder ([string]$Values.outputRoot) -CreateIfMissing;if(-not $outputCheck.Ok){throw $outputCheck.Message}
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
    Write-SetupJson (Join-Path $cf 'RxOTG-Candidate.json') @{build='2.0';sourceFingerprint=(Get-ReleaseFingerprint);workerSha256=(Get-Sha256 (Join-Path $cf 'RxOTG-Worker.txt'));facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost;ticketSeries=$Values.ticketSeries;feedbackUrl=$Values.feedbackUrl}
    Save-State $Values $project
    return $project
}
function Test-PortalOnline([string]$PortalUrl,[string]$FacilityName,[string]$Secret,[string]$TicketSeries='') {
    $r=Test-PortalKey $PortalUrl $Secret
    if(-not $r.ok){return [pscustomobject]@{Ok=$false;Message=$r.message}}
    try{
        $h=Invoke-RestMethod -Uri ([Uri]::new([Uri]$PortalUrl,'/health')) -TimeoutSec 8
        $c=Invoke-RestMethod -Uri ([Uri]::new([Uri]$PortalUrl,'/config.json')) -TimeoutSec 8
        $proto=if($null -ne $h.protocol){[int]$h.protocol}else{1}
        if($proto -lt 2){return [pscustomobject]@{Ok=$false;Message='Deploy kod Worker RxOTG 2.0 pada Worker sedia ada, kemudian semak semula.'}}
        if($h.release -ne 'v2.0'){return [pscustomobject]@{Ok=$false;Message='Portal masih menggunakan kod Worker lama. Salin kod baharu melalui Kod & Key Portal RxOTG, deploy, kemudian semak semula.'}}
        if($c.facilityName -ne $FacilityName -or $c.counterMode -ne 'auto'){return [pscustomobject]@{Ok=$false;Message='Nama farmasi atau konfigurasi portal tidak sepadan.'}}
        if($TicketSeries -and (Format-TicketSeries $c.ticketSeries) -ne $TicketSeries){return [pscustomobject]@{Ok=$false;Message='Siri nombor tiket portal tidak sepadan. Deploy kod Worker yang dijana untuk klinik ini.'}}
        return [pscustomobject]@{Ok=$true;Message='Key diterima. Kod Worker RxOTG 2.0 disahkan.'}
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
    if($candidate.sourceFingerprint -ne (Get-ReleaseFingerprint) -or $candidate.workerSha256 -ne (Get-Sha256 (Join-Path $cf 'RxOTG-Worker.txt')) -or $candidate.facilityName -ne $Values.facilityName -or $candidate.clinicCode -ne $Values.clinicCode -or $candidate.qmsHost -ne $Values.qmsHost -or [string]$candidate.ticketSeries -ne [string]$Values.ticketSeries -or [string]$candidate.feedbackUrl -ne [string]$Values.feedbackUrl){throw 'Fail persediaan berubah. Jana kod dan key portal semula.'}
    $check=Test-PortalOnline $Values.workerUrl $Values.facilityName $Values.secret $Values.ticketSeries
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
        Copy-Item -LiteralPath (Join-Path (Join-Path $PSScriptRoot 'Tambahan') 'RxOTG-TaskLog.ps1') -Destination $stage
        Write-Utf8NoBom (Join-Path $stage 'Cipta Shortcut Desktop.bat') "@echo off`r`npowershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"%~dp0RxOTG-Shortcut.ps1`"`r`nif exist `"%~dp0RxOTG-TaskLog.ps1`" powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File `"%~dp0RxOTG-TaskLog.ps1`" -Folder `"%~dp0.`" -Install`r`npause`r`n"
        Write-SetupJson (Join-Path $stage 'RxOTG-Uploader.config.json') @{uploadUrl=$Values.workerUrl.TrimEnd('/')+'/';secret=$Values.secret;updateIntervalSeconds=3}
        Write-SetupJson (Join-Path $stage 'RxOTG-Clinic.json') @{facilityName=$Values.facilityName;clinicCode=$Values.clinicCode;qmsHost=$Values.qmsHost;ticketSeries=$Values.ticketSeries;feedbackUrl=$Values.feedbackUrl}
        [void](New-QRImages $Values.workerUrl $stage);[void](New-ClinicPoster $Values $stage);New-AdditionalPosters $Values $stage
        foreach($n in @('RxOTG-Panduan-Pemasangan-Setup.pdf','RxOTG-Panduan-Harian-Editor.pdf')){Copy-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot) $n) -Destination $project -Force}
        [void](Test-GeneratedPackage $Values $stage (Join-Path $cf 'RxOTG-Worker.txt'))
        $check=Test-PortalOnline $Values.workerUrl $Values.facilityName $Values.secret $Values.ticketSeries
        if(-not $check.Ok){throw $check.Message}
        if((Get-Sha256 $pendingPath) -ne $pendingHash){throw 'Konfigurasi berubah semasa semakan. Tutup utiliti key dan cuba Semak & siapkan semula.'}
        Save-State $Values $project
        $files=@(Get-ChildItem -LiteralPath $stage -Recurse -File|Where-Object {$_.Name -ne 'RxOTG-Uploader.config.json'}|ForEach-Object{@{path=$_.FullName.Substring($stage.Length+1);sha256=(Get-Sha256 $_.FullName)}})
        $workerText=Get-Content -LiteralPath (Join-Path $BaselineDirectory 'RxOTG-Worker.js') -Raw -Encoding UTF8; $relM=[regex]::Match($workerText,"RXOTG_RELEASE = '([^']+)'"); $revM=[regex]::Match($workerText,"RXOTG_REVISION = '([^']+)'"); $releaseLabel=if($relM.Success -and $revM.Success){$relM.Groups[1].Value+' '+[char]0x00B7+' '+$revM.Groups[1].Value}else{'v2.0'}
        Write-SetupJson (Join-Path $stage 'RxOTG-Release.json') @{build='2.0';release='v2.0';label=$releaseLabel;sourceFingerprint=$candidate.sourceFingerprint;portalVerifiedAt=[DateTime]::UtcNow.ToString('o');workerSha256=$candidate.workerSha256;files=$files}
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
function Test-OutputFolder {
    param([string]$Path, [switch]$CreateIfMissing)
    if ([string]::IsNullOrWhiteSpace($Path)) { return [pscustomobject]@{ Ok = $false; Message = 'Folder output diperlukan.' } }
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
            if (-not $CreateIfMissing) { return [pscustomobject]@{ Ok = $false; Message = 'Folder ini tidak wujud. Pilih folder yang sedia ada.' } }
            [void](New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop)
        }
        $probe = Join-Path $Path ('.rxotg-write-test-' + [guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
    } catch {
        return [pscustomobject]@{ Ok = $false; Message = 'Folder ini tidak boleh ditulis oleh akaun anda. Pilih folder lain, contohnya Desktop.' }
    }
    return [pscustomobject]@{ Ok = $true; Message = '' }
}

function Get-SyncFolderWarning {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $full = $Path
    try { $full = [IO.Path]::GetFullPath($Path) } catch {}
    $hit = $false
    $withSlash = (($full -replace '/', '\').TrimEnd('\') + '\')
    foreach ($name in @('OneDrive', 'OneDriveConsumer', 'OneDriveCommercial')) {
        $root = [Environment]::GetEnvironmentVariable($name)
        if ($root -and $withSlash.StartsWith((($root -replace '/', '\').TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
    }
    if (-not $hit -and $full -match '(?i)[\\/](OneDrive(?: - [^\\/]+)?|Google ?Drive|My Drive|Dropbox|iCloud ?Drive|MEGAsync)([\\/]|$)') { $hit = $true }
    if ($hit) { return 'Folder ini disegerakkan ke awan (OneDrive, Google Drive atau serupa), jadi UPDATE_KEY akan turut disalin ke awan. Pilih folder lain jika boleh.' }
    return ''
}

function Get-TicketSeriesPreview {
    param([string]$Text)
    $series = ConvertTo-TicketSeries $Text
    $parts = @($series | ForEach-Object { '{0} hingga {1}' -f $_.min, $_.max })
    return ('Diterima: ' + ($parts -join ', ') + '. Contoh tiket sah: ' + $series[0].min + '.')
}

function Get-FieldError {
    param([string]$Name, [string]$Value)
    $v = ([string]$Value).Trim()
    switch ($Name) {
        'facilityName' {
            $n = ConvertTo-PlainFacilityName $v
            if ([string]::IsNullOrWhiteSpace($n)) { return 'Nama farmasi diperlukan.' }
            if ($n.Length -gt 80) { return 'Nama farmasi terlalu panjang (maksimum 80 aksara).' }
            return ''
        }
        'clinicCode' {
            if ($v -notmatch '^[A-Za-z0-9-]{2,20}$') { return 'Gunakan 2 hingga 20 huruf, nombor atau sempang, tanpa ruang.' }
            return ''
        }
        'qmsHost' {
            if ($v -notmatch '^[A-Za-z0-9.-]+$') { return 'Masukkan IP atau nama hos sahaja, tanpa http:// dan tanpa /. Contoh: 10.138.2.77' }
            return ''
        }
        'ticketSeries' {
            try { [void](ConvertTo-TicketSeries $v) } catch { return $_.Exception.Message }
            return ''
        }
        'feedbackUrl' {
            try { [void](Test-FeedbackUrl $v) } catch { return $_.Exception.Message }
            return ''
        }
        'outputRoot' {
            $r = Test-OutputFolder $v
            if (-not $r.Ok) { return $r.Message }
            return ''
        }
        'workerUrl' {
            $u = $null
            if (-not [Uri]::TryCreate($v, [UriKind]::Absolute, [ref]$u) -or $u.Scheme -ne 'https' -or $u.AbsolutePath -ne '/' -or $u.Query -or $u.Fragment -or $u.UserInfo) {
                return 'Masukkan alamat portal penuh yang bermula https:// tanpa path. Contoh: https://rxotg.nama.workers.dev/'
            }
            return ''
        }
    }
    return ''
}

function Write-SetupSummary {
    param($Values, [string]$Runtime)
    $path = Join-Path (Split-Path $Runtime) 'RxOTG-Ringkasan-Setup.txt'
    $lines = @(
        'RxOTG 2.0 - Ringkasan persediaan', '',
        ('Farmasi       : ' + $Values.facilityName),
        ('Kod klinik    : ' + $Values.clinicCode),
        ('Alamat portal : ' + $Values.workerUrl),
        ('Folder RxOTG  : ' + $Runtime),
        ('Tarikh        : ' + (Get-Date -Format 'yyyy-MM-dd HH:mm')), '',
        'UPDATE_KEY tidak dicatat di sini. Simpan key mengikut prosedur klinik.',
        'Jangan muat naik atau salin folder RxOTG ke Google Drive atau OneDrive.'
    )
    [IO.File]::WriteAllText($path, ($lines -join "`r`n"), [Text.UTF8Encoding]::new($true))
    return $path
}

function Show-SetupGui {
    param([scriptblock]$Driver, [double]$DpiScale = 0, [int[]]$WorkArea)
    # Screen scaling. DPI awareness is requested BEFORE System.Windows.Forms is loaded: .NET reads the screen DPI once, when it starts up,
    # so asking afterwards (as 2.0 first did) left AutoScaleMode at 96 DPI and the layout unscaled while the fonts grew with the screen
    # (labels clipped, boxes on top of labels at 125% and above). The scale factor is read straight from Windows and the whole layout,
    # designed at 96 DPI, is multiplied by it once everything is built. Failures are harmless: the factor stays 1.0.
    $sf = 1.0
    try {
        if (-not ('RxOtgDpi' -as [type])) { Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class RxOtgDpi { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hWnd); [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hWnd, IntPtr hDC); [DllImport("gdi32.dll")] public static extern int GetDeviceCaps(IntPtr hdc, int index); }' }
        [void][RxOtgDpi]::SetProcessDPIAware()
        $screenDc = [RxOtgDpi]::GetDC([IntPtr]::Zero)
        if ($screenDc -ne [IntPtr]::Zero) {
            $screenDpi = [RxOtgDpi]::GetDeviceCaps($screenDc, 88)
            [void][RxOtgDpi]::ReleaseDC([IntPtr]::Zero, $screenDc)
            if ($screenDpi -ge 96) { $sf = $screenDpi / 96.0 }
        }
    } catch {}
    if ($DpiScale -ge 1) { $sf = $DpiScale }
    $sf = [math]::Min(3.0, [math]::Max(1.0, [double]$sf))
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
    try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch {}

    $tick = [string][char]0x2713; $cross = [string][char]0x2715
    $navy = [Drawing.Color]::FromArgb(24, 51, 75); $teal = [Drawing.Color]::FromArgb(14, 124, 134)
    $ink = [Drawing.Color]::FromArgb(30, 41, 59); $grey = [Drawing.Color]::FromArgb(100, 112, 126)
    $green = [Drawing.Color]::FromArgb(22, 120, 60); $red = [Drawing.Color]::FromArgb(190, 30, 45)
    $amber = [Drawing.Color]::FromArgb(150, 80, 0); $paper = [Drawing.Color]::FromArgb(244, 246, 248)
    $lineColor = [Drawing.Color]::FromArgb(205, 212, 220); $white = [Drawing.Color]::White
    $errFill = [Drawing.Color]::FromArgb(255, 240, 240); $lockFill = [Drawing.Color]::FromArgb(236, 239, 243)
    $fontBase = New-Object Drawing.Font('Segoe UI', 10)
    $fontSmall = New-Object Drawing.Font('Segoe UI', 9)
    $fontBold = New-Object Drawing.Font('Segoe UI Semibold', 10)
    $fontTitle = New-Object Drawing.Font('Segoe UI Semibold', 15)

    $form = New-Object Windows.Forms.Form
    $form.Text = 'RxOTG 2.0 - Persediaan'
    $form.AutoScaleMode = 'None'   # scaled once, by hand, below
    $form.ClientSize = New-Object Drawing.Size([int][math]::Round(764 * $sf), [int][math]::Round(610 * $sf))
    $form.StartPosition = 'CenterScreen'
    $form.Font = $fontBase
    $form.BackColor = $paper
    $form.MaximizeBox = $false
    $form.FormBorderStyle = 'FixedDialog'

    # ----- header -----
    $header = New-Object Windows.Forms.Panel; $header.SetBounds(0, 0, 764, 72); $header.BackColor = $navy
    $form.Controls.Add($header)
    $logoPath = Join-Path $PSScriptRoot 'Assets\RxOTG-Logo.png'
    if (Test-Path -LiteralPath $logoPath) {
        $logo = New-Object Windows.Forms.PictureBox; $logo.SetBounds(24, 8, 54, 54); $logo.SizeMode = 'Zoom'
        $logo.ImageLocation = $logoPath; $header.Controls.Add($logo)
    }
    $title = New-Object Windows.Forms.Label; $title.UseMnemonic = $false; $title.Text = 'RxOTG 2.0 - Persediaan'
    $title.Font = $fontTitle; $title.ForeColor = $white; $title.BackColor = [Drawing.Color]::Transparent
    $title.AutoSize = $true; $title.Location = New-Object Drawing.Point(96, 8); $header.Controls.Add($title)
    $subtitle = New-Object Windows.Forms.Label; $subtitle.UseMnemonic = $false
    $subtitle.Text = 'Sediakan portal dan folder operasi untuk klinik anda dalam 4 langkah.'
    $subtitle.ForeColor = [Drawing.Color]::FromArgb(210, 218, 226); $subtitle.BackColor = [Drawing.Color]::Transparent
    $subtitle.AutoSize = $true; $subtitle.Location = New-Object Drawing.Point(98, 42); $header.Controls.Add($subtitle)

    # ----- stepper -----
    $stepPanel = New-Object Windows.Forms.Panel; $stepPanel.SetBounds(0, 72, 764, 52); $stepPanel.BackColor = $white
    $form.Controls.Add($stepPanel)
    $stepNames = @('Maklumat farmasi', 'Portal Cloudflare', 'Semak portal', 'Siap')
    $stepLabels = @()
    for ($i = 0; $i -lt 4; $i++) {
        $l = New-Object Windows.Forms.Label; $l.AutoSize = $false; $l.SetBounds($i * 191, 0, 191, 49); $l.UseMnemonic = $false
        $l.TextAlign = 'MiddleCenter'; $l.Name = 'step' + ($i + 1); $stepPanel.Controls.Add($l); $stepLabels += $l
    }
    $stepBar = New-Object Windows.Forms.Panel; $stepBar.SetBounds(0, 49, 191, 3); $stepBar.BackColor = $teal
    $stepPanel.Controls.Add($stepBar)
    $stepLine = New-Object Windows.Forms.Panel; $stepLine.SetBounds(0, 124, 764, 1); $stepLine.BackColor = $lineColor
    $form.Controls.Add($stepLine)

    # ----- pages -----
    $pages = @()
    for ($i = 0; $i -lt 4; $i++) {
        $p = New-Object Windows.Forms.Panel; $p.SetBounds(0, 125, 764, 421); $p.BackColor = $white
        $p.Name = 'page' + ($i + 1); $p.Visible = ($i -eq 0); $form.Controls.Add($p); $pages += $p
    }
    $newLabel = {
        param($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h, $font, $color)
        $l = New-Object Windows.Forms.Label; $l.AutoSize = $false; $l.UseMnemonic = $false; $l.Text = $text; $l.SetBounds($x, $y, $w, $h)
        $l.Font = $font; $l.ForeColor = $color; $l.BackColor = [Drawing.Color]::Transparent; $parent.Controls.Add($l); return $l
    }
    $newButton = {
        param($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [string]$name)
        $b = New-Object Windows.Forms.Button; $b.UseMnemonic = $false; $b.Text = $text; $b.Name = $name; $b.SetBounds($x, $y, $w, $h)
        $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 1; $b.FlatAppearance.BorderColor = $lineColor
        $b.BackColor = $white; $b.ForeColor = $ink; $b.UseVisualStyleBackColor = $false; $parent.Controls.Add($b); return $b
    }
    $setPrimary = {
        param($b, [bool]$on)
        $b.Enabled = $on
        if ($on) { $b.BackColor = $teal; $b.ForeColor = $white; $b.FlatAppearance.BorderColor = $teal }
        else { $b.BackColor = $lineColor; $b.ForeColor = $grey; $b.FlatAppearance.BorderColor = $lineColor }
    }

    # ----- footer -----
    $footer = New-Object Windows.Forms.Panel; $footer.SetBounds(0, 546, 764, 64); $footer.BackColor = $paper; $form.Controls.Add($footer)
    $busyBar = New-Object Windows.Forms.ProgressBar; $busyBar.SetBounds(0, 0, 764, 4); $busyBar.Style = 'Marquee'
    $busyBar.MarqueeAnimationSpeed = 30; $busyBar.Visible = $false; $busyBar.Name = 'busyBar'; $footer.Controls.Add($busyBar)
    $pageMsg = & $newLabel $footer '' 24 4 440 36 $fontSmall $grey; $pageMsg.Name = 'pageMessage'
    $guide = New-Object Windows.Forms.LinkLabel; $guide.Text = 'Buka panduan PDF'; $guide.SetBounds(24, 42, 150, 20); $guide.Name = 'guideLink'
    $guide.Font = $fontSmall; $guide.AutoSize = $false; $guide.LinkColor = $teal; $guide.ActiveLinkColor = $navy; $guide.VisitedLinkColor = $teal; $guide.LinkBehavior = 'HoverUnderline'; $footer.Controls.Add($guide)
    $restart = New-Object Windows.Forms.LinkLabel; $restart.Text = 'Mula semula'; $restart.SetBounds(184, 42, 150, 20); $restart.Name = 'restartLink'
    $restart.Font = $fontSmall; $restart.AutoSize = $false; $restart.LinkColor = $teal; $restart.ActiveLinkColor = $navy; $restart.VisitedLinkColor = $teal; $restart.LinkBehavior = 'HoverUnderline'; $restart.Visible = $false; $footer.Controls.Add($restart)
    $btnBack = & $newButton $footer 'Kembali' 470 14 120 36 'btnBack'
    $btnNext = & $newButton $footer 'Seterusnya' 600 14 140 36 'btnNext'
    $btnNext.Font = $fontBold

    # ----- page 1: pharmacy details -----
    # Layout is computed from one set of metrics (no hand-typed per-field offsets), so every row has the same rhythm:
    # label 20 | 4 | box 28 | 4 | hint 18, with a 32 px gap between rows. Clinic code and QMS address share one row.
    $p1 = $pages[0]
    $boxes = @{}; $hints = @{}; $labels = @{}; $script:Touched = @{}
    $m = @{ x = 36; w = 692; label = 20; box = 28; hint = 18; g1 = 4; g2 = 4; row = 106 }
    $fieldDefs = @(
        @{ n = 'facilityName'; l = 'Nama farmasi'; h = 'Seperti pada papan tanda klinik.'; x = 36; y = 22; w = 692 },
        @{ n = 'clinicCode'; l = 'Kod ringkas klinik'; h = 'Huruf atau nombor, contoh KKS.'; x = 36; y = 128; w = 300 },
        @{ n = 'qmsHost'; l = 'Alamat QMS'; h = 'IP atau nama hos, tanpa http://'; x = 372; y = 128; w = 356 },
        @{ n = 'outputRoot'; l = 'Folder untuk fail RxOTG'; h = 'Jangan muat naik folder ini ke Google Drive atau OneDrive. Ia mengandungi UPDATE_KEY.'; x = 36; y = 266; w = 590 }
    )
    $defaultHints = @{}
    foreach ($d in $fieldDefs) {
        $defaultHints[$d.n] = $d.h
        $lab = & $newLabel $p1 $d.l $d.x $d.y $d.w $m.label $fontBold $ink; $lab.Name = 'label_' + $d.n; $labels[$d.n] = $lab
        $box = New-Object Windows.Forms.TextBox; $box.SetBounds($d.x, $d.y + $m.label + $m.g1, $d.w, $m.box); $box.Name = $d.n; $box.Tag = $d.n
        $box.AccessibleName = $d.l; $p1.Controls.Add($box); $boxes[$d.n] = $box
        $hh = $m.hint; $hw = $d.w; if ($d.n -eq 'outputRoot') { $hh = 38; $hw = $m.w } elseif ($d.n -ne 'facilityName') { $hh = 34 }
        $hint = & $newLabel $p1 $d.h $d.x ($d.y + $m.label + $m.g1 + $m.box + $m.g2) $hw $hh $fontSmall $grey; $hint.Name = 'hint_' + $d.n; $hints[$d.n] = $hint
    }
    $boxes['facilityName'].MaxLength = 80
    $boxes['outputRoot'].Text = [Environment]::GetFolderPath('Desktop')
    Set-SetupPlaceholder $boxes['facilityName'] 'Contoh: Farmasi KK Sungkai'
    Set-SetupPlaceholder $boxes['clinicCode'] 'Contoh: KKS'
    Set-SetupPlaceholder $boxes['qmsHost'] 'Contoh: 10.138.2.77'
    $div = New-Object Windows.Forms.Panel; $div.SetBounds(36, 246, 692, 1); $div.BackColor = $lineColor; $div.Name = 'divider1'; $p1.Controls.Add($div)
    $browse = & $newButton $p1 'Pilih...' 638 290 90 30 'btnBrowse'
    $browse.Add_Click({
        $dialog = New-Object Windows.Forms.FolderBrowserDialog
        if ($dialog.ShowDialog() -eq 'OK') { $boxes['outputRoot'].Text = $dialog.SelectedPath; $script:Touched['outputRoot'] = $true }
    })
    $note = New-Object Windows.Forms.Panel; $note.SetBounds(36, 364, 692, 52); $note.BackColor = $paper; $note.Name = 'step1Note'; $p1.Controls.Add($note)
    $noteText = & $newLabel $note 'Seterusnya: Setup menjana kod Worker dan key portal. Anda akan menyalinnya ke Cloudflare pada langkah 2.' 14 8 664 36 $fontSmall $grey; $noteText.Name = 'step1NoteText'

    $fieldErr = { param([string]$n) return (Get-FieldError $n $boxes[$n].Text.Trim()) }
    $refreshField = {
        param([string]$n)
        $box = $boxes[$n]; $hint = $hints[$n]; $text = $box.Text.Trim()
        $err = & $fieldErr $n
        $box.BackColor = $white
        if ($box.ReadOnly) { $box.BackColor = $lockFill }
        if ($err -and $script:Touched[$n]) {
            $hint.Text = $cross + ' ' + $err; $hint.ForeColor = $red; $box.BackColor = $errFill; return
        }
        if ($err) { $hint.Text = $defaultHints[$n]; $hint.ForeColor = $grey; return }
        if ($n -eq 'outputRoot') {
            $warn = Get-SyncFolderWarning $text
            if ($warn) { $hint.Text = '! ' + $warn; $hint.ForeColor = $amber }
            else { $hint.Text = $tick + ' Folder boleh digunakan. Jangan muat naik ke Google Drive atau OneDrive (mengandungi UPDATE_KEY).'; $hint.ForeColor = $grey }
            return
        }
        if ($text) { $hint.Text = $tick + ' ' + $defaultHints[$n]; $hint.ForeColor = $green }
        else { $hint.Text = $defaultHints[$n]; $hint.ForeColor = $grey }
    }
    foreach ($d in $fieldDefs) {
        $boxes[$d.n].Add_TextChanged({ param($s, $e) & $refreshField ([string]$s.Tag) })
        $boxes[$d.n].Add_Leave({ param($s, $e) $script:Touched[[string]$s.Tag] = $true; & $refreshField ([string]$s.Tag) })
    }

    # ----- page 2: Cloudflare -----
    $p2 = $pages[1]
    [void](& $newLabel $p2 'Portal Cloudflare' 28 14 700 30 $fontTitle $navy)
    [void](& $newLabel $p2 'Langkah ini dibuat di laman Cloudflare. Ikut panduan PDF, kemudian tanda setiap langkah yang sudah siap.' 28 50 708 36 $fontSmall $grey)
    $checks = @()
    $checkDefs = @(
        @{ t = '1. Buka Kod & Key Portal, kemudian salin Kod Worker dan UPDATE_KEY.'; y = 88; b = 'Buka Kod & Key Portal'; bn = 'btnUtility' },
        @{ t = '2. Tampal kod di Worker Cloudflare, simpan UPDATE_KEY dan sediakan pangkalan data (DB).'; y = 138; b = 'Buka panduan PDF'; bn = 'btnGuide2' },
        @{ t = '3. Deploy Worker dan salin alamat portal yang berakhir .workers.dev.'; y = 188; b = ''; bn = '' }
    )
    foreach ($c in $checkDefs) {
        $cb = New-Object Windows.Forms.CheckBox; $cb.UseMnemonic = $false; $cb.Text = $c.t; $cb.SetBounds(28, $c.y, 470, 42)
        $cb.Name = 'check' + $c.t.Substring(0, 1); $cb.Font = $fontBase; $p2.Controls.Add($cb); $checks += $cb
        if ($c.b) { $ab = & $newButton $p2 $c.b 520 ($c.y + 2) 216 34 $c.bn }
    }
    $utility = $p2.Controls['btnUtility']; $guide2 = $p2.Controls['btnGuide2']
    [void](& $newLabel $p2 'Alamat portal RxOTG (HTTPS)' 28 252 500 20 $fontBold $ink)
    $workerBox = New-Object Windows.Forms.TextBox; $workerBox.SetBounds(28, 272, 708, 26); $workerBox.Name = 'workerUrl'; $workerBox.Tag = 'workerUrl'
    $workerBox.AccessibleName = 'Alamat portal RxOTG'; $p2.Controls.Add($workerBox); $boxes['workerUrl'] = $workerBox
    Set-SetupPlaceholder $workerBox 'Contoh: https://nama-portal.workers.dev/'
    $workerHint = & $newLabel $p2 '' 28 300 708 36 $fontSmall $grey; $workerHint.Name = 'hint_workerUrl'
    $gateHint = & $newLabel $p2 'Tanda ketiga-tiga langkah dan isi alamat portal untuk meneruskan.' 28 346 708 22 $fontSmall $grey; $gateHint.Name = 'gateHint'

    # ----- page 3: portal check -----
    $p3 = $pages[2]
    [void](& $newLabel $p3 'Semak portal' 28 14 700 30 $fontTitle $navy)
    [void](& $newLabel $p3 'RxOTG menyemak bahawa portal boleh dicapai, UPDATE_KEY diterima dan kod Worker 2.0 sepadan dengan maklumat farmasi anda.' 28 50 708 40 $fontSmall $grey)
    $verifyPortal = & $newButton $p3 'Semak semula' 28 104 200 38 'btnVerify'
    $resultLabel = & $newLabel $p3 '' 28 160 708 150 $fontBase $grey; $resultLabel.Name = 'result'

    # ----- page 4: finish -----
    $p4 = $pages[3]
    $finishTitle = & $newLabel $p4 'Langkah terakhir' 28 14 700 30 $fontTitle $navy; $finishTitle.Name = 'finishTitle'
    $finishText = & $newLabel $p4 'Semak ringkasan, kemudian klik Jana folder RxOTG.' 28 50 708 40 $fontSmall $grey; $finishText.Name = 'finishText'
    $summaryLabel = & $newLabel $p4 '' 28 96 708 130 $fontBase $ink; $summaryLabel.Name = 'summary'
    $openFolder = & $newButton $p4 'Buka folder RxOTG' 28 236 220 38 'btnOpenFolder'
    $makeShortcut = & $newButton $p4 'Cipta pintasan desktop' 260 236 220 38 'btnShortcut'
    $openSummary = & $newButton $p4 'Buka ringkasan (untuk cetak)' 492 236 244 38 'btnSummary'
    $finishNote = & $newLabel $p4 '' 28 290 708 60 $fontSmall $amber; $finishNote.Name = 'finishNote'
    foreach ($c in @($openFolder, $makeShortcut, $openSummary)) { $c.Visible = $false }

    # ----- state and helpers -----
    $script:v = New-ValuesObject
    $script:Page = 0; $script:Generated = $false; $script:Finished = $false; $script:Busy = $false
    $script:LastCloudflareFolder = ''; $script:LastRuntimeFolder = ''; $script:VerifiedCandidate = ''; $script:SummaryPath = ''
    $fieldNames = @('facilityName', 'clinicCode', 'qmsHost', 'outputRoot', 'workerUrl')
    $getValues = {
        foreach ($n in $fieldNames) { $script:v.$n = $boxes[$n].Text.Trim() }
        return $script:v
    }
    $refreshCandidate = {
        $v = & $getValues
        $pending = Join-Path (Get-ProjectDirectory $v) 'RxOTG/RxOTG-Portal.pending.json'
        if (-not (Test-Path -LiteralPath $pending)) { throw 'Kod dan key portal belum dijana. Kembali ke Langkah 1.' }
        $c = Read-PortalConfiguration $pending
        $v.secret = [string]$c.secret
        return $v
    }
    $setMessage = {
        param([string]$text, $color)
        $pageMsg.Text = $text; $pageMsg.ForeColor = $color
    }
    $refreshStepper = {
        for ($i = 0; $i -lt 4; $i++) {
            $l = $stepLabels[$i]
            if ($i -lt $script:Page -or ($script:Finished -and $i -eq 3)) { $l.Text = $tick + ' ' + $stepNames[$i]; $l.ForeColor = $green; $l.Font = $fontBase }
            elseif ($i -eq $script:Page) { $l.Text = ('{0}. {1}' -f ($i + 1), $stepNames[$i]); $l.ForeColor = $teal; $l.Font = $fontBold }
            else { $l.Text = ('{0}. {1}' -f ($i + 1), $stepNames[$i]); $l.ForeColor = $grey; $l.Font = $fontBase }
        }
        $stepBar.Left = $script:Page * $stepBar.Width
    }
    $updateNav = {
        if ($script:Busy) { return }
        $btnBack.Enabled = ($script:Page -gt 0 -and -not $script:Finished)
        $restart.Visible = ($script:Generated -and -not $script:Finished)
        switch ($script:Page) {
            0 {
                $btnNext.Text = 'Seterusnya'; & $setPrimary $btnNext $true
                if ($script:Generated) { & $setMessage 'Medan dikunci kerana kod dan key portal sudah dijana.' $grey }
                else { & $setMessage '' $grey }
            }
            1 {
                $btnNext.Text = 'Seterusnya'
                $allChecked = $true; foreach ($cb in $checks) { if (-not $cb.Checked) { $allChecked = $false } }
                $urlErr = Get-FieldError 'workerUrl' $workerBox.Text
                if ($workerBox.Text.Trim() -and $urlErr) { $workerHint.Text = $cross + ' ' + $urlErr; $workerHint.ForeColor = $red; $workerBox.BackColor = $errFill }
                elseif ($workerBox.Text.Trim()) { $workerHint.Text = $tick + ' Alamat portal sah.'; $workerHint.ForeColor = $green; $workerBox.BackColor = $white }
                else { $workerHint.Text = ''; $workerBox.BackColor = $white }
                $ready = ($allChecked -and $workerBox.Text.Trim() -and -not $urlErr)
                & $setPrimary $btnNext ([bool]$ready)
                if ($ready) { $gateHint.Text = 'Sedia. Klik Seterusnya untuk menyemak portal.'; $gateHint.ForeColor = $green }
                else { $gateHint.Text = 'Tanda ketiga-tiga langkah dan isi alamat portal untuk meneruskan.'; $gateHint.ForeColor = $grey }
                & $setMessage '' $grey
            }
            2 {
                $btnNext.Text = 'Seterusnya'; & $setPrimary $btnNext ([bool]$script:VerifiedCandidate)
            }
            3 {
                if ($script:Finished) { $btnNext.Text = 'Tutup'; & $setPrimary $btnNext $true }
                else { $btnNext.Text = 'Jana folder RxOTG'; & $setPrimary $btnNext $true }
            }
        }
    }
    $setBusy = {
        param([bool]$on, [string]$text)
        $script:Busy = $on
        $busyBar.Visible = $on; $form.UseWaitCursor = $on
        if ($on) {
            $btnNext.Enabled = $false; $btnBack.Enabled = $false; $verifyPortal.Enabled = $false
            $btnNext.Text = 'Sila tunggu...'; & $setMessage $text $grey
        } else { $verifyPortal.Enabled = $true; & $updateNav }
        [Windows.Forms.Application]::DoEvents()
    }
    $go = {
        param([int]$n)
        $script:Page = $n
        for ($i = 0; $i -lt 4; $i++) { $pages[$i].Visible = ($i -eq $n) }
        & $refreshStepper; & $updateNav
        if ($n -eq 2 -and -not $script:VerifiedCandidate) { & $runCheck }
    }
    $lockFields = {
        param([bool]$lock)
        foreach ($d in $fieldDefs) { $boxes[$d.n].ReadOnly = $lock; & $refreshField $d.n }
        $browse.Enabled = (-not $lock)
    }
    $runCheck = {
        try {
            & $setBusy $true 'Menyemak portal...'
            $resultLabel.ForeColor = $grey; $resultLabel.Text = 'Menyemak portal...'
            $v = & $refreshCandidate; Set-CandidatePortalUrl $v
            $check = Test-PortalOnline $v.workerUrl $v.facilityName $v.secret $v.ticketSeries
            if (-not $check.Ok) { throw $check.Message }
            $script:VerifiedCandidate = Get-Sha256 (Join-Path $v.projectDirectory 'RxOTG/RxOTG-Portal.pending.json')
            $resultLabel.ForeColor = $green
            $resultLabel.Text = $tick + ' Portal disahkan.' + "`r`n`r`n" + $check.Message + "`r`n`r`nKlik Seterusnya untuk menyediakan folder RxOTG."
        } catch {
            $script:VerifiedCandidate = ''
            $resultLabel.ForeColor = $red
            $resultLabel.Text = $cross + ' ' + $_.Exception.Message + "`r`n`r`nBetulkan di Cloudflare mengikut panduan PDF, kemudian klik Semak semula."
        } finally { & $setBusy $false '' }
    }
    $showSummary = {
        $v = & $getValues
        $summaryLabel.Text = ("Farmasi`t`t: {0}`r`nKod klinik`t: {1}`r`nAlamat QMS`t: {2}`r`nAlamat portal`t: {3}`r`nFolder output`t: {4}" -f $v.facilityName, $v.clinicCode, $v.qmsHost, $v.workerUrl, $v.outputRoot)
    }

    # ----- navigation actions -----
    $nextAction = {
        if ($script:Busy) { return }
        switch ($script:Page) {
            0 {
                if ($script:Generated) { & $go 1; return }
                $firstBad = $null
                foreach ($d in $fieldDefs) {
                    $script:Touched[$d.n] = $true; & $refreshField $d.n
                    if (-not $firstBad -and (& $fieldErr $d.n)) { $firstBad = $d.n }
                }
                if ($firstBad) { $boxes[$firstBad].Focus(); & $setMessage ($cross + ' Betulkan ruangan yang ditanda sebelum meneruskan.') $red; return }
                try {
                    & $setBusy $true 'Menjana kod dan key portal...'
                    $v = & $getValues
                    $project = New-CloudflarePackage $v
                    $script:LastCloudflareFolder = Join-Path $project 'Cloudflare'; $script:Generated = $true
                    & $lockFields $true
                    $script:Busy = $false; $busyBar.Visible = $false; $form.UseWaitCursor = $false
                    & $go 1
                } catch {
                    & $setBusy $false ''; & $setMessage ($cross + ' ' + $_.Exception.Message) $red
                } finally { if ($script:Busy) { & $setBusy $false '' } }
            }
            1 { & $go 2 }
            2 { & $go 3; & $showSummary }
            3 {
                if ($script:Finished) { $form.Close(); return }
                try {
                    & $setBusy $true 'Menjana folder RxOTG...'
                    $v = & $refreshCandidate
                    if ($script:VerifiedCandidate -ne (Get-Sha256 (Join-Path $v.projectDirectory 'RxOTG/RxOTG-Portal.pending.json'))) { throw 'Konfigurasi berubah. Kembali dan semak portal semula.' }
                    $runtime = New-FinalPackage $v
                    $script:LastRuntimeFolder = $runtime; $script:Finished = $true
                    try { $script:SummaryPath = Write-SetupSummary $v $runtime } catch { $script:SummaryPath = '' }
                    $finishTitle.Text = $tick + ' Folder RxOTG siap'; $finishTitle.ForeColor = $green
                    $finishText.Text = 'Folder disimpan di: ' + $runtime
                    $finishNote.Text = "Seterusnya: letakkan folder di lokasi akhir, kemudian klik Cipta pintasan desktop (juga memasang log tugasan).`r`nJangan muat naik atau salin folder ini ke Google Drive atau OneDrive kerana ia mengandungi UPDATE_KEY."
                    foreach ($c in @($openFolder, $makeShortcut)) { $c.Visible = $true }
                    $openSummary.Visible = [bool]$script:SummaryPath
                    & $refreshStepper
                } catch { & $setBusy $false ''; & $setMessage ($cross + ' ' + $_.Exception.Message) $red; return }
                & $setBusy $false ''
            }
        }
    }
    $btnNext.Add_Click($nextAction)
    $btnBack.Add_Click({ if (-not $script:Busy -and $script:Page -gt 0) { & $go ($script:Page - 1) } })
    $verifyPortal.Add_Click({ if (-not $script:Busy) { & $runCheck } })
    $workerBox.Add_TextChanged({
        if ($script:VerifiedCandidate) { $script:VerifiedCandidate = '' }
        & $updateNav
    })
    foreach ($cb in $checks) { $cb.Add_CheckedChanged({ & $updateNav }) }
    $utility.Add_Click({
        try {
            Show-PortalKeyGui -ConfigurationPath (Join-Path (Split-Path $script:LastCloudflareFolder) 'RxOTG/RxOTG-Portal.pending.json') -Owner $form
            $script:VerifiedCandidate = ''; & $updateNav
        } catch { & $setMessage ($cross + ' ' + $_.Exception.Message) $red }
    })
    $guideAction = { Start-Process (Join-Path (Split-Path $PSScriptRoot) 'RxOTG-Panduan-Pemasangan-Setup.pdf') }
    $guide.Add_LinkClicked($guideAction); $guide2.Add_Click($guideAction)
    $openFolder.Add_Click({ Start-Process explorer.exe -ArgumentList ('"' + $script:LastRuntimeFolder + '"') })
    $makeShortcut.Add_Click({
        try { Start-Process -FilePath (Join-Path $script:LastRuntimeFolder 'Cipta Shortcut Desktop.bat') -WorkingDirectory $script:LastRuntimeFolder }
        catch { & $setMessage ($cross + ' Pintasan tidak dapat dicipta: ' + $_.Exception.Message) $red }
    })
    $openSummary.Add_Click({ if ($script:SummaryPath) { Start-Process notepad.exe -ArgumentList ('"' + $script:SummaryPath + '"') } })
    $restart.Add_Click({
        $answer = [Windows.Forms.MessageBox]::Show("Kod dan key portal baharu akan dijana. Anda mesti menyalin semula kod dan key ke Cloudflare.`r`n`r`nTeruskan?", 'Mula semula', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        $script:v = New-ValuesObject; $script:Generated = $false; $script:VerifiedCandidate = ''; $script:LastCloudflareFolder = ''
        foreach ($cb in $checks) { $cb.Checked = $false }
        $workerBox.Text = ''; $resultLabel.Text = ''
        & $lockFields $false; & $go 0
    })

    & $refreshField 'outputRoot'; & $refreshStepper; & $updateNav
    if ($sf -gt 1.0001) {
        $scaleTree = {
            param($parent)
            foreach ($k in @($parent.Controls)) {
                $kl = [int][math]::Round($k.Left * $sf); $kt = [int][math]::Round($k.Top * $sf)
                if ($k.AutoSize) { $k.Left = $kl; $k.Top = $kt }
                else { $k.SetBounds($kl, $kt, ([int][math]::Round(($k.Left + $k.Width) * $sf) - $kl), ([int][math]::Round(($k.Top + $k.Height) * $sf) - $kt)) }   # neighbours keep sharing an edge
                & $scaleTree $k
            }
        }
        & $scaleTree $form
    }
    # ----- fit the window to the screen (small laptops, high scaling): never taller or wider than the usable screen -----
    # The window keeps the designed size when it fits. When it does not (for example 1366x768 at 125%, or 1920x1080 at 200%) the window is
    # reduced to the screen, the header, stepper and footer (Kembali / Seterusnya) stay in view, and only the page area scrolls.
    $designW = [int][math]::Round(764 * $sf); $designH = [int][math]::Round(610 * $sf)
    $availW = $designW; $availH = $designH
    $wa = $null
    if ($WorkArea -and $WorkArea.Count -ge 2) { $wa = @([int]$WorkArea[0], [int]$WorkArea[1]) }
    else { try { $r = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $wa = @([int]$r.Width, [int]$r.Height) } catch {} }
    if ($wa -and $wa[0] -gt 0 -and $wa[1] -gt 0) {
        $availW = [math]::Min($designW, [int]($wa[0] - [math]::Round(16 * $sf)))
        $availH = [math]::Min($designH, [int]($wa[1] - [math]::Round(48 * $sf)))
        $availW = [math]::Max($availW, [int][math]::Round(640 * $sf))
        $availH = [math]::Max($availH, [int][math]::Round(330 * $sf))
    }
    if ($availW -lt $designW -or $availH -lt $designH) {
        $form.ClientSize = New-Object Drawing.Size($availW, $availH)
        foreach ($wide in @($header, $stepPanel, $stepLine, $footer, $busyBar)) { $wide.Width = $availW }
        $cellW = [int][math]::Floor($availW / 4)
        for ($i = 0; $i -lt 4; $i++) { $stepLabels[$i].SetBounds($i * $cellW, $stepLabels[$i].Top, $cellW, $stepLabels[$i].Height) }
        $stepBar.Width = $cellW
        $viewH = $availH - $footer.Height - $pages[0].Top
        foreach ($pg in $pages) { $pg.Width = $availW; $pg.Height = $viewH; $pg.AutoScroll = $true; $pg.AutoScrollMinSize = New-Object Drawing.Size([int][math]::Round(740 * $sf), [int][math]::Round(421 * $sf)) }
        $footer.Top = $availH - $footer.Height
        $btnNext.Left = $availW - [int][math]::Round(24 * $sf) - $btnNext.Width
        $btnBack.Left = $btnNext.Left - [int][math]::Round(10 * $sf) - $btnBack.Width
        $pageMsg.Width = [math]::Max([int][math]::Round(120 * $sf), $btnBack.Left - $pageMsg.Left - [int][math]::Round(12 * $sf))
    }
    $form.AcceptButton = $btnNext
    try {
        if ($Driver) { $form.Add_Shown({ & $Driver $form }) }
        [void]$form.ShowDialog()
    } finally { $form.Dispose() }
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
