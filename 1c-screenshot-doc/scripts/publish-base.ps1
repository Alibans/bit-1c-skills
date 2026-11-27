# Публикация базы проекта в IIS с входом под пользователем из секретов проекта (для съёмки веб-клиентом).
# Данные берутся из <ProjectDir>\.claude\.secrets\db_<Base>.json (server, ref, username, password) - как в shoot.ps1 скилла 1c-bit-extension.
# Пароль в вывод не попадает. Нужны права администратора (VS Code запущен «от имени администратора»).
# Пример: powershell -NoProfile -File publish-base.ps1 -ProjectDir "C:\Projects\Клиент" -Base abonka
param(
    [Parameter(Mandatory)] [string]$ProjectDir,
    [Parameter(Mandatory)] [string]$Base,
    [string]$WsDir = $Base,
    [switch]$Unpublish,
    [switch]$CredentialsOnly   # публикация уже есть (например, из Конфигуратора): только вписать пользователя и включить анонимный вход IIS
)
$ErrorActionPreference = 'Stop'
$admin = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Нужны права администратора: перезапустить VS Code «от имени администратора».' }

$webinst = Get-ChildItem 'C:\Program Files\1cv8\*\bin\webinst.exe' | Sort-Object { [version]$_.Directory.Parent.Name } -ErrorAction SilentlyContinue | Select-Object -Last 1
if (-not $webinst) { throw 'webinst.exe не найден (веб-модуль 1С не установлен).' }
$dir = "C:\inetpub\wwwroot\$WsDir"

if ($Unpublish) {
    & $webinst.FullName -delete -iis -wsdir $WsDir -dir $dir | Out-Null
    Write-Output "Публикация $WsDir снята (код $LASTEXITCODE)"
    return
}

$db = [IO.File]::ReadAllText((Join-Path $ProjectDir ".claude\.secrets\db_$Base.json"), [Text.Encoding]::UTF8) | ConvertFrom-Json
if ($db.server) { $conn = "Srvr=$($db.server);Ref=$($db.ref);" } else { $conn = "File=$($db.path);" }
if ($CredentialsOnly -and (Test-Path (Join-Path $dir 'default.vrd'))) {
    $code = 'публикация не менялась'
} else {
    & $webinst.FullName -publish -iis -wsdir $WsDir -dir $dir -connstr $conn | Out-Null
    $code = $LASTEXITCODE
}
# Вход без окна IIS: анонимная проверка подлинности на приложении (Конфигуратор при публикации может её выключить -> HTTP 401.2).
& "$env:windir\system32\inetsrv\appcmd.exe" set config "Default Web Site/$WsDir" -section:system.webServer/security/authentication/anonymousAuthentication /enabled:true /commit:apphost | Out-Null
# Пользователь и пароль - в строку соединения default.vrd (ключи -usr/-pwd webinst 8.3.27 не принимает, код 1).
# Значения в кавычках по правилам строки соединения 1С; XmlDocument сам экранирует их в атрибуте.
if ($db.username) {
    $q = { param($s) '"' + ([string]$s).Replace('"', '""') + '"' }
    $ib = $conn + 'Usr=' + (& $q $db.username) + ';' + $(if ($db.password) { 'Pwd=' + (& $q $db.password) + ';' } else { '' })
    $vrdPath = Join-Path $dir 'default.vrd'
    $vrd = New-Object Xml.XmlDocument; $vrd.PreserveWhitespace = $true; $vrd.Load($vrdPath)
    $vrd.DocumentElement.SetAttribute('ib', $ib)
    $vrd.Save($vrdPath)
}
try { $st = (Invoke-WebRequest -UseBasicParsing "http://localhost/$WsDir/ru_RU/" -TimeoutSec 60).StatusCode } catch { $st = $_.Exception.Message }
Write-Output "webinst $($webinst.Directory.Parent.Name): код $code; http://localhost/$WsDir -> $st; пользователь: $(if ($db.username) { 'задан' } else { 'нет' })"
