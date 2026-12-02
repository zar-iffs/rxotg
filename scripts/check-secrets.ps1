param([string]$Root = (Split-Path -Parent $PSScriptRoot))
# Run before every commit. Prints OK when nothing secret-looking is found, otherwise lists the problems and exits 1.
# Works on Windows PowerShell 5.1 and PowerShell 7.
$ErrorActionPreference = 'Stop'
$problems = New-Object Collections.Generic.List[string]
$placeholder = 'REPLACE_WITH_YOUR_UPDATE_KEY'
$Root = (Resolve-Path -LiteralPath $Root).Path.TrimEnd('\', '/')
if ((Test-Path -LiteralPath (Join-Path $Root '.git')) -and (Get-Command git -ErrorAction SilentlyContinue)) {
    # inside the repo: check exactly what git would commit (tracked files plus new files that .gitignore does not exclude)
    $files = @(git -C $Root ls-files -co --exclude-standard -z | ForEach-Object { $_ -split "`0" } | Where-Object { $_ } | ForEach-Object { Get-Item -LiteralPath (Join-Path $Root $_) -Force -ErrorAction SilentlyContinue } | Where-Object { $_ -and -not $_.PSIsContainer })
} else {
    # not a git checkout yet: skip the folders .gitignore excludes anyway (local simulation, test run folders, modules)
    $files = Get-ChildItem -LiteralPath $Root -Recurse -File -Force | Where-Object {
        $r = $_.FullName.Substring($Root.Length).TrimStart('\', '/') -replace '\\', '/'
        $r -notmatch '^(\.git|sim|node_modules)/' -and $r -notmatch '^reg/rtb?-[^/]+/' -and $r -notmatch '(^|/)__pycache__/' }
}
foreach ($f in $files) {
    $rel = $f.FullName.Substring($Root.Length).TrimStart('\', '/')
    $name = $f.Name.ToLowerInvariant()
    if ($rel -match '(^|[\\/])Logs([\\/]|$)') { $problems.Add("$rel : log folder must not be committed"); continue }
    if ($name.EndsWith('.csv')) { $problems.Add("$rel : CSV files (task logs, exports) must not be committed"); continue }
    if ($name.EndsWith('.zip')) { $problems.Add("$rel : ZIP packages belong in Releases, not in the repo"); continue }
    if ($name -match 'key.*\.txt$' -or $name -match '^\.env') { $problems.Add("$rel : looks like a key file"); continue }
    if ($name.EndsWith('.config.json') -and $name -notmatch 'example') { $problems.Add("$rel : real config file (commit only *.example.config.json)"); continue }
    if ($f.Length -gt 5MB) { continue }
    $text = try { [IO.File]::ReadAllText($f.FullName) } catch { '' }
    foreach ($m in [regex]::Matches($text, '"(secret|updateKey|UPDATE_KEY|editorKey|key)"\s*:\s*"([^"]*)"', 'IgnoreCase')) {
        $v = $m.Groups[2].Value
        # placeholders in capitals (KEY_SALAH_UNTUK_UJIAN) and code templates (' + $Key + ', %s) are skipped; real keys never look like these
        if ($v -and $v -ne $placeholder -and $v -cnotmatch '^[A-Z_]+$' -and $v -notmatch '[\s$%+{}()''`]') { $problems.Add("$rel : ""$($m.Groups[1].Value)"" has a real value (use $placeholder)") }
    }
    if ($name -match '\.(json|txt|ini|cfg|env|toml)$') {
        # Setup makes 24-character Base64URL keys: mixed case, digits, many different characters
        foreach ($m in [regex]::Matches($text, '(?<![A-Za-z0-9_\-])[A-Za-z0-9_\-]{20,}(?![A-Za-z0-9_\-])')) {
            $v = $m.Value; if ($v -eq $placeholder -or $v -cmatch '^[a-fA-F0-9]{40,}$') { continue }
            if (@($v -split '[-_]' | Where-Object { $_.Length -gt 6 -and $_ -cnotmatch '^([A-Z]?[a-z]*|[A-Z0-9]+|[a-z0-9]+)$' }).Count -eq 0) { continue }   # readable names such as RxOTG-Template-02-Portrait
            $up = ($v -creplace '[^A-Z]', '').Length; $lo = ($v -creplace '[^a-z]', '').Length; $dg = ($v -replace '[^0-9]', '').Length
            $uniq = @($v.ToCharArray() | Sort-Object -Unique -CaseSensitive).Count
            if ($up -ge 3 -and $lo -ge 3 -and $dg -ge 1 -and $uniq -ge 15) { $problems.Add("$rel : long key-like string '" + $v.Substring(0, 4) + "...'"); break }
        }
    }
    if ($text -match 'Bearer\s+[A-Za-z0-9_\-]{16,}') { $problems.Add("$rel : hard-coded Bearer token") }
}
if ($problems.Count) { $problems | ForEach-Object { Write-Host ('MASALAH  ' + $_) }; Write-Host ("{0} masalah ditemui. Jangan commit." -f $problems.Count); exit 1 }
Write-Host 'OK'
