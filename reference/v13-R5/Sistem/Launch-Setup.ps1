$ErrorActionPreference='Stop'
try {
    if($PSVersionTable.PSVersion -lt [version]'5.1'){throw 'Setup memerlukan Windows PowerShell 5.1 atau lebih baharu.'}
    foreach($name in @('Setup-RxOTG.ps1','Portal-Key.ps1','AdditionalPosters.ps1','RxOTG-Shortcut.ps1')){
        if(-not(Test-Path -LiteralPath (Join-Path $PSScriptRoot $name))){throw ('Komponen tiada: '+$name+'. Klik Extract All pada ZIP penuh dan cuba semula.')}
    }
    . (Join-Path $PSScriptRoot 'Setup-RxOTG.ps1')
} catch {
    # Record only the exception message, never configurations, command lines or secrets.
    $message=$_.Exception.Message
    $log=$null
    try{
        $dir=Join-Path ([IO.Path]::GetTempPath()) 'RxOTG-Setup'
        [void](New-Item -ItemType Directory -Path $dir -Force)
        $log=Join-Path $dir ('Setup-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.log')
        [IO.File]::WriteAllText($log,('RxOTG v13 - '+[DateTime]::UtcNow.ToString('o')+"`r`n"+$message),[Text.UTF8Encoding]::new($true))
    }catch{}
    Write-Host ''
    Write-Host 'RxOTG Setup tidak dapat dibuka.' -ForegroundColor Red
    Write-Host $message
    Write-Host 'Pastikan ZIP telah Extract All dan folder Sistem lengkap. Jika PC diurus organisasi, berikan ralat ini kepada pentadbir IT.'
    if($log){Write-Host ('Diagnostik: '+$log)}
    exit 1
}
