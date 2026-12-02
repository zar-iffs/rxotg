# Runs the real Uploader with one adapter: https://*.test URLs go to the local Worker lab.
param([string]$Runtime, [string]$OwnerToken, [int]$ControllerPid = 0)
function global:Convert-TestUri($u) { ([string]$u) -replace '^https://[a-z0-9.-]+\.test', 'http://127.0.0.1:8787' }
function global:Invoke-RestMethod {
    [CmdletBinding()] param([Parameter(Position=0)]$Uri, [string]$Method = 'Get', $Headers, $Body, [string]$ContentType, [int]$TimeoutSec = 10)
    $p = @{ Uri = (Convert-TestUri $Uri); Method = $Method; TimeoutSec = $TimeoutSec }
    if ($Headers) { $p.Headers = $Headers }; if ($Body) { $p.Body = $Body }; if ($ContentType) { $p.ContentType = $ContentType }
    Microsoft.PowerShell.Utility\Invoke-RestMethod @p
}
function global:Clear-Host {}
. (Join-Path $Runtime 'RxOTG-Uploader.ps1') -OwnerToken $OwnerToken -ControllerPid $ControllerPid
