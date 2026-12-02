param([Alias('FunctionsOnly')][switch]$PortalFunctionsOnly)
$ErrorActionPreference='Stop'
[Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
function Test-PortalKey([string]$Url,[string]$Key) {
    if($Key.Length -lt 24 -or $Key.Length -gt 512 -or $Key -match '[\r\n]'){return [pscustomobject]@{ok=$false;state='config';message='Konfigurasi key tidak lengkap. Gunakan key aktif sekurang-kurangnya 24 aksara.'}}
    $uri=$null
    if(-not [Uri]::TryCreate($Url,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.AbsolutePath -ne '/' -or $uri.Query -or $uri.Fragment -or [string]::IsNullOrWhiteSpace($Key)){
        return [pscustomobject]@{ok=$false;state='config';message='Konfigurasi tidak dijumpai atau tidak lengkap.'}
    }
    try {
        $r=Invoke-RestMethod -Uri ([Uri]::new($uri,'/api/link-editor')) -Headers @{Authorization='Bearer '+$Key} -TimeoutSec 10
        if($r.ok -eq $true -and $r.editorVersion){return [pscustomobject]@{ok=$true;state='accepted';message='Key diterima.'}}
        return [pscustomobject]@{ok=$false;state='config';message='Respons portal tidak dikenali. Semak kod Worker dan binding DB.'}
    } catch {
        $status=0;try{$status=[int]$_.Exception.Response.StatusCode}catch{}
        if($status -eq 401 -or $status -eq 403){return [pscustomobject]@{ok=$false;state='rejected';message='Key ditolak oleh portal.'}}
        if($status -eq 503){return [pscustomobject]@{ok=$false;state='config';message='Konfigurasi portal belum lengkap. Semak DB dan UPDATE_KEY.'}}
        return [pscustomobject]@{ok=$false;state='network';message='Portal tidak dapat dihubungi atau memberi respons sah.'}
    }
}
function Resolve-PortalConfiguration([string]$KnownPath,[string]$UtilityDirectory=$PSScriptRoot) {
    $dir=if($KnownPath){Split-Path $KnownPath}else{Join-Path (Split-Path $UtilityDirectory) 'RxOTG'}
    foreach($name in @('RxOTG-Uploader.config.json','RxOTG-Portal.pending.json')){
        $p=Join-Path $dir $name
        if(Test-Path -LiteralPath $p){return $p}
    }
    return $null
}
function Read-PortalConfiguration([string]$Path) {
    try{
        if(-not $Path){throw 'missing'}
        $c=Get-Content -LiteralPath $Path -Raw -Encoding UTF8|ConvertFrom-Json
        $u=$null
        $emptyPending=$Path.EndsWith('.pending.json') -and [string]::IsNullOrWhiteSpace([string]$c.uploadUrl)
        if((-not $emptyPending -and (-not [Uri]::TryCreate([string]$c.uploadUrl,[UriKind]::Absolute,[ref]$u) -or $u.Scheme -ne 'https' -or $u.UserInfo -or $u.AbsolutePath -ne '/' -or $u.Query -or $u.Fragment)) -or ([string]$c.secret).Length -lt 24 -or ([string]$c.secret).Length -gt 512 -or ([string]$c.secret) -match '[\r\n]'){throw 'invalid'}
        return $c
    }catch{throw 'Konfigurasi tidak dijumpai atau tidak lengkap.'}
}
function Save-VerifiedPortalKey([string]$Path,[string]$NewKey) {
    $before=[IO.File]::ReadAllText($Path)
    $c=Read-PortalConfiguration $Path
    $r=Test-PortalKey $c.uploadUrl $NewKey
    if(-not $r.ok){return $r}
    if([IO.File]::ReadAllText($Path) -cne $before){return [pscustomobject]@{ok=$false;state='config';message='Konfigurasi berubah. Semak semula sebelum menyimpan.'}}
    $c.secret=$NewKey;$temp=$Path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{[IO.File]::WriteAllText($temp,($c|ConvertTo-Json),[Text.UTF8Encoding]::new($false));[IO.File]::Replace($temp,$Path,$temp+'.bak')}
    finally{foreach($p in @($temp,($temp+'.bak'))){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}}
    return $r
}
function Copy-PortalText([string]$Text) {
    if([string]::IsNullOrEmpty($Text)){throw 'Tiada kandungan untuk disalin.'}
    [Windows.Forms.Clipboard]::SetText($Text)
}
function New-BrandedSetupForm {
    param([int]$Height=660,[string]$WindowTitle='RxOTG - Full Setup',
        [string]$HeaderTitle='RxOTG - Full Setup',
        [string]$Subtitle='Portal RxOTG disiarkan melalui Cloudflare. Ikut panduan PDF dalam folder setup.',
        [string]$LogoPath=(Join-Path $PSScriptRoot 'Assets/RxOTG-Logo.png'))
    # One shared v11 theme for setup and the standalone portal utility.
    $window=New-Object Windows.Forms.Form;$window.Text=$WindowTitle
    $window.ClientSize=New-Object Drawing.Size(764,$Height)
    $window.StartPosition='CenterScreen';$window.Font=New-Object Drawing.Font('Segoe UI',10)
    $window.FormBorderStyle='FixedDialog';$window.MaximizeBox=$false
    $window.AutoScaleMode='Font';$window.AutoScroll=$true
    $header=New-Object Windows.Forms.Panel;$header.SetBounds(0,0,764,72)
    $header.BackColor=[Drawing.Color]::FromArgb(24,51,75);$window.Controls.Add($header)
    $logo=New-Object Windows.Forms.PictureBox;$logo.SetBounds(24,8,54,54);$logo.SizeMode='Zoom'
    $logo.ImageLocation=$LogoPath;$header.Controls.Add($logo)
    $title=New-Object Windows.Forms.Label;$title.UseMnemonic=$false;$title.Text=$HeaderTitle
    $title.Font=New-Object Drawing.Font('Segoe UI Semibold',16)
    $title.ForeColor=[Drawing.Color]::White;$title.BackColor=[Drawing.Color]::Transparent
    $title.AutoSize=$true;$title.Location=New-Object Drawing.Point(96,8);$header.Controls.Add($title)
    $subtitleLabel=New-Object Windows.Forms.Label;$subtitleLabel.UseMnemonic=$false;$subtitleLabel.Text=$Subtitle
    $subtitleLabel.ForeColor=[Drawing.Color]::LightGray;$subtitleLabel.BackColor=[Drawing.Color]::Transparent
    $subtitleLabel.AutoSize=$true;$subtitleLabel.Location=New-Object Drawing.Point(98,42);$header.Controls.Add($subtitleLabel)
    return $window
}
function Get-PortalWorkerPath([string]$ConfigPath,[string]$UtilityDirectory=$PSScriptRoot) {
    $path=if($ConfigPath){Join-Path (Split-Path (Split-Path $ConfigPath)) 'Cloudflare/RxOTG-Worker.txt'}else{Join-Path $UtilityDirectory 'RxOTG-Worker.txt'}
    if(Test-Path -LiteralPath $path){return $path}
    return $null
}
function Import-ExistingPortalKey([string]$CandidatePath,[string]$OldPath) {
    # Only a pending candidate is writable. A running installation is never a target.
    if([IO.Path]::GetFileName($CandidatePath) -ne 'RxOTG-Portal.pending.json'){throw 'Persediaan ini sudah siap. Jana folder baharu untuk menggunakan konfigurasi lama.'}
    if([IO.Path]::GetFullPath($CandidatePath) -eq [IO.Path]::GetFullPath($OldPath)){throw 'Pilih fail konfigurasi daripada pemasangan lama.'}
    $before=[IO.File]::ReadAllText($CandidatePath)
    $candidate=Read-PortalConfiguration $CandidatePath
    try{
        $old=Read-PortalConfiguration $OldPath
        $oldKey=[string]$old.secret
        if($oldKey.Length -gt 512 -or $oldKey -match '[\r\n]' -or [string]::IsNullOrWhiteSpace($oldKey)){throw 'invalid'}
        if([IO.Path]::GetFileName($OldPath) -ne 'RxOTG-Uploader.config.json'){throw 'invalid'}
    }catch{throw 'Fail konfigurasi lama tidak sah atau tiada UPDATE_KEY. Pilih fail lain.'}
    $runtime=Split-Path ([IO.Path]::GetFullPath($OldPath))
    # Store provenance in the same pending file, so key and source cannot diverge.
    $candidate.secret=$oldKey
    $candidate | Add-Member -NotePropertyName preservedSourceRuntime -NotePropertyValue $runtime -Force
    $candidate | Add-Member -NotePropertyName preservedWorkerUrl -NotePropertyValue ([string]$old.uploadUrl) -Force
    $bridge=Join-Path $runtime 'RxOTG-Bridge-Automated.ps1'
    $candidate | Add-Member -NotePropertyName preservedBridgeHash -NotePropertyValue $(if(Test-Path -LiteralPath $bridge){(Get-FileHash -LiteralPath $bridge -Algorithm SHA256).Hash}else{''}) -Force
    if([IO.File]::ReadAllText($CandidatePath) -cne $before){throw 'Konfigurasi persediaan berubah. Tutup utiliti lain dan cuba semula.'}
    $temp=$CandidatePath+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try{
        [IO.File]::WriteAllText($temp,($candidate|ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
        [IO.File]::Replace($temp,$CandidatePath,$temp+'.bak')
    }finally{foreach($f in @($temp,($temp+'.bak'))){if(Test-Path -LiteralPath $f){Remove-Item -LiteralPath $f -Force}}}
    return 'UPDATE_KEY sedia ada berjaya dikekalkan.'
}
function Show-PortalKeyGui {
    param([string]$ConfigurationPath,[object]$Owner)
    Add-Type -AssemblyName System.Windows.Forms;Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $script:ConfigPath=Resolve-PortalConfiguration $ConfigurationPath
    $logoPath=Join-Path $PSScriptRoot 'RxOTG-Logo.png'
    if(-not(Test-Path -LiteralPath $logoPath)){$logoPath=Join-Path $PSScriptRoot 'Assets/RxOTG-Logo.png'}
    $form=New-BrandedSetupForm -Height 605 -WindowTitle 'Kod & Key Portal RxOTG' -HeaderTitle 'RxOTG - Kod & Key Portal' -Subtitle 'Salin kod dan key ke Cloudflare mengikut panduan PDF.' -LogoPath $logoPath
    $codeGroup=New-Object Windows.Forms.GroupBox;$codeGroup.Text='Kod Worker';$codeGroup.Font=New-Object Drawing.Font('Segoe UI Semibold',10,[Drawing.FontStyle]::Bold)
    $codeGroup.SetBounds(20,85,720,195);$form.Controls.Add($codeGroup)
    $code=New-Object Windows.Forms.TextBox;$code.Name='workerCode';$code.SetBounds(15,28,565,145)
    $code.Font=New-Object Drawing.Font('Consolas',9);$code.Multiline=$true;$code.ReadOnly=$true
    $code.WordWrap=$false;$code.ScrollBars='Both';$code.MaxLength=0;$codeGroup.Controls.Add($code)
    $copyCode=New-Object Windows.Forms.Button;$copyCode.Text='Salin kod';$copyCode.SetBounds(590,28,115,34);$codeGroup.Controls.Add($copyCode)
    $keyGroup=New-Object Windows.Forms.GroupBox;$keyGroup.Text='UPDATE_KEY';$keyGroup.Font=$codeGroup.Font
    $keyGroup.SetBounds(20,294,720,81);$form.Controls.Add($keyGroup)
    $key=New-Object Windows.Forms.TextBox;$key.Name='portalKey';$key.SetBounds(15,28,440,28);$key.ReadOnly=$true;$key.UseSystemPasswordChar=$true;$keyGroup.Controls.Add($key)
    $show=New-Object Windows.Forms.Button;$show.Text='Papar';$show.SetBounds(465,25,110,34);$keyGroup.Controls.Add($show)
    $copyKey=New-Object Windows.Forms.Button;$copyKey.Text='Salin key';$copyKey.SetBounds(590,25,115,34);$keyGroup.Controls.Add($copyKey)
    $keep=New-Object Windows.Forms.CheckBox;$keep.Name='keepExistingKey';$keep.Text='Kekalkan UPDATE_KEY sedia ada';$keep.SetBounds(28,389,465,26);$keep.Checked=$false;$form.Controls.Add($keep)
    $hint=New-Object Windows.Forms.Label;$hint.UseMnemonic=$false;$hint.Text="Untuk klinik yang sudah menggunakan RxOTG dan ingin menaik taraf`r`ntanpa menukar UPDATE_KEY di Cloudflare.";$hint.SetBounds(28,420,690,44);$form.Controls.Add($hint)
    $select=New-Object Windows.Forms.Button;$select.Text='Pilih konfigurasi lama';$select.SetBounds(500,386,220,34);$select.Visible=$false;$form.Controls.Add($select)
    $fileHint=New-Object Windows.Forms.Label;$fileHint.Name='oldConfigHint';$fileHint.UseMnemonic=$false;$fileHint.Text="Buka folder RxOTG yang sedang digunakan pada PC lama.`r`nPilih fail RxOTG-Uploader.config.json; jangan pilih fail dalam folder baharu.";$fileHint.SetBounds(28,468,690,44);$fileHint.Visible=$false;$form.Controls.Add($fileHint)
    $status=New-Object Windows.Forms.Label;$status.Name='portalStatus';$status.UseMnemonic=$false;$status.SetBounds(28,517,690,30);$form.Controls.Add($status)
    $close=New-Object Windows.Forms.Button;$close.Text=if($Owner){'Kembali ke Setup'}else{'Tutup'};$close.SetBounds(560,555,170,32);$close.FlatStyle='Flat';$close.FlatAppearance.BorderSize=1;$close.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(155,180,195);$close.UseVisualStyleBackColor=$false;$close.BackColor=[Drawing.Color]::White;$close.DialogResult='Cancel';$form.CancelButton=$close;$form.Controls.Add($close)
    foreach($container in @($codeGroup,$keyGroup)){foreach($control in $container.Controls){if($control -ne $code){$control.Font=$form.Font}}}
    function Refresh-PortalView {
        $key.UseSystemPasswordChar=$true;$show.Text='Papar'
        $resolved=Resolve-PortalConfiguration $script:ConfigPath
        if($resolved){$script:ConfigPath=$resolved}
        $workerPath=Get-PortalWorkerPath $script:ConfigPath
        $copyCode.Enabled=[bool]$workerPath
        $code.Text=if($workerPath){[IO.File]::ReadAllText($workerPath)}else{''}
        try{
            $c=Read-PortalConfiguration $script:ConfigPath;$key.Text=[string]$c.secret
            $copyKey.Enabled=$true;$show.Enabled=$true
            $keep.Enabled=[IO.Path]::GetFileName($script:ConfigPath) -eq 'RxOTG-Portal.pending.json'
            $select.Enabled=$keep.Enabled
            return $c
        }catch{
            $key.Text='';$copyKey.Enabled=$false;$show.Enabled=$false;$keep.Enabled=$false;$select.Enabled=$false
            $status.Text='Konfigurasi persediaan tidak lengkap. Jana kod dan key portal melalui Setup.';return $null
        }
    }
    $show.Add_Click({$key.UseSystemPasswordChar=-not $key.UseSystemPasswordChar;$show.Text=if($key.UseSystemPasswordChar){'Papar'}else{'Sembunyi'}})
    $copyCode.Add_Click({try{
        $p=Get-PortalWorkerPath $script:ConfigPath
        if(-not $p){throw 'missing'}
        Copy-PortalText ([IO.File]::ReadAllText($p));$status.Text='Kod Worker disalin.'
    }catch{$status.Text='Kod Worker tidak ditemui atau clipboard belum tersedia.'}})
    $copyKey.Add_Click({try{$c=Refresh-PortalView;if($c){Copy-PortalText ([string]$c.secret);$status.Text='UPDATE_KEY disalin.'}}catch{$status.Text='Clipboard belum tersedia. Cuba lagi.'}})
    $keep.Add_CheckedChanged({$select.Visible=$keep.Checked;$fileHint.Visible=$keep.Checked})
    $select.Add_Click({
        $d=New-Object Windows.Forms.OpenFileDialog
        $d.Title='Folder RxOTG lama - pilih RxOTG-Uploader.config.json';$d.Filter='Konfigurasi RxOTG (RxOTG-Uploader.config.json)|RxOTG-Uploader.config.json';$d.CheckFileExists=$true;$d.Multiselect=$false
        try{if($d.ShowDialog() -eq 'OK'){
            try{$message=Import-ExistingPortalKey $script:ConfigPath $d.FileName;$null=Refresh-PortalView;$status.Text=$message}
            catch{$status.Text=$_.Exception.Message}
        }}finally{$d.Dispose()}
    })
    $null=Refresh-PortalView
    try{if($Owner){[void]$form.ShowDialog($Owner)}else{[void]$form.ShowDialog()}}finally{$key.Text='';$form.Dispose()}
}
if($PortalFunctionsOnly){return}
Show-PortalKeyGui
