[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$enc = [Text.Encoding]::GetEncoding(1251)
$raw = "$PSScriptRoot\raw"
$srcDir = "$PSScriptRoot\src"
New-Item -ItemType Directory -Force $srcDir | Out-Null

function Get-Page([string]$url) {
    for ($i = 0; $i -lt 3; $i++) {
        try {
            $r = Invoke-WebRequest ("https://its.1c.ru" + $url) -UseBasicParsing -TimeoutSec 60
            $b = $enc.GetString($r.RawContentStream.ToArray())
            return [regex]::Replace($b, '&#(\d+);', { param($m) [string][char][int]$m.Groups[1].Value })
        } catch { Start-Sleep -Seconds 3 }
    }
    Write-Host "FAIL $url"; return ''
}

function To-Text([string]$html) {
    $t = $html -replace '(?s)<script.*?</script>', '' -replace '(?s)<style.*?</style>', ''
    $t = $t -replace '(?i)<br\s*/?>', "`n" -replace '(?i)</(p|div|h\d|tr|pre)>', "`n" -replace '(?i)<li[^>]*>', "`n- " -replace '(?i)</t[dh]>', ' | '
    $t = $t -replace '<[^>]+>', '' -replace '&nbsp;', ' ' -replace '&quot;', '"' -replace '&lt;', '<' -replace '&gt;', '>' -replace '&laquo;', '«' -replace '&raquo;', '»' -replace '&mdash;', '—' -replace '&ndash;', '–' -replace '&amp;', '&'
    ($t -split "`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_.Trim() }) -join "`n"
}

$queue = New-Object System.Collections.Queue
$seen = @{}
Get-ChildItem $raw -Filter 'std*.txt' | ForEach-Object { $queue.Enqueue(($_.BaseName -replace 'std', '')) }
$new = 0
while ($queue.Count -gt 0) {
    $id = $queue.Dequeue()
    if ($seen.ContainsKey($id) -or $id -eq '788') { continue }; $seen[$id] = 1
    $srcFile = Join-Path $srcDir "$id.htm"
    if (Test-Path $srcFile) { $html = [IO.File]::ReadAllText($srcFile, [Text.Encoding]::UTF8) }
    else {
        $page = Get-Page "/db/v8std/content/$id/hdoc"
        $src = [regex]::Match($page, '/db/content/v8std/src/[^"#]+\.htm').Value
        if (-not $src) { Write-Host "NOSRC $id"; continue }
        $html = Get-Page $src
        [IO.File]::WriteAllText($srcFile, $html, [Text.Encoding]::UTF8)
        Start-Sleep -Milliseconds 250
    }
    $txtFile = Join-Path $raw "std$id.txt"
    if (-not (Test-Path $txtFile)) {
        [IO.File]::WriteAllText($txtFile, "SECTION: `n" + (To-Text $html), [Text.Encoding]::UTF8)
        $new++
    }
    foreach ($m in [regex]::Matches($html, '/db/v8std/content/(\d+)/hdoc|v8std#content:(\d+):hdoc')) {
        $lid = if ($m.Groups[1].Value) { $m.Groups[1].Value } else { $m.Groups[2].Value }
        if (-not $seen.ContainsKey($lid)) { $queue.Enqueue($lid) }
    }
}
Write-Host "Visited: $($seen.Count) New: $new"
