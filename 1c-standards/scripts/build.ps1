$raw = "$PSScriptRoot\raw"
$sk = Split-Path $PSScriptRoot -Parent
$stdDir = "$sk\references\std"
New-Item -ItemType Directory -Force $stdDir | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false

$sections = @{}
(Get-Content "$PSScriptRoot\sections.json" -Raw -Encoding utf8 | ConvertFrom-Json) | ForEach-Object {
    $sections[$_.Id] = ($_.Section -replace '^.*?Система стандартов и методик разработки конфигураций\s*/\s*', '')
}

$rows = @()
foreach ($f in Get-ChildItem $raw -Filter 'std*.txt') {
    $id = $f.BaseName -replace 'std', ''
    $lines = [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)
    $title = ($lines[1] -split ' :: ')[0].Trim()
    $start = [Array]::FindIndex($lines, [Predicate[string]] { param($l) $l.Trim() -eq "#std$id" })
    if ($start -lt 0) { $start = 2 }
    $body = ($lines[($start + 1)..($lines.Count - 1)] | Where-Object { $_.Trim() -ne '-' }) -join "`n"
    $section = if ($sections.ContainsKey($id)) { $sections[$id] } else { 'Прочие (найдены по перекрестным ссылкам)' }
    $scope = ([regex]::Match($body, 'Область применения:\s*([^\n]+)')).Groups[1].Value.Trim()
    $md = "# $title (std$id)`n`nРаздел: $section`nИсточник: https://its.1c.ru/db/v8std/content/$id/hdoc`n`n$body`n"
    [IO.File]::WriteAllText("$stdDir\std$id.md", $md, $utf8)
    $rows += [pscustomobject]@{ Id = [int]$id; Title = $title; Section = $section; Scope = $scope }
}

$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('# Оглавление стандартов v8std')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("Выгружено с its.1c.ru/db/v8std 2026-09-18, стандартов: $($rows.Count). Полный текст: ``std/stdNNN.md``.")
[void]$sb.AppendLine('Разделы «Проектирование интерфейсов для 8.2» и «Обычное приложение» не выгружались (устарели).')
foreach ($g in $rows | Group-Object Section | Sort-Object Name) {
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine("## $($g.Name)")
    [void]$sb.AppendLine('')
    foreach ($r in $g.Group | Sort-Object Id) {
        $sc = if ($r.Scope -and $r.Scope -notmatch 'управляемое приложение') { " _(только: $($r.Scope.TrimEnd('.')))_" } else { '' }
        [void]$sb.AppendLine("- std$($r.Id) — $($r.Title)$sc")
    }
}
[IO.File]::WriteAllText("$sk\references\index.md", $sb.ToString(), $utf8)
Write-Host "Written: $($rows.Count)"
