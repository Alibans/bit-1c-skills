# Выгрузка документации БСП с its.1c.ru (нужна подписка ИТС, см. its-session.ps1).
# Использование:
#   powershell -NoProfile -File bsp-download.ps1 -Codes bsp317doc,bsp3110doc
#   powershell -NoProfile -File bsp-download.ps1 -All       # все версии из списка ниже
# Результат: ..\references\bsp\<версия>\*.md и ..\references\bsp\<версия>\index.md

param(
    [string[]]$Codes,
    [switch]$All,
    [string]$RawDir = (Join-Path $env:TEMP 'its-bsp-raw'),
    [string]$OutDir = (Join-Path $PSScriptRoot '..\references\bsp')
)

. (Join-Path $PSScriptRoot 'its-session.ps1')

$KnownCodes = @(
    'bsp22doc', 'bsp23doc', 'bsp242doc', 'bsp243doc', 'bsp244doc', 'bsp245doc', 'bsp246doc',
    'bsp301doc', 'bsp302doc', 'bsp303doc',
    'bsp311doc', 'bsp312doc', 'bsp313doc', 'bsp314doc', 'bsp315doc', 'bsp316doc', 'bsp317doc',
    'bsp318doc', 'bsp319doc', 'bsp3110doc', 'bsp3111doc', 'bsp3112doc', 'bsp321doc'
)
if ($All) { $Codes = $KnownCodes }
# При запуске через -File список приходит одной строкой через запятую.
$Codes = @($Codes | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if (-not $Codes) { throw 'Укажите -Codes или -All' }

function ConvertTo-Md([string]$html) {
    $t = $html -replace '(?s)<head.*?</head>', '' -replace '(?s)<(script|style)[^>]*>.*?</\1>', ''
    # Блоки кода сохраняем как есть
    $blocks = New-Object System.Collections.Generic.List[string]
    $t = [regex]::Replace($t, '(?s)<pre[^>]*>(.*?)</pre>', {
        param($m)
        $code = $m.Groups[1].Value -replace '(?i)<br\s*/?>', "`n" -replace '<[^>]+>', ''
        $blocks.Add([Net.WebUtility]::HtmlDecode($code).TrimEnd())
        "`n@@CODE$($blocks.Count - 1)@@`n"
    })
    $t = [regex]::Replace($t, '(?is)<h([1-6])[^>]*>(.*?)</h\1>', { param($m) "`n`n" + ('#' * [int]$m.Groups[1].Value) + ' ' + ($m.Groups[2].Value -replace '<[^>]+>', '' -replace '\s+', ' ').Trim() + "`n" })
    $t = $t -replace '(?i)<li[^>]*>', "`n- " -replace '(?i)</t[dh]>', ' | ' -replace '(?i)<tr[^>]*>', "`n| "
    $t = $t -replace '(?i)<br\s*/?>', "`n" -replace '(?i)</(p|div|ul|ol|table|tr|dl|dd|dt)>', "`n"
    $t = $t -replace '(?i)<(b|strong)>', '**' -replace '(?i)</(b|strong)>', '**'
    $t = $t -replace '<[^>]+>', ''
    $t = [Net.WebUtility]::HtmlDecode($t)
    $lines = $t -split "`n" | ForEach-Object { ($_ -replace '[ \t ]+', ' ').TrimEnd() }
    $out = New-Object Text.StringBuilder; $blank = 0
    foreach ($l in $lines) {
        if ($l.Trim() -eq '') { $blank++; if ($blank -le 1) { [void]$out.AppendLine() }; continue }
        $blank = 0
        if ($l -match '^\s*@@CODE(\d+)@@\s*$') { [void]$out.AppendLine('```bsl').AppendLine($blocks[[int]$Matches[1]]).AppendLine('```') }
        else { [void]$out.AppendLine($l.Trim()) }
    }
    return $out.ToString().Trim()
}

$session = New-ItsSession
$utf8 = New-Object Text.UTF8Encoding $false

foreach ($code in $Codes) {
    $landing = Get-ItsPage $session "/db/$code"
    $title = [regex]::Match([string]$landing, 'id="navchain_level_\d+"[^>]*title="([^"]+)"').Groups[1].Value
    $version = [regex]::Match($title, '\d+(\.\d+)+').Value
    if (-not $version) {
        # bsp3111doc -> 3.1.11, bsp22doc -> 2.2
        $digits = $code -replace '^bsp|doc$', ''
        $version = if ($digits.Length -gt 2) { "$($digits[0]).$($digits[1]).$($digits.Substring(2))" } else { "$($digits[0]).$($digits[1])" }
    }
    $raw = Join-Path $RawDir $code; New-Item -ItemType Directory -Force $raw | Out-Null
    $dst = Join-Path $OutDir $version; New-Item -ItemType Directory -Force $dst | Out-Null

    $queue = New-Object System.Collections.Queue; $queue.Enqueue(@('index', ''))
    $seen = @{}; $pages = @(); $hdocMap = @{}
    while ($queue.Count -gt 0) {
        $item = $queue.Dequeue(); $name = $item[0]; $parent = $item[1]
        if ($seen.ContainsKey($name)) { continue }; $seen[$name] = 1
        $rawFile = Join-Path $raw ($name + '.htm')
        if (Test-Path $rawFile) { $html = [IO.File]::ReadAllText($rawFile, [Text.Encoding]::UTF8) }
        else {
            $html = Get-ItsPage $session ("/db/content/$code/src/" + [Uri]::EscapeDataString($name) + '.htm')
            if (-not $html) { Write-Host "  MISS $code/$name"; continue }
            [IO.File]::WriteAllText($rawFile, $html, [Text.Encoding]::UTF8)
            Start-Sleep -Milliseconds 250
        }
        $md = if ($name -eq 'index') { '' } else { ConvertTo-Md $html }
        $h1 = ([regex]::Match($md, '(?m)^# (.+)$').Groups[1].Value -replace '\s+', ' ').Trim()
        if (-not $h1) { $h1 = $name }
        $path = if ($parent) { "$parent / $h1" } else { $h1 }
        $childParent = if ($name -eq 'index') { '' } else { $path }
        foreach ($m in [regex]::Matches($html, "/db/$code/content/src/([^`"#]+?)\.htm_")) {
            $child = [Uri]::UnescapeDataString($m.Groups[1].Value)
            if (-not $seen.ContainsKey($child)) { $queue.Enqueue(@($child, $childParent)) }
        }
        # Новые версии (3.1.12+): ссылки вида /db/<code>/content/<N>/hdoc, имя страницы берем со страницы hdoc.
        foreach ($m in [regex]::Matches($html, "/db/$code/content/(\d+)/hdoc")) {
            $num = $m.Groups[1].Value
            if ($hdocMap.ContainsKey($num)) { continue }
            $hd = Get-ItsPage $session "/db/$code/content/$num/hdoc"
            $child = [Uri]::UnescapeDataString([regex]::Match([string]$hd, "/db/content/$code/src/([^`"#&]+?)\.htm").Groups[1].Value)
            $hdocMap[$num] = $child
            Start-Sleep -Milliseconds 150
            if ($child -and -not $seen.ContainsKey($child)) { $queue.Enqueue(@($child, $childParent)) }
        }
        if ($name -eq 'index') { continue }
        $fileName = ($name -replace '[\\/:*?"<>|]', '_') + '.md'
        $header = "Источник: https://its.1c.ru/db/$code (БСП $version)"
        if ($parent) { $header += "`nРаздел: $parent" }
        [IO.File]::WriteAllText((Join-Path $dst $fileName), "$header`n`n$md`n", $utf8)
        $pages += [pscustomobject]@{ File = $fileName; Title = $h1; Parent = $parent; Size = $md.Length }
    }

    # Оглавление: страницы верхнего уровня (главы и подсистемы) с количеством вложенных страниц.
    # Методы искать Grep'ом по имени файла или тексту.
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine("# БСП $version — документация").AppendLine()
    [void]$sb.AppendLine("Источник: https://its.1c.ru/db/$code. Страниц: $($pages.Count). Имя файла метода = имя метода в нижнем регистре.").AppendLine()
    foreach ($p in $pages | Where-Object { ($_.Parent -split ' / ').Count -le 1 } | Sort-Object Parent, Title) {
        $indent = if ($p.Parent) { '  ' } else { '' }
        $nested = @($pages | Where-Object { $_.Parent -like "*$($p.Title)*" }).Count
        $suffix = if ($nested) { ", вложенных страниц: $nested" } else { '' }
        [void]$sb.AppendLine("$indent- [$($p.Title)](<$($p.File)>) — $([math]::Round($p.Size / 1KB)) КБ$suffix")
    }
    [IO.File]::WriteAllText((Join-Path $dst 'index.md'), $sb.ToString(), $utf8)
    Write-Host "$code -> $version : $($pages.Count) страниц"
}
