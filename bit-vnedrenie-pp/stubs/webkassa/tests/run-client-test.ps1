# Клиентский тест эмулятора: тонкий клиент открывает BIT_ТестЭмулятораНаКлиенте.epf, тот шлёт запросы через
# ИнтеграцияWebKassaКлиент и метод драйвера Webkassa (как РМК), пишет итог в файл и закрывается.
# Пример: .\run-client-test.ps1 -InfoBase my_test_r23. Перед этим в базе должна быть настроена тестовая касса.
param(
    [Parameter(Mandatory)][string]$InfoBase,
    [string]$Server = 'localhost',
    [string]$Platform = 'C:\Program Files\1cv8\8.3.27.2214\bin\1cv8c.exe',
    [int]$TimeoutSec = 900
)
$epf = Join-Path $PSScriptRoot 'BIT_ТестЭмулятораНаКлиенте.epf'
$out = Join-Path $env:TEMP "bit-webkassa-client-$InfoBase.txt"; if (Test-Path $out) { Remove-Item $out }
$a = 'ENTERPRISE /S "' + $Server + '\' + $InfoBase + '" /Execute "' + $epf + '" /C "' + $out + '" /DisableStartupDialogs /DisableStartupMessages'
$p = Start-Process $Platform -ArgumentList $a -PassThru
if (-not $p.WaitForExit($TimeoutSec * 1000)) { Stop-Process -Id $p.Id -Force; 'TIMEOUT'; exit 2 }
if (Test-Path $out) { Get-Content $out -Raw -Encoding UTF8 } else { "NO OUTPUT (exit $($p.ExitCode))" }