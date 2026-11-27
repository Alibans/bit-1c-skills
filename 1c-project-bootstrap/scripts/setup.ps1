<#
.SYNOPSIS
  Создаёт проект для работы с одной базой 1С: папку проекта, секреты подключения, настройки Toolkit, реестр баз,
  копию MCP Toolkit, CLAUDE.md, .gitignore. Пароли и токен лежат только в <проект>\.claude\.secrets\ (в git не попадают).

.DESCRIPTION
  Обычно скрипт запускает Claude по сообщению пользователя (база, логин, пароль, порт, токен). Все параметры можно передать
  в командной строке; без -NonInteractive недостающее скрипт спросит сам. Повторный запуск обновляет существующий проект.

.EXAMPLE
  setup.ps1 -ProjectDir D:\Claude\test -Alias test -BaseType file -FilePath D:\bases\test -UserName Администратор -Password 123456 -ToolkitPort 6003 -ToolkitToken abc -NonInteractive
  setup.ps1 -ProjectDir D:\Claude\erp -Alias erp -BaseType server -Server srv01 -InfoBaseRef erp_test -UserName Администратор -Password 123456 -ToolkitPort 6004 -ToolkitToken abc -NonInteractive
#>
param(
	[string]$ProjectDir,
	[string]$Alias,
	[ValidateSet('server', 'file', '')][string]$BaseType = '',
	[string]$Server = 'localhost',
	[string]$InfoBaseRef,
	[string]$FilePath,
	[string]$UserName,
	[string]$Password,
	[int]$ToolkitPort = 0,
	[string]$ToolkitToken,
	[switch]$DisableUnsafeProtection,
	[switch]$SkipConf,
	[switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$skillDir = Split-Path -Parent $PSScriptRoot

function Ask([string]$Prompt, [string]$Default = '') {
	if ($NonInteractive) { return $Default }
	$suffix = if ($Default) { " [$Default]" } else { '' }
	$a = Read-Host "$Prompt$suffix"
	if ([string]::IsNullOrWhiteSpace($a)) { return $Default }
	return $a.Trim()
}

function AskSecret([string]$Prompt) {
	if ($NonInteractive) { return '' }
	$s = Read-Host $Prompt -AsSecureString
	$b = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($s)
	try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) } finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

function Save-Json([string]$Path, $Object) {
	$dir = Split-Path -Parent $Path
	if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
	[System.IO.File]::WriteAllText($Path, ($Object | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding($false)))
}

Write-Output '=== Создание проекта для работы с базой 1С ==='

# 1. Параметры базы
if (-not $Alias) { $Alias = Ask 'Короткое имя базы (латиницей, например test)' 'dev' }
if (-not $BaseType) {
	$t = Ask 'Тип базы: 1 - клиент-серверная, 2 - файловая' '1'
	$BaseType = if ($t -eq '2') { 'file' } else { 'server' }
}
if ($BaseType -eq 'server') {
	if (-not $NonInteractive) { $Server = Ask 'Сервер 1С' $Server }
	if (-not $InfoBaseRef) { $InfoBaseRef = Ask 'Имя базы на сервере (Ref)' '' }
	if (-not $InfoBaseRef) { Write-Error 'Не указано имя базы на сервере.'; exit 2 }
} else {
	if (-not $FilePath) { $FilePath = Ask 'Путь к каталогу файловой базы' '' }
	if (-not $FilePath) { Write-Error 'Не указан путь к базе.'; exit 2 }
}
if (-not $UserName) { $UserName = Ask 'Пользователь базы' 'Администратор' }
if (-not $Password -and -not $NonInteractive) { $Password = AskSecret 'Пароль пользователя базы (Enter - пустой)' }
if ($ToolkitPort -le 0) { $ToolkitPort = [int](Ask 'Порт MCP Toolkit (у каждой одновременно открытой базы свой)' '6003') }
if (-not $PSBoundParameters.ContainsKey('ToolkitToken')) { $ToolkitToken = Ask 'Токен доступа MCP Toolkit' '' }

# 2. Папка проекта
if (-not $ProjectDir) { $ProjectDir = Ask 'Папка проекта' (Join-Path (Get-Location).Path $Alias) }
$root = $ProjectDir
foreach ($d in @('', '.claude', '.claude\.secrets', 'tools', 'docs')) {
	$p = if ($d) { Join-Path $root $d } else { $root }
	if (-not (Test-Path $p)) { New-Item -ItemType Directory -Force $p | Out-Null }
}
Write-Output "[OK] Папка проекта: $root"
$secretsDir = Join-Path $root '.claude\.secrets'

# 3. Платформа 1С
$v8 = $null
foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
	if (-not $pf) { continue }
	$found = Get-ChildItem (Join-Path $pf '1cv8') -Directory -ErrorAction SilentlyContinue |
		Where-Object { $_.Name -match '^8\.3\.\d+\.\d+$' -and (Test-Path (Join-Path $_.FullName 'bin\1cv8.exe')) } |
		Sort-Object { [version]$_.Name } -Descending | Select-Object -First 1
	if ($found) { $v8 = Join-Path $found.FullName 'bin'; break }
}
if ($v8) { Write-Output "[OK] Платформа 1С: $v8" } else { Write-Output '[!] Платформа 1С 8.3 не найдена: пакетные команды (выгрузка, загрузка) работать не будут.' }
if ($root -match '[^\u0000-\u007F]') {
	Write-Output '[i] В пути к проекту есть не-ASCII символы (например, кириллица). Если пакетная команда Конфигуратора жалуется на неидентифицированного пользователя, проверьте кириллицу в аргументах; выгрузки держите в служебной папке вне репозитория проекта.'
}

# 4. Секреты подключения
$db = [ordered]@{ type = $BaseType }
if ($BaseType -eq 'server') { $db.server = $Server; $db.ref = $InfoBaseRef } else { $db.path = $FilePath }
$db.username = $UserName
$db.password = [string]$Password
$dbFile = Join-Path $secretsDir "db_$Alias.json"
Save-Json $dbFile $db
Write-Output "[OK] Подключение к базе сохранено в $secretsDir (пароль не выводится)"

# 5. Реестр баз для скиллов: без пароля
$regPath = Join-Path $root '.v8-project.json'
$reg = $null
if (Test-Path $regPath) { try { $reg = Get-Content $regPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $reg = $null } }
if (-not $reg) { $reg = [pscustomobject]@{ databases = @() } }
$entry = [ordered]@{ id = $Alias; name = $Alias; type = $BaseType }
if ($BaseType -eq 'server') { $entry.server = $Server; $entry.ref = $InfoBaseRef } else { $entry.path = $FilePath }
$entry.user = $UserName
$entry.aliases = @($Alias)
$others = @(@($reg.databases) | Where-Object { $_ -and $_.id -ne $Alias })
$reg | Add-Member -NotePropertyName databases -NotePropertyValue (@($others) + @([pscustomobject]$entry)) -Force
if ($v8) { $reg | Add-Member -NotePropertyName v8path -NotePropertyValue $v8 -Force }
if (-not $reg.default) { $reg | Add-Member -NotePropertyName default -NotePropertyValue $Alias -Force }
Save-Json $regPath $reg
Write-Output '[OK] Реестр баз для скиллов обновлён (.v8-project.json, без пароля)'

# Настройки Toolkit: у каждой базы свой файл toolkit_<имя>.json; toolkit.json — у базы по умолчанию (первой в проекте).
$tkSettings = [ordered]@{ port = $ToolkitPort; token = [string]$ToolkitToken; channel = 'default' }
Save-Json (Join-Path $secretsDir "toolkit_$Alias.json") $tkSettings
if ($reg.default -eq $Alias) {
	Save-Json (Join-Path $secretsDir 'toolkit.json') $tkSettings
	Write-Output "[OK] Настройки Toolkit (порт $ToolkitPort) сохранены: база по умолчанию"
} else {
	Write-Output "[OK] Настройки Toolkit (порт $ToolkitPort) сохранены для дополнительной базы: вызывать с ключом -Base $Alias"
}

# 6. Toolkit, CLAUDE.md, .gitignore, разрешения проекта
$epfSrc = Join-Path $skillDir 'assets\MCP_Toolkit.epf'
$epfDst = Join-Path $root 'tools\MCP_Toolkit.epf'
if (Test-Path $epfSrc) {
	if (-not (Test-Path $epfDst)) { Copy-Item $epfSrc $epfDst; Write-Output "[OK] Копия MCP Toolkit: $epfDst (открывайте обработку всегда отсюда)" }
	else { Write-Output "[OK] Копия MCP Toolkit уже есть: $epfDst" }
} else { Write-Output '[!] В скилле нет assets\MCP_Toolkit.epf: положите обработку в папку tools проекта вручную.' }

$claudeMd = Join-Path $root 'CLAUDE.md'
$mark = '`' + $Alias + '`'
if ((Test-Path $claudeMd) -and -not ([System.IO.File]::ReadAllText($claudeMd, [System.Text.Encoding]::UTF8).Contains($mark))) {
	$extra = "`n## Дополнительная база: $mark`n`n- Подключение: ``.claude/.secrets/db_$Alias.json``, MCP Toolkit: порт $ToolkitPort`n- Обращаться к ней: ``toolkit.ps1 -Base $Alias`` (без ключа скрипт работает с базой по умолчанию)`n"
	[System.IO.File]::AppendAllText($claudeMd, $extra, (New-Object System.Text.UTF8Encoding($false)))
	Write-Output "[OK] В CLAUDE.md добавлено описание дополнительной базы $Alias"
}
elseif (-not (Test-Path $claudeMd)) {
	$tpl = [System.IO.File]::ReadAllText((Join-Path $skillDir 'templates\CLAUDE.md'), [System.Text.Encoding]::UTF8)
	$baseInfo = "`n## База этого проекта`n`n- Имя: ``$Alias`` (данные подключения: ``.claude/.secrets/db_$Alias.json``)`n- Тип: $(if ($BaseType -eq 'server') { "клиент-серверная, сервер $Server, база $InfoBaseRef" } else { "файловая, каталог $FilePath" })`n- MCP Toolkit: порт $ToolkitPort, обработка ``tools/MCP_Toolkit.epf`` (открывать всегда из этой папки)`n"
	[System.IO.File]::WriteAllText($claudeMd, $tpl.TrimEnd() + "`n" + $baseInfo, (New-Object System.Text.UTF8Encoding($false)))
	Write-Output '[OK] Создан CLAUDE.md проекта'
} else { Write-Output '[OK] CLAUDE.md уже есть, не изменялся' }

$gi = Join-Path $root '.gitignore'
if (-not (Test-Path $gi)) { Copy-Item (Join-Path $skillDir 'templates\gitignore.txt') $gi; Write-Output '[OK] Создан .gitignore (секреты в git не попадут)' }

$st = Join-Path $root '.claude\settings.json'
if (-not (Test-Path $st)) {
	Save-Json $st ([ordered]@{ permissions = [ordered]@{ deny = @('Read(./.claude/.secrets/**)') } })
	Write-Output '[OK] Создан .claude\settings.json (запрет читать секреты инструментом Read)'
}
Write-Output ''

# 7. Защита от опасных действий (окно при автоперезапуске сеанса)
if (-not $SkipConf) {
	$conf = Join-Path $env:ProgramFiles '1cv8\conf\conf.cfg'
	$line = 'DisableUnsafeActionProtection=.*'
	$has = (Test-Path $conf) -and ((Get-Content $conf -ErrorAction SilentlyContinue) -contains $line)
	if ($has) {
		Write-Output '[OK] В conf.cfg уже отключена защита от опасных действий: автоперезапуск сеанса пройдёт без окна безопасности.'
	} else {
		Write-Output "[!] В $conf нет строки $line. Без неё при автоперезапуске сеанса 1С показывает окно ""Предупреждение безопасности""."
		Write-Output '    Строка отключает эту защиту для ВСЕХ баз на компьютере: внешние обработки из чужих источников откроются без предупреждения.'
		$do = $DisableUnsafeProtection.IsPresent
		if (-not $do -and -not $NonInteractive) { $do = ((Ask 'Добавить строку в conf.cfg? (y/N)' 'N') -match '^[YyДд]') }
		if ($do) {
			try { Add-Content -Path $conf -Value $line -Encoding ASCII; Write-Output "[OK] Строка добавлена. Перезапустите 1С, чтобы настройка вступила в силу." }
			catch { Write-Output "[!] Не хватает прав на запись в $conf. Добавьте строку вручную от имени администратора." }
		} else { Write-Output '    Пропущено: добавьте строку сами позже (нужны права администратора).' }
	}
	Write-Output ''
}

# 8. Проверка связи
$health = ''
try { $health = & curl.exe -sS --noproxy localhost "http://localhost:$ToolkitPort/health" --max-time 5 2>$null } catch { }
if ($health) { Write-Output "[OK] MCP Toolkit отвечает на порту ${ToolkitPort}: $($health -replace '\s+', ' ')" }
else { Write-Output "[i] MCP Toolkit не отвечает на порту ${ToolkitPort}: обработка ещё не запущена. Откройте tools\MCP_Toolkit.epf в базе, включите сервер на этом порту и проверьте: toolkit.ps1 -Action health" }
Write-Output ''
Write-Output "Готово. Откройте папку проекта в VS Code: File -> Open Folder -> $root"