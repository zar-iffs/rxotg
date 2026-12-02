param([string]$Script)
. (Join-Path $PSScriptRoot 'ps51-adapter.ps1')
$named = @{}
foreach ($pair in @(([string]$env:SIM_ARGS) -split ';' | Where-Object { $_ })) { $k, $v = $pair -split '=', 2; $named[$k] = $v }
. $Script @named
