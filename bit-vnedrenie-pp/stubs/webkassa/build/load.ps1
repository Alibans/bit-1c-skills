# Загружает расширение из ..\src\<K> в базу на сервере 1С, обновляет её, выгружает .cfe в ..\cfe и проверяет
# применимость и модули. Безопасный режим потом снять: tests\safe-mode-off.bsl (через scripts\run-code.ps1)
# или вручную в списке расширений.
# Пример: .\load.ps1 -Target R23 -InfoBase my_test_r23 [-Server localhost] [-Platform 'C:\Program Files\1cv8\8.3.27.2214\bin']
# Базы — только тестовые / модели.
param(
    [Parameter(Mandatory)][ValidateSet('R23', 'R30', 'UT', 'BK', 'RMK')][string]$Target,
    [Parameter(Mandatory)][string]$InfoBase,
    [string]$Server = 'localhost',
    [string]$Platform = 'C:\Program Files\1cv8\8.3.27.2214\bin',
    [string]$User = '',
    [string]$Password = ''
)
$ErrorActionPreference = 'Stop'
$v8 = Join-Path $Platform '1cv8.exe'
$ext = 'BIT_ЭмуляторWebKassa'
$names = @{ R23 = 'Розница23'; R30 = 'Розница30_УНФ'; UT = 'УТ'; BK = 'БК'; RMK = 'РМК' }
$root = Split-Path $PSScriptRoot
$src = Join-Path $root "src\$Target"
$cfe = Join-Path $root "cfe\${ext}_$($names[$Target]).cfe"
$log = Join-Path $env:TEMP "bit-webkassa-$InfoBase.log"

function Invoke-Designer([string[]]$ArgList) {
    $a = @('DESIGNER', "/S`"$Server\$InfoBase`"", '/DisableStartupDialogs', "/Out`"$log`"")
    if ($User) { $a += @("/N`"$User`"", "/P`"$Password`"") }
    $p = Start-Process $v8 -ArgumentList ($a + $ArgList) -Wait -PassThru
    $text = if (Test-Path $log) { Get-Content $log -Raw -Encoding Default } else { '' }
    Write-Host "  [$($ArgList[0])] код $($p.ExitCode) $text"
    return $p.ExitCode
}

Write-Host "Загрузка $src → $Server\$InfoBase"
if (Invoke-Designer @("/LoadConfigFromFiles`"$src`"", '-Extension', $ext)) { throw 'Загрузка не удалась' }
if (Invoke-Designer @('/UpdateDBCfg', '-Extension', $ext)) { throw 'Обновление не удалось' }
if (Invoke-Designer @("/DumpCfg`"$cfe`"", '-Extension', $ext)) { throw 'Выгрузка .cfe не удалась' }
Write-Host 'Проверка применимости:'; Invoke-Designer @('/CheckCanApplyConfigurationExtensions', '-Extension', $ext) | Out-Null
Write-Host 'Проверка модулей:'; Invoke-Designer @('/CheckConfig', '-ThinClient', '-WebClient', '-Server', '-Extension', $ext) | Out-Null
Write-Host "cfe: $cfe"