function New-AdditionalPosters($Values,[string]$RuntimeDirectory) {
    $folder=Join-Path $RuntimeDirectory 'Kod QR'
    foreach($spec in @(@{N='02-Portrait';W=2480;H=3508;PW=595.27559;PH=841.88976;X=53;Y=431;S=187},@{N='03-Landscape';W=3508;H=2480;PW=841.88976;PH=595.27559;X=569;Y=228;S=227})){
        $template=[Drawing.Image]::FromFile((Join-Path $AssetDirectory ('RxOTG-Template-'+$spec.N+'-A4.png')))
        $qr=[Drawing.Image]::FromFile((Join-Path $folder 'RxOTG-Poster-A4-1800px.png'))
        $bmp=[Drawing.Bitmap]::new($spec.W,$spec.H,[Drawing.Imaging.PixelFormat]::Format24bppRgb);$bmp.SetResolution(300,300)
        $g=[Drawing.Graphics]::FromImage($bmp);$fmt=New-Object Drawing.StringFormat;$fmt.Alignment='Center';$fmt.LineAlignment='Center'
        $font=$null;$brush=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(8,46,70))
        try{
            $g.InterpolationMode='HighQualityBicubic';$g.DrawImage($template,0,0,$spec.W,$spec.H)
            $scale=$spec.W/$spec.PW
            # The approved header group is centred using the example name/motto widths.
            # Keep its original logo and motto; fill only the blank name band above the motto.
            $left=($spec.PW-307)/2+62
            $rect=[Drawing.RectangleF]::new([single]($left*$scale),[single](8*$scale),[single](245*$scale),[single](30*$scale))
            for($size=22;$size -ge 8;$size--){if($font){$font.Dispose()};$font=[Drawing.Font]::new('Segoe UI',[single]($size*$scale),[Drawing.FontStyle]::Bold,[Drawing.GraphicsUnit]::Pixel);$m=$g.MeasureString([string]$Values.facilityName,$font,[int]$rect.Width,$fmt);if($m.Height -le $rect.Height -and $m.Width -le $rect.Width){break}}
            if($m.Height -gt $rect.Height -or $m.Width -gt $rect.Width){throw 'Nama farmasi terlalu panjang untuk poster tambahan.'}
            $g.TextRenderingHint='AntiAliasGridFit';$g.DrawString([string]$Values.facilityName,$font,$brush,$rect,$fmt)
            $s=[int]($spec.S*$scale);$r=[Drawing.Rectangle]::new([int]($spec.X*$scale),[int](($spec.PH-$spec.Y-$spec.S)*$scale),$s,$s)
            $g.InterpolationMode='NearestNeighbor';$g.PixelOffsetMode='Half';$g.DrawImage($qr,$r)
            $base=Join-Path $folder ('Poster-'+$spec.N+'-A4')
            $bmp.Save($base+'.png',[Drawing.Imaging.ImageFormat]::Png);Write-PosterPdf ($base+'.pdf') $bmp
        }finally{if($font){$font.Dispose()};$brush.Dispose();$fmt.Dispose();$g.Dispose();$bmp.Dispose();$qr.Dispose();$template.Dispose()}
    }
}
