[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$enc = [Text.Encoding]::GetEncoding(1251)
$map = @{}
$queue = New-Object System.Collections.Queue
$seen = @{}
foreach ($r in 1, 26, 31, 35, 36, 37, 38, 39, 40, 7, 11) { $queue.Enqueue("/db/v8std/browse/13/-1/$r") }
while ($queue.Count -gt 0) {
    $url = $queue.Dequeue()
    if ($seen.ContainsKey($url)) { continue }; $seen[$url] = 1
    $b = $enc.GetString((Invoke-WebRequest ("https://its.1c.ru" + $url) -UseBasicParsing).RawContentStream.ToArray())
    $b = [regex]::Replace($b, '&#(\d+);', { param($m) [string][char][int]$m.Groups[1].Value })
    $chain = [regex]::Matches($b, 'id="navchain_level_(\d+)"[^>]*title="([^"]+)"') |
        Sort-Object { [int]$_.Groups[1].Value } | ForEach-Object { $_.Groups[2].Value }
    $path = ($chain | Where-Object { $_ -notmatch '^(Система стандартов|Стандарты разработки|Содержание|1С:ИТС)' }) -join ' / '
    foreach ($m in [regex]::Matches($b, 'href="(/db/v8std/(browse|content)/[^"#]+)"')) {
        $u = $m.Groups[1].Value
        if ($m.Groups[2].Value -eq 'browse') { if ($u.StartsWith($url + '/')) { $queue.Enqueue($u) } }
        elseif ($u -match '/content/(\d+)/hdoc' -and -not $map.ContainsKey($Matches[1])) { $map[$Matches[1]] = $path }
    }
    Start-Sleep -Milliseconds 200
}
$map.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Id = $_.Key; Section = $_.Value } } |
    ConvertTo-Json | Out-File "$PSScriptRoot\sections.json" -Encoding utf8
Write-Host "Pages: $($seen.Count) Docs: $($map.Count)"
