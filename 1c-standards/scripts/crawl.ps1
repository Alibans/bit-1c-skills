param([string]$Out = "$PSScriptRoot\raw")
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$ErrorActionPreference = 'Stop'
$base = 'https://its.1c.ru'
$enc = [Text.Encoding]::GetEncoding(1251)
New-Item -ItemType Directory -Force $Out | Out-Null

function Get-Page([string]$url) {
    for ($i = 0; $i -lt 3; $i++) {
        try {
            $r = Invoke-WebRequest ($base + $url) -UseBasicParsing -TimeoutSec 60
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

$skip = @('/db/v8std/browse/13/-1/15', '/db/v8std/browse/13/-1/23')
$queue = New-Object System.Collections.Queue
$seenBrowse = @{}
$docs = [ordered]@{}   # contentId -> section path
$roots = @(1, 26, 31, 35, 36, 37, 38, 39, 40, 7, 11)
foreach ($r in $roots) { $queue.Enqueue(@("/db/v8std/browse/13/-1/$r", '')) }

while ($queue.Count -gt 0) {
    $item = $queue.Dequeue(); $url = $item[0]; $path = $item[1]
    if ($seenBrowse.ContainsKey($url) -or $skip -contains $url) { continue }
    $seenBrowse[$url] = 1
    $html = Get-Page $url
    $title = [regex]::Match($html, '<title>([^<:]+)').Groups[1].Value.Trim()
    $sect = if ($path) { "$path / $title" } else { $title }
    foreach ($m in [regex]::Matches($html, 'href="(/db/v8std/(browse|content)/[^"#]+)"')) {
        $u = $m.Groups[1].Value
        if ($m.Groups[2].Value -eq 'browse') {
            if ($u.StartsWith($url + '/')) { $queue.Enqueue(@($u, $sect)) }
        } elseif ($u -match '/content/(\d+)/hdoc') {
            $id = $Matches[1]
            if ($id -ne '788' -and -not $docs.Contains($id)) { $docs[$id] = $sect }
        }
    }
    Start-Sleep -Milliseconds 300
}
Write-Host "Sections: $($seenBrowse.Count), standards: $($docs.Count)"

$index = @()
foreach ($id in $docs.Keys) {
    $file = Join-Path $Out "std$id.txt"
    if (-not (Test-Path $file)) {
        $page = Get-Page "/db/v8std/content/$id/hdoc"
        $src = [regex]::Match($page, '/db/content/v8std/src/[^"#]+\.htm').Value
        if (-not $src) { Write-Host "NOSRC $id"; continue }
        $text = To-Text (Get-Page $src)
        [IO.File]::WriteAllText($file, "SECTION: $($docs[$id])`n$text", [Text.Encoding]::UTF8)
        Start-Sleep -Milliseconds 300
    }
    $first = (Get-Content $file -Encoding UTF8 -TotalCount 3) -join ' '
    $index += [pscustomobject]@{ Id = $id; Section = $docs[$id]; Head = $first.Substring(0, [Math]::Min(200, $first.Length)) }
}
$index | ConvertTo-Json | Out-File (Join-Path $PSScriptRoot 'index.json') -Encoding utf8
Write-Host "Done: $($index.Count)"
