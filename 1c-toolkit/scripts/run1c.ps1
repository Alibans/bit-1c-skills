# Выполняет код 1С в базе отдельным сеансом тонкого клиента — когда нужно ЗАПИСАТЬ данные (Toolkit запись блокирует).
# Код — файл .bsl по правилам Toolkit: итог в переменную Результат, без процедур и Возврат. Ответ печатается в консоль.
# Обработка assets\run1c\run1c.epf (исходники рядом, src) читает %TEMP%\run1c\code.bsl, выполняет его на сервере,
# пишет Результат в %TEMP%\run1c\result.txt и закрывает сеанс.
# Пример: run1c.ps1 -Base 'localhost\KazGyu' -User ADMINB -PasswordFile '.claude\.secrets\pwd.txt' -CodeFile code.bsl
#         run1c.ps1 -Base 'File=D:\Bases\demo' -User Админ -CodeFile code.bsl
# Только копии баз и только с разрешения Михаила (скилл 1c-workplace).
param(
    [Parameter(Mandatory)][string]$Base,       # 'сервер\база' или 'File=путь'
    [string]$User = '',
    [string]$PasswordFile = '',                 # первая строка файла — пароль; пароль в командной строке не передаём
    [Parameter(Mandatory)][string]$CodeFile,
    [int]$Minutes = 20,
    [string]$Platform = ''                      # путь к 1cv8c.exe; по умолчанию — самая новая установленная
)
$ErrorActionPreference = 'Stop'
if (-not $Platform) {
    $Platform = Get-ChildItem 'C:\Program Files\1cv8\*\bin\1cv8c.exe' | Sort-Object { [version]($_.Directory.Parent.Name) } -Descending | Select-Object -First 1 -ExpandProperty FullName
}
$epf = Join-Path $PSScriptRoot '..\assets\run1c\run1c.epf' | Resolve-Path
$dir = Join-Path $env:TEMP 'run1c'
New-Item -ItemType Directory -Force $dir | Out-Null
[IO.File]::WriteAllText("$dir\code.bsl", [IO.File]::ReadAllText((Resolve-Path $CodeFile), [Text.Encoding]::UTF8), (New-Object Text.UTF8Encoding $true))
Remove-Item "$dir\result.txt" -ErrorAction SilentlyContinue
$conn = if ($Base -like 'File=*') { "/F `"$($Base.Substring(5))`"" } else { "/S `"$Base`"" }
$auth = ''
if ($User) { $auth = "/N `"$User`""; if ($PasswordFile) { $auth += " /P `"$((Get-Content $PasswordFile -TotalCount 1).Trim())`"" } }
$p = Start-Process $Platform -ArgumentList "ENTERPRISE $conn $auth /Execute `"$epf`" /DisableStartupDialogs /DisableStartupMessages /Out `"$dir\client.log`"" -PassThru
if (-not $p.WaitForExit($Minutes * 60000)) { Stop-Process -Id $p.Id -Force; 'таймаут' }
if (Test-Path "$dir\result.txt") { Get-Content "$dir\result.txt" -Encoding UTF8 } else { 'нет result.txt'; Get-Content "$dir\client.log" -ErrorAction SilentlyContinue }