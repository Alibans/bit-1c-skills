# Заполнить регламентированный отчёт БК на клиенте и выгрузить ячейки в файл.
# ТОЛЬКО ДЛЯ ТЕСТОВЫХ БАЗ И МОДЕЛЕЙ: каждый запуск сохраняет в базе новый документ «Регламентированный отчёт».
# Пример: .\regl-report.ps1 -Base 'srv\base_test' -Params .\пример-300.txt -Platform '<папка bin платформы>'
param(
    [Parameter(Mandatory)][string]$Base,        # сервер\база или путь к файловой базе
    [Parameter(Mandatory)][string]$Params,      # файл параметров (UTF-8, ключ=значение)
    [Parameter(Mandatory)][string]$Platform,    # папка bin платформы, где лежит 1cv8c.exe
    [string]$User = '',
    [string]$Password = '',
    [string]$Out = '',                          # файл результата; по умолчанию <Params>.out.txt
    [int]$TimeoutSec = 900
)
$epf = Join-Path $PSScriptRoot 'C1_РеглОтчет.epf'
$parFull = (Resolve-Path $Params).Path
if (-not $Out) { $Out = [IO.Path]::ChangeExtension($parFull, '.out.txt') }
if (Test-Path $Out) { Remove-Item $Out }

# Строку «Выход=» подставляем сами, остальное берём из файла как есть
$text = [IO.File]::ReadAllText($parFull, [Text.Encoding]::UTF8) -replace '(?m)^Выход=.*\r?\n?', ''
$text = $text.TrimEnd() + "`r`nВыход=$Out`r`n"
$runPar = Join-Path ([IO.Path]::GetTempPath()) ('regl-' + [guid]::NewGuid().ToString('N') + '.txt')
[IO.File]::WriteAllText($runPar, $text, (New-Object Text.UTF8Encoding $true))

if ($Base -match '^[A-Za-z]:\\|^\\\\') { $conn = '/F "' + $Base + '"' } else { $conn = '/S "' + $Base + '"' }
$auth = ''
if ($User) { $auth = ' /N "' + $User + '" /P "' + $Password + '"' }
$arguments = 'ENTERPRISE ' + $conn + $auth + ' /Execute "' + $epf + '" /C "' + $runPar + '" /DisableStartupDialogs /DisableStartupMessages'

$process = Start-Process (Join-Path $Platform '1cv8c.exe') -ArgumentList $arguments -PassThru
if (-not $process.WaitForExit($TimeoutSec * 1000)) { Stop-Process -Id $process.Id -Force; Remove-Item $runPar; 'TIMEOUT'; exit 2 }
Remove-Item $runPar
if (Test-Path $Out) { Get-Content $Out -Raw -Encoding UTF8 } else { "NO OUTPUT (exit $($process.ExitCode))"; exit 1 }
