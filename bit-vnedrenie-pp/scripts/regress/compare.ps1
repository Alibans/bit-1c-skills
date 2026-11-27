# Сравнить два прогона регресса: что изменилось (итог сценария, статус проверки, факт, релиз).
# Пример: .\compare.ps1 -Old <папка прогона 1> -New <папка прогона 2> [-Out <файл .md>]
# Папка прогона — та, где лежит results.tsv (её создаёт regress.ps1). По умолчанию отчёт — <New>\compare-<имя Old>.md.
param(
    [Parameter(Mandatory)][string]$Old,
    [Parameter(Mandatory)][string]$New,
    [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

function Read-Run($Dir) {
    $file = Join-Path $Dir 'results.tsv'
    if (-not (Test-Path $file)) { throw "Нет $file" }
    $map = [ordered]@{}
    $lines = [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)
    foreach ($line in $lines[1..($lines.Count - 1)]) {
        if (-not $line) { continue }
        $c = $line -split "`t"
        $map["$($c[0])`t$($c[3])"] = [pscustomobject]@{ scenario = $c[0]; base = $c[1]; status = $c[2]; check = $c[3]; fact = $c[4]; expected = $c[5]; variants = $c[6]; risks = $c[7] }
    }
    return $map
}

$OldDir = (Resolve-Path $Old).Path; $NewDir = (Resolve-Path $New).Path
$a = Read-Run $OldDir; $b = Read-Run $NewDir
if (-not $Out) { $Out = Join-Path $NewDir ("compare-" + (Split-Path $OldDir -Leaf) + '.md') }

# Значение для сравнения: для проверок — статус + факт (+ ожидание), для служебных строк — факт
function Get-Value($x) {
    if (-not $x) { return '—' }
    if ($x.status -eq '_SCENARIO') { return $x.fact }
    $v = "$($x.status) $($x.fact)"; if ($x.expected) { $v += " (ожид $($x.expected))" }
    return $v
}

$changes = New-Object Collections.ArrayList
# Сценарий, который был только в одном прогоне, — одной строкой, без перечисления его проверок
$scA = @($a.Values | ForEach-Object scenario | Select-Object -Unique); $scB = @($b.Values | ForEach-Object scenario | Select-Object -Unique)
$onlyOne = @{}
foreach ($s in ($scA + $scB | Select-Object -Unique)) {
    if ($scA -contains $s -and $scB -contains $s) { continue }
    $onlyOne[$s] = $true
    $m = if ($scB -contains $s) { $b } else { $a }
    $any = $m.Values | Where-Object { $_.scenario -eq $s -and $_.status -ne '_SCENARIO' } | Select-Object -First 1
    $st = $m["$s`t_status"].fact
    [void]$changes.Add([pscustomobject]@{ scenario = $s; check = '(сценарий)'
        kind = $(if ($scB -contains $s) { 'только в новом' } else { 'только в старом' })
        was = $(if ($scA -contains $s) { $st } else { '—' }); now = $(if ($scB -contains $s) { $st } else { '—' })
        variants = $any.variants; risks = $any.risks })
}
foreach ($k in (@($a.Keys) + @($b.Keys) | Select-Object -Unique)) {
    $x = $a[$k]; $y = $b[$k]
    if ($onlyOne.ContainsKey($(if ($x) { $x.scenario } else { $y.scenario }))) { continue }
    if ((Get-Value $x) -eq (Get-Value $y)) { continue }
    $r = if ($y) { $y } else { $x }
    $kind = if (-not $x) { 'новая' } elseif (-not $y) { 'пропала' }
            elseif ($x.status -ne $y.status) { "$($x.status) → $($y.status)" } else { 'факт' }
    [void]$changes.Add([pscustomobject]@{ scenario = $r.scenario; check = $r.check; kind = $kind; was = (Get-Value $x); now = (Get-Value $y); variants = $r.variants; risks = $r.risks })
}

function Esc($s) { ($s -replace '\|', '¦') }
$md = New-Object Text.StringBuilder
[void]$md.AppendLine("# Что изменилось: $(Split-Path $OldDir -Leaf) → $(Split-Path $NewDir -Leaf)")
[void]$md.AppendLine('')
$count = { param($m, $st) @($m.Values | Where-Object status -eq $st).Count }
[void]$md.AppendLine("Было: OK $(& $count $a 'OK'), FAIL $(& $count $a 'FAIL'), INFO $(& $count $a 'INFO'). Стало: OK $(& $count $b 'OK'), FAIL $(& $count $b 'FAIL'), INFO $(& $count $b 'INFO'). Изменений: $($changes.Count).")
[void]$md.AppendLine('')
if ($changes.Count) {
    [void]$md.AppendLine('| Сценарий | Проверка | Что | Было | Стало | Варианты | Риски |')
    [void]$md.AppendLine('|---|---|---|---|---|---|---|')
    foreach ($c in ($changes | Sort-Object scenario, check)) {
        [void]$md.AppendLine("| $(Esc $c.scenario) | $(Esc $c.check) | $($c.kind) | $(Esc $c.was) | $(Esc $c.now) | $(Esc $c.variants) | $(Esc $c.risks) |")
    }
} else { [void]$md.AppendLine('Изменений нет.') }
[IO.File]::WriteAllText($Out, $md.ToString(), (New-Object Text.UTF8Encoding $true))
Write-Host "Изменений: $($changes.Count) — $Out"
foreach ($c in ($changes | Sort-Object scenario, check)) { Write-Host ("  {0} · {1}: {2} | было: {3} | стало: {4}" -f $c.scenario, $c.check, $c.kind, $c.was, $c.now) }
