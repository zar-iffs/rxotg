# Adapter to approximate Windows PowerShell 5.1 on PowerShell 7.5 (Linux):
#  - JSON date strings stay strings (5.1 behaviour); PS7 would turn them into DateTime.
#  - https://*.test portal URLs are sent to the local Worker lab.
#  - Clear-Host is a no-op (no console).
function global:Convert-TestUri($u) { ([string]$u) -replace '^https://[a-z0-9.-]+\.test', 'http://127.0.0.1:8787' }
function global:ConvertFrom-Json {
    [CmdletBinding()] param([Parameter(ValueFromPipeline, Position = 0)]$InputObject)
    begin { $parts = [Collections.Generic.List[string]]::new() } process { $parts.Add([string]$InputObject) }
    end { Microsoft.PowerShell.Utility\ConvertFrom-Json -InputObject ($parts -join "`n") -DateKind String }
}
function global:Invoke-RestMethod {
    [CmdletBinding()] param([Parameter(Position = 0)]$Uri, [string]$Method = 'Get', $Headers, $Body, [string]$ContentType, [int]$TimeoutSec = 10)
    $p = @{ Uri = (Convert-TestUri $Uri); Method = $Method; TimeoutSec = $TimeoutSec; UseBasicParsing = $true }
    if ($Headers) { $p.Headers = $Headers }; if ($Body) { $p.Body = $Body }; if ($ContentType) { $p.ContentType = $ContentType }
    $r = Microsoft.PowerShell.Utility\Invoke-WebRequest @p
    if ([string]::IsNullOrEmpty($r.Content)) { return $null }
    return ($r.Content | ConvertFrom-Json)
}
function global:Clear-Host {}
