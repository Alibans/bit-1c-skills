# Прогон проверки эмулятора: prep-<K>.bsl + <скрипт>.bsl → временный файл, запуск в базе через scripts\run-code.ps1 скилла.
# Скрипты: emulator-test (настройка кассы + цикл смены), print-test (типовая печать чеков и X/Z из ответов эмулятора),
# mock-test (HTTP-заглушка mock\webkassa-mock.ps1 на порту 8587 должна быть запущена).
# Пример: .\run-test.ps1 -Target R23 -InfoBase my_test_r23 [-Script print-test]. Target UNF = тот же prep, что R30.
param(
    [Parameter(Mandatory)][ValidateSet('R23', 'R30', 'UNF', 'UT', 'BK', 'RMK')][string]$Target,
    [Parameter(Mandatory)][string]$InfoBase,
    [string]$Script = 'emulator-test',
    [string]$Server = 'localhost',
    [string]$Platform = 'C:\Program Files\1cv8\8.3.27.2214\bin\1cv8c.exe'
)
$ErrorActionPreference = 'Stop'
$rc = Join-Path $PSScriptRoot '..\..\..\scripts\run-code.ps1'
$tmp = Join-Path $env:TEMP 'bit-webkassa-tests'; New-Item -ItemType Directory -Force $tmp | Out-Null
$prepK = $Target; if ($Target -eq 'UNF') { $prepK = 'R30' }
$text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot "prep-$prepK.bsl"), [Text.Encoding]::UTF8) + "`r`n" +
        [IO.File]::ReadAllText((Join-Path $PSScriptRoot "$Script.bsl"), [Text.Encoding]::UTF8)
$f = Join-Path $tmp "$Script-$InfoBase.bsl"
[IO.File]::WriteAllText($f, $text, (New-Object Text.UTF8Encoding $true))
& $rc -CodeFile $f -Server $Server -Base $InfoBase -Platform $Platform -TimeoutSec 1200