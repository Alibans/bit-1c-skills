<#
.SYNOPSIS
  Обёртка над REST API обработки MCP Toolkit: проверка связи, выполнение кода 1С, запросы, перезапуск сеанса.
  Порт, токен и канал берутся из .claude/.secrets/toolkit.json в папке проекта (создаётся скиллом 1c-project-bootstrap), в командной строке их указывать не нужно.
  Запускать из папки проекта или из любой её подпапки.

.EXAMPLE
  toolkit.ps1 -Action health
  toolkit.ps1 -Action code -Code 'Результат = ТекущаяДата();'
  toolkit.ps1 -Action code -CodeFile C:\1c_src\_work\test.bsl
  toolkit.ps1 -Action query -Query 'ВЫБРАТЬ ПЕРВЫЕ 5 Наименование ИЗ Справочник.Контрагенты' -Limit 5
  toolkit.ps1 -Action restart
  toolkit.ps1 -Action health -Base manager     (вторая база проекта: файл .claude/.secrets/toolkit_manager.json)
  toolkit.ps1 -Action call -Endpoint get_metadata -Json '{"meta_type":"Документ","name_mask":"реализ"}'

.NOTES
  Кавычки внутри -Code и -Query теряются при передаче в powershell.exe (Windows PowerShell 5.1). Если в коде или запросе есть
  двойные кавычки, сохраните текст во временный файл и используйте -CodeFile. Текст запроса внутри кода 1С пишите в одну строку.
#>
param(
	[Parameter(Mandatory = $true)][ValidateSet('health', 'code', 'query', 'restart', 'call')][string]$Action,
	[string]$Code,
	[string]$CodeFile,
	[ValidateSet('server', 'client')][string]$Context = 'server',
	[string]$Query,
	[int]$Limit = 100,
	[string]$Endpoint,
	[string]$Json,
	[string]$Base,
	[string]$SecretsFile,
	[int]$TimeoutSec = 200
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if (-not $SecretsFile) {
	# Настройки лежат в папке проекта: ищем .claude\.secrets\toolkit.json (или toolkit_<база>.json при -Base) от текущей папки вверх.
	$fileName = if ($Base) { "toolkit_$Base.json" } else { 'toolkit.json' }
	$dir = (Get-Location).Path
	while ($dir) {
		$candidate = Join-Path $dir ".claude\.secrets\$fileName"
		if (Test-Path $candidate) { $SecretsFile = $candidate; break }
		$parent = Split-Path -Parent $dir
		if (-not $parent -or $parent -eq $dir) { break }
		$dir = $parent
	}
}
if (-not $SecretsFile -or -not (Test-Path $SecretsFile)) {
	Write-Error "Не найден файл настроек Toolkit (.claude\.secrets\$fileName) ни в текущей папке, ни выше. Запустите скрипт из папки проекта, проверьте имя базы в -Base или создайте проект скиллом 1c-project-bootstrap."
	exit 2
}
$cfg = Get-Content $SecretsFile -Raw -Encoding UTF8 | ConvertFrom-Json
$port = if ($cfg.port) { [int]$cfg.port } else { 6003 }
$channel = if ($cfg.channel) { [string]$cfg.channel } else { 'default' }
$token = [string]$cfg.token
$base = "http://localhost:$port"

function Invoke-Toolkit([string]$Path, [string]$Body, [int]$Timeout) {
	$headers = @('-H', 'Content-Type:application/json')
	if ($token) { $headers += @('-H', "Authorization: Bearer $token") }
	$tmp = [System.IO.Path]::GetTempFileName()
	try {
		[System.IO.File]::WriteAllText($tmp, $Body, (New-Object System.Text.UTF8Encoding($false)))
		$out = & curl.exe -sS --noproxy localhost "$base/api/$Path`?channel=$channel" @headers --data-binary "@$tmp" --max-time $Timeout
		return ($out -join "`n")
	}
	finally { Remove-Item $tmp -Force -ErrorAction SilentlyContinue }
}

function Invoke-WithRetry([string]$Path, [string]$Body, [int]$Timeout) {
	# Первый запрос к только что перезапущенному сеансу может не пройти — повторяем один раз.
	$r = Invoke-Toolkit $Path $Body $Timeout
	if ([string]::IsNullOrWhiteSpace($r)) { Start-Sleep -Seconds 4; $r = Invoke-Toolkit $Path $Body $Timeout }
	return $r
}

function Write-Result([string]$r) {
	Write-Output $r
	try { if (($r | ConvertFrom-Json).success -eq $false) { exit 1 } } catch { }
}

switch ($Action) {
	'health' {
		$r = & curl.exe -sS --noproxy localhost "$base/health" --max-time 10
		if ([string]::IsNullOrWhiteSpace($r)) { Write-Error "Toolkit не отвечает на порту $port. Запущена ли обработка MCP Toolkit?"; exit 1 }
		Write-Output $r
	}
	'code' {
		if ($CodeFile) { $Code = [System.IO.File]::ReadAllText($CodeFile, [System.Text.Encoding]::UTF8) }
		if (-not $Code) { Write-Error 'Нужен -Code или -CodeFile.'; exit 2 }
		$body = @{ code = $Code; execution_context = $Context } | ConvertTo-Json -Compress
		Write-Result (Invoke-WithRetry 'execute_code' $body $TimeoutSec)
	}
	'query' {
		if (-not $Query) { Write-Error 'Нужен -Query.'; exit 2 }
		$body = @{ query = $Query; limit = $Limit } | ConvertTo-Json -Compress
		Write-Result (Invoke-WithRetry 'execute_query' $body $TimeoutSec)
	}
	'call' {
		if (-not $Endpoint) { Write-Error 'Нужен -Endpoint (имя метода API, например get_metadata).'; exit 2 }
		if (-not $Json) { $Json = '{}' }
		Write-Result (Invoke-WithRetry $Endpoint $Json $TimeoutSec)
	}
	'restart' {
		$r = Invoke-Toolkit 'restart_1c_session' '{}' $TimeoutSec
		Write-Output $r
		try { $ok = (($r | ConvertFrom-Json).success -eq $true) } catch { $ok = $false }
		if (-not $ok) { exit 1 }
		# Ждём, пока Toolkit в новом сеансе начнёт отвечать.
		$deadline = (Get-Date).AddSeconds(90)
		while ((Get-Date) -lt $deadline) {
			Start-Sleep -Seconds 3
			$h = & curl.exe -sS --noproxy localhost "$base/health" --max-time 5
			if (-not [string]::IsNullOrWhiteSpace($h)) { Write-Output "Сеанс перезапущен, Toolkit отвечает."; exit 0 }
		}
		Write-Error 'Сеанс перезапущен, но Toolkit не ответил за 90 секунд.'
		exit 1
	}
}