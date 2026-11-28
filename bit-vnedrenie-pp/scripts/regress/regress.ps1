# Регрессионный прогон сценариев 1С по конфигу баз. Всё, что зависит от компьютера (платформа, сервер, базы, cf, папки), — в конфиге.
# Примеры:
#   .\regress.ps1 -Config <bases.json>                                  # все сценарии по порядку @after
#   .\regress.ps1 -Config <bases.json> -Recreate unf,bk_unf -Only '^ОС-' # пересоздать базы из cf и прогнать основы
#   .\regress.ps1 -Config <bases.json> -Only 'П6-00' -WithDeps           # сценарий вместе с тем, от чего он зависит
#   .\regress.ps1 -Config <bases.json> -List                             # только показать порядок
#   .\regress.ps1 -Config <bases.json> -Recreate unf,bk_unf -Only '^ОС-' -SaveEtalon unf-bk  # собрать эталон и сохранить в dt
#   .\regress.ps1 -Config <bases.json> -FromEtalon unf-bk -Only '^П6-'  # загрузить эталон из dt и прогнать сценарии
# Итог — папка прогона <outDir>\runs\<Label>: <ид>.out.txt по сценариям, results.tsv, summary.md.
# Сравнить два прогона — compare.ps1. Формат сценария и конфига — README.md.
param(
    [Parameter(Mandatory)][string]$Config,
    [string]$Only = '',          # регулярное выражение по @id или имени файла сценария
    [switch]$WithDeps,           # добавить к -Only сценарии, от которых они зависят (@after)
    [string[]]$Recreate = @(),   # ключи баз, которые пересоздать из cf перед прогоном; all — все базы конфига
    [string[]]$Init = @(),       # ключи уже созданных баз: только первоначальное заполнение; all — все
    [string[]]$FromEtalon = @(), # эталоны (раздел etalons конфига): загрузить базы из dt перед прогоном
    [string[]]$SaveEtalon = @(), # эталоны: после прогона выгрузить их базы в dt
    [string]$Label = '',         # имя прогона; по умолчанию дата и время
    [switch]$List                # показать порядок сценариев и выйти
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Utf8Bom = New-Object Text.UTF8Encoding $true
$Utf8 = New-Object Text.UTF8Encoding $false
$Epf = Join-Path $PSScriptRoot 'РегрессСценарий.epf'
$InitCode = Join-Path $PSScriptRoot 'init-update.bsl'

#region Конфиг

$ConfigPath = (Resolve-Path $Config).Path
$ConfigDir = Split-Path $ConfigPath
$Cfg = [IO.File]::ReadAllText($ConfigPath, [Text.Encoding]::UTF8) | ConvertFrom-Json

# Подстановки в строках конфига: {configDir}, {outDir}, {env:ИМЯ}; относительные пути «..» схлопываются.
function Expand-ConfigValue([string]$Value) {
    if ($null -eq $Value) { return $null }
    $v = $Value.Replace('{configDir}', $ConfigDir)
    if ($script:OutDir) { $v = $v.Replace('{outDir}', $script:OutDir) }
    $v = [regex]::Replace($v, '\{env:([^}]+)\}', { param($m) [Environment]::GetEnvironmentVariable($m.Groups[1].Value) })
    if ($v -match '^[A-Za-z]:\\|^\\\\') { $v = [IO.Path]::GetFullPath($v) }
    return $v
}

$script:OutDir = $null
$script:OutDir = Expand-ConfigValue $Cfg.outDir
$PlatformBin = Expand-ConfigValue $Cfg.platform
$Server = $Cfg.server
$ScenarioDir = Expand-ConfigValue $Cfg.scenarios
$DefaultTimeout = if ($Cfg.timeoutSec) { [int]$Cfg.timeoutSec } else { 900 }
$Bases = @{}
foreach ($p in $Cfg.bases.PSObject.Properties) { $Bases[$p.Name] = $p.Value }
foreach ($need in 'platform', 'server', 'outDir', 'scenarios', 'bases') {
    if (-not $Cfg.$need) { throw "В конфиге нет поля $need" }
}
$EtalonDir = Expand-ConfigValue $(if ($Cfg.etalonDir) { $Cfg.etalonDir } else { '{outDir}\etalons' })
$ExchangeDir = if ($Cfg.params -and $Cfg.params.КаталогОбмена) { Expand-ConfigValue $Cfg.params.КаталогОбмена } else { $null }
$Etalons = @{}
if ($Cfg.etalons) { foreach ($p in $Cfg.etalons.PSObject.Properties) { $Etalons[$p.Name] = $p.Value } }
foreach ($name in @($FromEtalon) + @($SaveEtalon)) {
    if (-not $Etalons.ContainsKey($name)) { throw "Эталона $name нет в разделе etalons конфига" }
}

#endregion

#region Сценарии

function Read-Scenario([IO.FileInfo]$File) {
    $s = [ordered]@{ id = $File.BaseName; base = ''; after = @(); variants = ''; risks = ''; step = ''; timeout = $DefaultTimeout; title = ''; file = $File.FullName }
    foreach ($line in [IO.File]::ReadAllLines($File.FullName, [Text.Encoding]::UTF8)) {
        $t = $line.Trim([char]0xFEFF, ' ', "`t")
        if ($t -eq '') { continue }
        if (-not $t.StartsWith('//')) { break }
        if ($t -match '^//\s*@(\w+)\s+(.*?)\s*$') {
            $key = $Matches[1]; $val = $Matches[2]
            switch ($key) {
                'after'   { $s.after = @($val -split '[,;\s]+' | Where-Object { $_ }) }
                'timeout' { $s.timeout = [int]$val }
                default   { $s[$key] = $val }
            }
        } elseif (-not $s.title -and $t -match '^//\s*(.+)$') { $s.title = $Matches[1] }
    }
    if (-not $s.base) { throw "Сценарий $($File.Name): нет строки // @base" }
    if (-not $Bases.ContainsKey($s.base)) { throw "Сценарий $($File.Name): база '$($s.base)' не описана в конфиге" }
    return [pscustomobject]$s
}

function Get-ScenarioOrder($All) {
    $byId = @{}
    foreach ($s in $All) {
        if ($byId.ContainsKey($s.id)) { throw "Повтор @id $($s.id): $($byId[$s.id].file) и $($s.file)" }
        $byId[$s.id] = $s
    }
    # Сценарии, которые уже выполнены в загруженном эталоне (его поле built), не повторяются
    $done = @($FromEtalon | ForEach-Object { $Etalons[$_].built } | Where-Object { $_ })
    function Test-Done($Id) { foreach ($re in $done) { if ($Id -match $re) { return $true } }; return $false }
    $chosen = @{}
    foreach ($s in $All) {
        if (Test-Done $s.id) { continue }
        if (-not $Only -or $s.id -match $Only -or [IO.Path]::GetFileName($s.file) -match $Only) { $chosen[$s.id] = $true }
    }
    if ($WithDeps) {
        $queue = New-Object Collections.Queue; $chosen.Keys | ForEach-Object { $queue.Enqueue($_) }
        while ($queue.Count) {
            foreach ($d in $byId[$queue.Dequeue()].after) {
                if (-not $byId.ContainsKey($d)) { throw "Зависимость $d не найдена среди сценариев" }
                if (Test-Done $d) { continue }
                if (-not $chosen.ContainsKey($d)) { $chosen[$d] = $true; $queue.Enqueue($d) }
            }
        }
    }
    # Топологическая сортировка; при равенстве — по пути файла (папки «основы» называть так, чтобы шли первыми)
    $order = New-Object Collections.ArrayList; $state = @{}
    function Visit($id, $path) {
        if ($state[$id] -eq 2) { return }
        if ($state[$id] -eq 1) { throw "Цикл зависимостей: $path -> $id" }
        $state[$id] = 1
        foreach ($d in $byId[$id].after) { if ($chosen.ContainsKey($d)) { Visit $d "$path -> $id" } }
        $state[$id] = 2; [void]$order.Add($byId[$id])
    }
    foreach ($s in ($All | Sort-Object file)) { if ($chosen.ContainsKey($s.id)) { Visit $s.id '' } }
    return $order
}

#endregion

#region Базы

$Rac = Join-Path $PlatformBin 'rac.exe'

function Get-Cluster { (& $Rac cluster list | Select-String '^cluster\s*:\s*(\S+)').Matches[0].Groups[1].Value }

function Get-InfobaseId($Cluster, $Name) {
    $id = $null
    foreach ($line in (& $Rac infobase summary list --cluster=$Cluster)) {
        if ($line -match '^infobase\s*:\s*(\S+)') { $id = $Matches[1] }
        elseif ($line -match "^name\s*:\s*$([regex]::Escape($Name))\s*$") { return $id }
    }
    return $null
}

function Invoke-Code($Key, $CodeFile, $OutFile, $Params, $TimeoutSec) {
    $b = $Bases[$Key]
    $jobDir = Join-Path (Split-Path $OutFile) 'jobs'
    New-Item -ItemType Directory -Force $jobDir | Out-Null
    $job = Join-Path $jobDir ([IO.Path]::GetFileNameWithoutExtension($OutFile) + '.json')
    $data = [ordered]@{ Код = $CodeFile; Выход = $OutFile; Параметры = $Params }
    [IO.File]::WriteAllText($job, ($data | ConvertTo-Json -Depth 6), $Utf8)
    if (Test-Path $OutFile) { Remove-Item $OutFile }
    if (Test-Path "$job.log") { Remove-Item "$job.log" }
    $a = 'ENTERPRISE /S "' + $Server + '\' + $b.infobase + '"'
    $tail = ' /Execute "' + $Epf + '" /C "' + $job + '" /DisableStartupDialogs /DisableStartupMessages /Out "' + $job + '.log"'
    $auth = if ($b.user) { ' /N "' + $b.user + '" /P "' + $b.password + '"' } else { '' }
    # У пользователя с защитой от опасных действий /Execute внешней обработки молча не выполняется (висит) — снимаем защиту на сеанс
    if ($auth) { $auth += ' /DisableUnsafeActionProtection ".*"' }
    $p = Start-Process (Join-Path $PlatformBin '1cv8c.exe') -ArgumentList ($a + $auth + $tail) -PassThru
    # Пользователь задан в конфиге, а в базе пользователей ещё нет (их создаёт сценарий основы) — повтор без /N
    if ($auth -and $p.WaitForExit($TimeoutSec * 1000) -and -not (Test-Path $OutFile) -and (Test-Path "$job.log") -and
        ((Get-Content "$job.log" -Raw) -match 'не идентифицирован|not identified')) {
        $p = Start-Process (Join-Path $PlatformBin '1cv8c.exe') -ArgumentList ($a + $tail) -PassThru
    }
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
        Stop-Process -Id $p.Id -Force
        Add-Content $OutFile "END   ERROR TIMEOUT $TimeoutSec с" -Encoding UTF8
    } elseif (-not (Test-Path $OutFile)) {
        $log = if (Test-Path "$job.log") { (Get-Content "$job.log" -Raw) -replace '\s+', ' ' } else { '' }
        [IO.File]::WriteAllText($OutFile, "END   ERROR нет итога (код $($p.ExitCode)) $log", $Utf8)
    }
}

function New-Base($Key) {
    $b = $Bases[$Key]
    $name = $b.infobase
    $allowed = if ($Cfg.recreateAllowed) { $Cfg.recreateAllowed } else { '^$' }
    if ($name -notmatch $allowed) { throw "База $name не подходит под recreateAllowed ('$allowed') — пересоздавать её раннеру нельзя" }
    $cf = Expand-ConfigValue $b.cf
    if (-not (Test-Path $cf)) { throw "Нет cf для $Key`: $cf" }
    $cluster = Get-Cluster
    $id = Get-InfobaseId $cluster $name
    if ($id) {
        Write-Host "[$Key] удаляю базу $name"
        foreach ($line in (& $Rac session list --cluster=$cluster --infobase=$id)) {
            if ($line -match '^session\s*:\s*(\S+)') { & $Rac session terminate --cluster=$cluster --session=$($Matches[1]) | Out-Null }
        }
        $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        & $Rac infobase drop --cluster=$cluster --infobase=$id --drop-database 2>&1 | Out-Null
        # в базе есть пользователи (их создала основа) — удалять от имени пользователя из конфига
        if ($LASTEXITCODE -and $b.user) {
            & $Rac infobase drop --cluster=$cluster --infobase=$id --drop-database "--infobase-user=$($b.user)" "--infobase-pwd=$($b.password)" 2>&1 | Out-Null
        }
        $ErrorActionPreference = $eap
        if ($LASTEXITCODE) { throw "rac infobase drop ${name}: код $LASTEXITCODE" }
    }
    Write-Host "[$Key] создаю базу $name ($($Cfg.dbms) $($Cfg.dbServer)), регламентные задания заблокированы"
    & $Rac infobase create --cluster=$cluster --name=$name --create-database `
        --dbms=$($Cfg.dbms) --db-server=$($Cfg.dbServer) --db-name=$name `
        --locale=ru_RU --license-distribution=allow --scheduled-jobs-deny=on | Out-Null
    if ($LASTEXITCODE) { throw "rac infobase create ${name}: код $LASTEXITCODE" }
    $log = Join-Path $script:RunDir "load-$Key.log"
    Write-Host "[$Key] загружаю $cf"
    $a = @('DESIGNER', "/S`"$Server\$name`"", "/Out`"$log`"", '/DisableStartupDialogs', "/LoadCfg`"$cf`"", '/UpdateDBCfg')
    $p = Start-Process (Join-Path $PlatformBin '1cv8.exe') -Wait -PassThru -ArgumentList $a
    if ($p.ExitCode) { throw "Конфигуратор ${name}: код $($p.ExitCode), лог $log" }
    if ($Cfg.listFolder) { Add-BaseToList $name ($(if ($b.title) { $b.title } else { $name })) $Cfg.listFolder }
    Initialize-Base $Key
}

# Первоначальное заполнение; в новой базе может идти фоновое заполнение — тогда повтор
function Initialize-Base($Key) {
    $out = Join-Path $script:RunDir "_init-$Key.out.txt"
    for ($i = 1; $i -le 4; $i++) {
        Invoke-Code $Key $InitCode $out (Get-Params $Key "_init-$Key") 1800
        $text = [IO.File]::ReadAllText($out, [Text.Encoding]::UTF8)
        if ($text -match '(?m)^END\s+DONE' -and $text -notmatch '(?m)^FAIL') { Write-Host "[$Key] первоначальное заполнение — готово"; return }
        Write-Host "[$Key] первоначальное заполнение, попытка $i — не вышло, жду 60 с"
        Start-Sleep 60
    }
    throw "[$Key] первоначальное заполнение не прошло, см. $out"
}

function Add-BaseToList($Name, $Title, $Folder) {
    $list = "$env:APPDATA\1C\1CEStart\ibases.v8i"
    if (-not (Test-Path $list)) { return }
    $text = [IO.File]::ReadAllText($list)
    if ($text -match "Ref=`"$([regex]::Escape($Name))`"") { return }
    $ver = Split-Path (Split-Path $PlatformBin) -Leaf
    $entry = "[$Title]`r`nConnect=Srvr=`"$Server`";Ref=`"$Name`";`r`nID=$([guid]::NewGuid())`r`nOrderInList=0`r`nFolder=$Folder`r`nOrderInTree=0`r`nExternal=0`r`nClientConnectionSpeed=Normal`r`nApp=Auto`r`nWA=1`r`nVersion=$ver`r`nDefaultApp=ThinClient`r`nDefaultVersion=$ver`r`n"
    if (-not $text.EndsWith("`n")) { $text += "`r`n" }
    [IO.File]::WriteAllText($list, $text + $entry, $Utf8Bom)
    Write-Host "Добавлена в список баз: $Folder / $Title"
}

#endregion

#region Эталоны (базы после основ, сохранённые в dt)

function Stop-BaseSessions($Cluster, $Id) {
    foreach ($line in (& $Rac session list --cluster=$Cluster --infobase=$Id)) {
        if ($line -match '^session\s*:\s*(\S+)') { & $Rac session terminate --cluster=$Cluster --session=$($Matches[1]) | Out-Null }
    }
}

# Конфигуратор с пользователем из конфига; если пользователей в базе нет — повтор без /N
function Invoke-Designer($Key, [string[]]$Command, $Log) {
    $b = $Bases[$Key]
    $a = @('DESIGNER', "/S`"$Server\$($b.infobase)`"", "/Out`"$Log`"", '/DisableStartupDialogs') + $Command
    $auth = if ($b.user) { @("/N`"$($b.user)`"", "/P`"$($b.password)`"") } else { @() }
    $p = Start-Process (Join-Path $PlatformBin '1cv8.exe') -Wait -PassThru -ArgumentList ($a + $auth)
    if ($p.ExitCode -and $auth -and (Test-Path $Log) -and ((Get-Content $Log -Raw) -match 'не идентифицирован|not identified')) {
        $p = Start-Process (Join-Path $PlatformBin '1cv8.exe') -Wait -PassThru -ArgumentList $a
    }
    if ($p.ExitCode) { throw "Конфигуратор $($b.infobase): код $($p.ExitCode), лог $Log" }
}

function Save-Etalon($Name) {
    $e = $Etalons[$Name]
    $dir = Join-Path $EtalonDir $Name
    $tmp = "$dir.new"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $cluster = Get-Cluster
    $meta = [ordered]@{ эталон = $Name; создан = (Get-Date -Format 'yyyy-MM-dd HH:mm'); прогон = $script:RunLabel; базы = [ordered]@{} }
    foreach ($k in $e.bases) {
        $id = Get-InfobaseId $cluster $Bases[$k].infobase
        if (-not $id) { throw "Эталон ${Name}: нет базы $($Bases[$k].infobase)" }
        Stop-BaseSessions $cluster $id
        Write-Host "[$Name] выгружаю $k в dt"
        Invoke-Designer $k @("/DumpIB`"$tmp\$k.dt`"") (Join-Path $script:RunDir "etalon-dump-$k.log")
        $rel = ($results | Where-Object { $_.base -eq $k -and $_.meta } | Select-Object -Last 1).meta
        $meta.базы[$k] = [ordered]@{ infobase = $Bases[$k].infobase; релиз = $rel }
    }
    foreach ($x in @($e.exchange)) {
        if (-not $x -or -not $ExchangeDir) { continue }
        New-Item -ItemType Directory -Force "$tmp\exchange" | Out-Null
        if (Test-Path "$ExchangeDir\$x") { Copy-Item "$ExchangeDir\$x" "$tmp\exchange\$x" -Recurse }
        if (Test-Path "$ExchangeDir\$x-settings.xml") { Copy-Item "$ExchangeDir\$x-settings.xml" "$tmp\exchange\" }
    }
    [IO.File]::WriteAllText("$tmp\etalon.json", ($meta | ConvertTo-Json -Depth 5), $Utf8)
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
    Rename-Item $tmp (Split-Path $dir -Leaf)
    Write-Host "[$Name] эталон сохранён: $dir"
}

function Restore-Etalon($Name) {
    $e = $Etalons[$Name]
    $dir = Join-Path $EtalonDir $Name
    if (-not (Test-Path "$dir\etalon.json")) { throw "Эталон $Name не сохранён ($dir) — сначала -SaveEtalon" }
    $allowed = if ($Cfg.recreateAllowed) { $Cfg.recreateAllowed } else { '^$' }
    $cluster = Get-Cluster
    foreach ($k in $e.bases) {
        $ib = $Bases[$k].infobase
        if ($ib -notmatch $allowed) { throw "База $ib не подходит под recreateAllowed ('$allowed') — загружать в неё эталон нельзя" }
        $id = Get-InfobaseId $cluster $ib
        if ($id) {
            Stop-BaseSessions $cluster $id
        } else {
            Write-Host "[$Name] создаю пустую базу $ib"
            & $Rac infobase create --cluster=$cluster --name=$ib --create-database `
                --dbms=$($Cfg.dbms) --db-server=$($Cfg.dbServer) --db-name=$ib `
                --locale=ru_RU --license-distribution=allow --scheduled-jobs-deny=on | Out-Null
            if ($LASTEXITCODE) { throw "rac infobase create ${ib}: код $LASTEXITCODE" }
            if ($Cfg.listFolder) { Add-BaseToList $ib ($(if ($Bases[$k].title) { $Bases[$k].title } else { $ib })) $Cfg.listFolder }
        }
        Write-Host "[$Name] загружаю $k из dt"
        Invoke-Designer $k @("/RestoreIB`"$dir\$k.dt`"") (Join-Path $script:RunDir "etalon-restore-$k.log")
    }
    foreach ($x in @($e.exchange)) {
        if (-not $x -or -not $ExchangeDir) { continue }
        if (Test-Path "$ExchangeDir\$x") { Remove-Item "$ExchangeDir\$x" -Recurse -Force }
        if (Test-Path "$dir\exchange\$x") { Copy-Item "$dir\exchange\$x" "$ExchangeDir\$x" -Recurse }
        if (Test-Path "$dir\exchange\$x-settings.xml") { Copy-Item "$dir\exchange\$x-settings.xml" "$ExchangeDir\" -Force }
    }
}

#endregion

#region Прогон

function Get-Params($Key, $ScenarioId) {
    $p = [ordered]@{}
    if ($Cfg.params) { foreach ($x in $Cfg.params.PSObject.Properties) { $p[$x.Name] = Expand-ConfigValue ([string]$x.Value) } }
    $map = [ordered]@{}; foreach ($k in $Bases.Keys) { $map[$k] = $Bases[$k].infobase }
    $p['Сценарий'] = $ScenarioId
    $p['База'] = $Key
    $p['ИмяБазы'] = $Bases[$Key].infobase
    $p['Базы'] = $map
    $p['Прогон'] = $script:RunLabel
    $p['КаталогПрогона'] = $script:RunDir
    return $p
}

function Read-Result($Scenario, $OutFile) {
    $rows = New-Object Collections.ArrayList
    $meta = ''; $end = 'ERROR нет итога'; $seen = @{}
    if (Test-Path $OutFile) {
        foreach ($line in [IO.File]::ReadAllLines($OutFile, [Text.Encoding]::UTF8)) {
            if ($line -match '^META\s+(.*)$') { $meta = $Matches[1] }
            elseif ($line -match '^END\s+(.*)$') { $end = $Matches[1] }
            elseif ($line -match '^(OK|FAIL|INFO)\s+(.*?) \| факт=(.*?)(?: \| ожид=(.*))?$') {
                $check = $Matches[2]
                if ($seen.ContainsKey($check)) { $seen[$check]++; $check = "$check #$($seen[$check])" } else { $seen[$check] = 1 }
                [void]$rows.Add([pscustomobject]@{ scenario = $Scenario.id; base = $Scenario.base; status = $Matches[1]; check = $check
                    fact = $Matches[3]; expected = $Matches[4]; variants = $Scenario.variants; risks = $Scenario.risks })
            }
        }
    }
    $status = if ($end -notmatch '^DONE') { 'ERROR' } elseif ($rows | Where-Object status -eq 'FAIL') { 'FAIL' } else { 'DONE' }
    return [pscustomobject]@{ id = $Scenario.id; base = $Scenario.base; status = $status; end = $end; meta = $meta; rows = $rows }
}

$all = @(Get-ChildItem $ScenarioDir -Recurse -Filter *.bsl | ForEach-Object { Read-Scenario $_ })
$order = @(Get-ScenarioOrder $all)
if ($List) {
    $order | ForEach-Object { '{0,-24} {1,-8} после: {2,-30} {3}' -f $_.id, $_.base, ($_.after -join ','), $_.title }
    return
}

$script:RunLabel = if ($Label) { $Label } else { Get-Date -Format 'yyyy-MM-dd_HHmm' }
$script:RunDir = Join-Path $script:OutDir "runs\$($script:RunLabel)"
New-Item -ItemType Directory -Force $script:RunDir | Out-Null
$started = Get-Date

if ($Recreate -contains 'all') { $Recreate = @($Bases.Keys) }
foreach ($k in $Recreate) {
    if (-not $Bases.ContainsKey($k)) { throw "Нет базы $k в конфиге" }
    New-Base $k
}
foreach ($name in $FromEtalon) { Restore-Etalon $name }
if ($Init -contains 'all') { $Init = @($Bases.Keys) }
foreach ($k in $Init) {
    if (-not $Bases.ContainsKey($k)) { throw "Нет базы $k в конфиге" }
    Initialize-Base $k
}

$results = New-Object Collections.ArrayList; $broken = @{}
foreach ($s in $order) {
    $blocked = @($s.after | Where-Object { $broken.ContainsKey($_) })
    if ($blocked) {
        Write-Host ("SKIP  {0} (не прошло: {1})" -f $s.id, ($blocked -join ', '))
        $broken[$s.id] = $true
        [void]$results.Add([pscustomobject]@{ id = $s.id; base = $s.base; status = 'SKIP'; end = "не прошло: $($blocked -join ', ')"; meta = ''; rows = @() })
        continue
    }
    $safe = $s.id -replace '[\\/:*?"<>|\s]', '_'
    $out = Join-Path $script:RunDir "$safe.out.txt"
    $t0 = Get-Date
    Invoke-Code $s.base $s.file $out (Get-Params $s.base $s.id) $s.timeout
    $r = Read-Result $s $out
    if ($r.status -eq 'ERROR') { $broken[$s.id] = $true }
    [void]$results.Add($r)
    $ok = @($r.rows | Where-Object status -eq 'OK').Count; $fail = @($r.rows | Where-Object status -eq 'FAIL').Count
    Write-Host ("{0,-5} {1} [{2}] OK {3}, FAIL {4}, {5} с{6}" -f $r.status, $s.id, $s.base, $ok, $fail, [int]((Get-Date) - $t0).TotalSeconds,
        $(if ($r.status -eq 'ERROR') { " — $($r.end)" } else { '' }))
}

# Эталон сохраняется, только если на его базах всё прошло: иначе в dt попала бы недоделанная основа
foreach ($name in $SaveEtalon) {
    $bad = @($results | Where-Object { $_.base -in $Etalons[$name].bases -and $_.status -ne 'DONE' })
    if ($bad) { Write-Host "[$name] эталон НЕ сохранён — не прошло: $(($bad | ForEach-Object id) -join ', ')"; continue }
    Save-Etalon $name
}

#endregion

#region Отчёт

$tsv = New-Object Text.StringBuilder
[void]$tsv.AppendLine("scenario`tbase`tstatus`tcheck`tfact`texpected`tvariants`trisks")
foreach ($r in $results) {
    [void]$tsv.AppendLine("$($r.id)`t$($r.base)`t_SCENARIO`t_status`t$($r.status)`t`t`t")
    if ($r.meta) { [void]$tsv.AppendLine("$($r.id)`t$($r.base)`t_SCENARIO`t_release`t$($r.meta)`t`t`t") }
    foreach ($x in $r.rows) {
        [void]$tsv.AppendLine(($x.scenario, $x.base, $x.status, $x.check, $x.fact, $x.expected, $x.variants, $x.risks) -join "`t")
    }
}
[IO.File]::WriteAllText((Join-Path $script:RunDir 'results.tsv'), $tsv.ToString(), $Utf8Bom)

$md = New-Object Text.StringBuilder
[void]$md.AppendLine("# Прогон регресса $($script:RunLabel)")
[void]$md.AppendLine('')
[void]$md.AppendLine("Конфиг: $ConfigPath; начало $($started.ToString('dd.MM.yyyy HH:mm')), длительность $([int]((Get-Date) - $started).TotalMinutes) мин; пересозданы: $(if ($Recreate) { $Recreate -join ', ' } else { 'нет' }); из эталона: $(if ($FromEtalon) { $FromEtalon -join ', ' } else { 'нет' }).")
[void]$md.AppendLine('')
[void]$md.AppendLine('| Сценарий | База | Релиз | Итог | OK | FAIL | INFO |')
[void]$md.AppendLine('|---|---|---|---|---|---|---|')
foreach ($r in $results) {
    $c = { param($st) @($r.rows | Where-Object status -eq $st).Count }
    [void]$md.AppendLine("| $($r.id) | $($r.base) | $($r.meta) | $($r.status) | $(& $c 'OK') | $(& $c 'FAIL') | $(& $c 'INFO') |")
}
$fails = @($results | ForEach-Object { $_.rows } | Where-Object status -eq 'FAIL')
$errs = @($results | Where-Object { $_.status -in 'ERROR', 'SKIP' })
if ($fails -or $errs) {
    [void]$md.AppendLine(''); [void]$md.AppendLine('## Не прошло'); [void]$md.AppendLine('')
    foreach ($r in $errs) { [void]$md.AppendLine("- **$($r.id)** — $($r.status): $($r.end)") }
    foreach ($x in $fails) { [void]$md.AppendLine("- $($x.scenario) · $($x.check): факт ``$($x.fact)``, ожид ``$($x.expected)``") }
}
[IO.File]::WriteAllText((Join-Path $script:RunDir 'summary.md'), $md.ToString(), $Utf8Bom)

$tot = @{}; foreach ($r in $results) { $tot[$r.status] = 1 + [int]$tot[$r.status] }
Write-Host ("Итог: " + (($tot.Keys | Sort-Object | ForEach-Object { "$_ $($tot[$_])" }) -join ', ') + " — $($script:RunDir)")

#endregion
