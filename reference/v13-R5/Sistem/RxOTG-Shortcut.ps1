param([switch]$Quiet,[switch]$FunctionsOnly)
$ErrorActionPreference='Stop'
function Get-ShortcutDesktop {return [Environment]::GetFolderPath([Environment+SpecialFolder]::DesktopDirectory)}
function New-ShortcutShell {return New-Object -ComObject WScript.Shell}
function New-RxOTGDesktopShortcut([string]$RootDirectory=$PSScriptRoot) {
    $root=[IO.Path]::GetFullPath($RootDirectory)
    $target=Join-Path $root 'Start-RxOTG-Controller.bat'
    $icon=Join-Path $root 'RxOTG-Logo.ico'
    foreach($p in @($target,$icon)){if(-not(Test-Path -LiteralPath $p)){throw 'Fail launcher atau ikon tidak lengkap.'}}
    $desktop=Get-ShortcutDesktop
    if(-not(Test-Path -LiteralPath $desktop)){throw 'Desktop pengguna tidak ditemui.'}
    $shell=New-ShortcutShell
    # One stable name per clinic. A new link avoids retaining corrupt old metadata.
    $code='RxOTG'
    $meta=Join-Path $root 'RxOTG-Clinic.json'
    if(Test-Path -LiteralPath $meta){$c=Get-Content -LiteralPath $meta -Raw|ConvertFrom-Json;if($c.clinicCode -match '^[A-Za-z0-9-]{2,20}$'){$code='RxOTG - '+$c.clinicCode.ToUpperInvariant()}}
    $path=Join-Path $desktop ($code+'.lnk')
    $temp=Join-Path $desktop ($code+'.'+[guid]::NewGuid().ToString('N')+'.lnk')
    try {
        $lnk=$shell.CreateShortcut($temp)
        $lnk.TargetPath=$target;$lnk.WorkingDirectory=$root;$lnk.IconLocation=$icon+',0'
        $lnk.Description='RxOTG - Mula harian';$lnk.WindowStyle=1;$lnk.Save()
        $check=$shell.CreateShortcut($temp)
        if($check.TargetPath -ne $target -or $check.IconLocation -ne ($icon+',0')){throw 'Shortcut belum dapat disahkan.'}
        if(Test-Path -LiteralPath $path){[IO.File]::Replace($temp,$path,$temp+'.bak')}else{[IO.File]::Move($temp,$path)}
    } finally {foreach($p in @($temp,($temp+'.bak'))){if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -Force}}}
    $legacy=Join-Path $root 'RxOTG - Mula Harian.lnk'
    if(Test-Path -LiteralPath $legacy){Remove-Item -LiteralPath $legacy -Force}
    return $path
}
if($FunctionsOnly){return}
try {
    $null=New-RxOTGDesktopShortcut
    if(-not $Quiet){Write-Host 'Shortcut Desktop siap. Buka RxOTG melalui shortcut tersebut.' -ForegroundColor Green}
} catch {Write-Host $_.Exception.Message -ForegroundColor Red;exit 1}
