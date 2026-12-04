param($Ctl,$Cfg)
$UploaderConfig=$Cfg
$t=Get-Content -LiteralPath $Ctl -Raw -Encoding UTF8
foreach($n in 'RxOTGProtocol','RxOTGMinWorkerProtocol'){ $mm=[regex]::Match($t,'\$'+$n+' = (\d+)'); if($mm.Success){ Set-Variable -Name $n -Value ([int]$mm.Groups[1].Value) } }
$m=[regex]::Match($t,'(?s)function Test-OwnerBeforeStart \{.*?\r?\n\}\r?\n')
Invoke-Expression $m.Value
try { Test-OwnerBeforeStart; 'PASSED start check' } catch { 'STOPPED: ' + $_.Exception.Message }
