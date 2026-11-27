# Съёмка кадров из базы 1С в тонком клиенте по сценарию JSON (скилл 1c-screenshot-doc).
# Запускает 1cv8c с открывалкой opener\shot1c.epf, которая по шагам открывает формы и пишет флажки
# %TEMP%\shots1c\step<N>.done; по флажку снимается окно 1С (только окно, не экран) в <OutDir>\<file>.
# Ошибка шага - файл step<N>.err, текст выводится. База - из <ProjectDir>\.claude\.secrets\db_<Base>.json
# (server/ref или path, username, password); пароль в вывод не попадает. Сеанс открывалка закрывает сама.
# Лицензия: на время съёмки другие сеансы этой базы (Toolkit, свой клиент) должны быть закрыты.
# Пример: powershell -NoProfile -File shoot.ps1 -ProjectDir "C:\Projects\Клиент" -Base abonka -Scenario сценарий.json -OutDir кадры
param(
    [Parameter(Mandatory)] [string]$ProjectDir,
    [Parameter(Mandatory)] [string]$Base,
    [Parameter(Mandatory)] [string]$Scenario,
    [Parameter(Mandatory)] [string]$OutDir,
    [int]$Width = 1600,
    [int]$Height = 900,
    [int]$TimeoutSec = 900
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
if (-not ([System.Management.Automation.PSTypeName]'Shot1cW32').Type) {
    Add-Type @"
using System; using System.Runtime.InteropServices;
public class Shot1cW32 {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
}
"@
}
function Save-Window([IntPtr]$hwnd, [string]$file) {
    if ([Shot1cW32]::IsIconic($hwnd)) { [Shot1cW32]::ShowWindow($hwnd, 4) | Out-Null }
    [Shot1cW32]::SetWindowPos($hwnd, [IntPtr]1, 0, 0, $Width, $Height, 0x0010) | Out-Null
    Start-Sleep -Seconds 2
    $r = New-Object Shot1cW32+RECT; [Shot1cW32]::GetWindowRect($hwnd, [ref]$r) | Out-Null
    $bmp = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($bmp); $hdc = $g.GetHdc()
    [Shot1cW32]::PrintWindow($hwnd, $hdc, 2) | Out-Null; $g.ReleaseHdc($hdc); $g.Dispose()
    $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
}

# PowerShell 5.1 отдаёт JSON-массив одним объектом - разворачиваем
$steps = @(([IO.File]::ReadAllText((Resolve-Path -LiteralPath $Scenario).Path, [Text.Encoding]::UTF8) | ConvertFrom-Json) | ForEach-Object { $_ })
$db = [IO.File]::ReadAllText((Join-Path $ProjectDir ".claude\.secrets\db_$Base.json"), [Text.Encoding]::UTF8) | ConvertFrom-Json
New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path
$flags = Join-Path $env:TEMP 'shots1c'
New-Item -ItemType Directory -Force $flags | Out-Null
Get-ChildItem $flags -File | Remove-Item -Force
Copy-Item -LiteralPath (Resolve-Path -LiteralPath $Scenario).Path (Join-Path $flags 'scenario.json')

# Клиент той же версии, что и локальный сервер 1С (другая версия к серверу не подключится); нет сервера - последний
$agent = Get-CimInstance Win32_Service -Filter "Name like '1C:Enterprise%Server Agent%'" -ErrorAction SilentlyContinue | Select-Object -First 1
$srvVer = if ($agent -and $agent.PathName -match '1cv8\\([\d\.]+)\\bin') { $Matches[1] } else { '' }
$v8 = Get-ChildItem 'C:\Program Files\1cv8\*\bin\1cv8c.exe' | Where-Object { -not $srvVer -or $_.Directory.Parent.Name -eq $srvVer } |
    Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
$epf = Join-Path $PSScriptRoot '..\opener\shot1c.epf' | Resolve-Path
$conn = if ($db.server) { "/S `"$($db.server)\$($db.ref)`"" } else { "/F `"$($db.path)`"" }
$pw = if ($db.password) { [string]$db.password } else { '' }
$argList = "ENTERPRISE $conn /N `"$($db.username)`" /P `"$pw`" /Execute `"$epf`" /DisableStartupDialogs /DisableStartupMessages /Out `"$flags\client.log`""
$t0 = Get-Date
$p = Start-Process -FilePath $v8.FullName -ArgumentList $argList -PassThru
$h = [IntPtr]::Zero
while (((Get-Date) - $t0).TotalSeconds -lt 180 -and $h -eq [IntPtr]::Zero) {
    Start-Sleep -Milliseconds 700
    $cand = Get-Process 1cv8c -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -ge $t0.AddSeconds(-2) -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
    if ($cand) { $p = $cand; $h = $cand.MainWindowHandle }
}
if ($h -eq [IntPtr]::Zero) {
    $log = if (Test-Path "$flags\client.log") { Get-Content "$flags\client.log" -Raw } else { '' }
    throw "Окно 1С не появилось. Лог клиента: $log"
}
for ($n = 1; $n -le $steps.Count; $n++) {
    $s = $steps[$n - 1]
    $name = if ($s.file) { $s.file } else { "step$n.png" }
    while (-not (Test-Path (Join-Path $flags "step$n.done"))) {
        if (((Get-Date) - $t0).TotalSeconds -gt $TimeoutSec) {
            Save-Window $h (Join-Path $OutDir 'timeout.png')
            throw "Нет флажка шага $n ($name); окно на момент таймаута - timeout.png"
        }
        if (-not (Get-Process -Id $p.Id -ErrorAction SilentlyContinue)) {
            $log = if (Test-Path "$flags\client.log") { Get-Content "$flags\client.log" -Raw } else { '' }
            throw "Сеанс 1С завершился до шага $n. Лог клиента: $log"
        }
        Start-Sleep -Milliseconds 500
    }
    Save-Window $h (Join-Path $OutDir $name)
    $err = Join-Path $flags "step$n.err"
    if (Test-Path $err) { "[ERR] $name : " + (Get-Content $err -Raw -Encoding UTF8).Trim() } else { "[OK] $name" }
}
