# Собирает исходники расширения BIT_ЭмуляторWebKassa для каждой программы:
# ..\src\<K> (Configuration.xml и заимствованные объекты уже есть) + common\ (свои объекты) + setup\<K>.bsl.
# Правите общий код — в build\common, код настройки кассы — в build\setup\<K>.bsl, потом этот скрипт и load.ps1.
# Повторный запуск безопасен: свои объекты перезаписываются, ChildObjects не дублируются.
param([string[]]$Targets = @('R23', 'R30', 'UT', 'BK', 'RMK'))
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$common = Join-Path $root 'common'
$enc = New-Object Text.UTF8Encoding $true

$types = @{
    R23 = @{ Mesto = 'cfg:CatalogRef.Магазины';           Kassa = 'cfg:CatalogRef.КассыККМ';                Subsystem = 'Администрирование' }
    R30 = @{ Mesto = 'cfg:CatalogRef.СтруктурныеЕдиницы'; Kassa = 'cfg:CatalogRef.КассыККМ';                Subsystem = 'Настройки' }
    UT  = @{ Mesto = 'cfg:CatalogRef.Склады';             Kassa = 'cfg:CatalogRef.КассыККМ';                Subsystem = 'Администрирование' }
    BK  = @{ Mesto = 'cfg:CatalogRef.Склады';             Kassa = 'cfg:CatalogRef.ПодключаемоеОборудование'; Subsystem = 'Администрирование' }
    RMK = @{ Mesto = 'cfg:CatalogRef.ТорговыеОбъекты';    Kassa = 'cfg:CatalogRef.КассыККМ';                Subsystem = 'Администрирование' }
}

foreach ($k in $Targets) {
    $src = Join-Path (Split-Path $root) "src\$k"
    if (-not (Test-Path "$src\Configuration.xml")) { throw "Нет $src\Configuration.xml" }

    # 1. Свои объекты
    foreach ($p in 'CommonModules\BIT_ЭмуляторWebKassaВызовСервера.xml', 'CommonModules\BIT_ЭмуляторWebKassaВызовСервера',
                   'CommonModules\BIT_ЭмуляторWebKassaКлиентСервер.xml', 'CommonModules\BIT_ЭмуляторWebKassaКлиентСервер',
                   'CommonModules\BIT_ЭмуляторWebKassaНастройка.xml', 'DataProcessors', 'InformationRegisters', 'Roles') {
        $to = Join-Path $src $p
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        if (Test-Path $to) { Remove-Item $to -Recurse -Force }
        Copy-Item (Join-Path $common $p) $to -Recurse -Force
    }
    $setupDir = Join-Path $src 'CommonModules\BIT_ЭмуляторWebKassaНастройка\Ext'
    New-Item -ItemType Directory -Force $setupDir | Out-Null
    [IO.File]::WriteAllText("$setupDir\Module.bsl", [IO.File]::ReadAllText((Join-Path $root "setup\$k.bsl"), [Text.Encoding]::UTF8), $enc)

    # 2. Перехваты в заимствованных модулях
    foreach ($m in 'ИнтеграцияWebKassaКлиент', 'ИнтеграцияWebKassaВызовСервера') {
        $text = [IO.File]::ReadAllText((Join-Path $common "Intercept\$m.bsl"), [Text.Encoding]::UTF8)
        [IO.File]::WriteAllText((Join-Path $src "CommonModules\$m\Ext\Module.bsl"), $text, $enc)
    }

    # 3. Типы полей формы
    $form = Join-Path $src 'DataProcessors\BIT_ЭмуляторWebKassa\Forms\Форма\Ext\Form.xml'
    $t = [IO.File]::ReadAllText($form, [Text.Encoding]::UTF8)
    $t = $t.Replace('{{МЕСТО_ТИП}}', "<v8:Type>$($types[$k].Mesto)</v8:Type>").Replace('{{КАССА_ТИП}}', "<v8:Type>$($types[$k].Kassa)</v8:Type>")
    [IO.File]::WriteAllText($form, $t, $enc)

    # 4. Команда в подсистеме
    $sub = Join-Path $src "Subsystems\$($types[$k].Subsystem).xml"
    $t = [IO.File]::ReadAllText($sub, [Text.Encoding]::UTF8)
    if ($t -notmatch 'DataProcessor\.BIT_ЭмуляторWebKassa') {
        $item = "<Content>`r`n`t`t`t`t<xr:Item xsi:type=`"xr:MDObjectRef`">DataProcessor.BIT_ЭмуляторWebKassa</xr:Item>`r`n`t`t`t</Content>"
        if ($t -match '<Content/>') { $t = $t.Replace('<Content/>', $item) }
        elseif ($t -match '<Content>') { $t = $t.Replace('<Content>', "<Content>`r`n`t`t`t`t<xr:Item xsi:type=`"xr:MDObjectRef`">DataProcessor.BIT_ЭмуляторWebKassa</xr:Item>") }
        else { $t = $t.Replace('</ExtendedConfigurationObject>', "</ExtendedConfigurationObject>`r`n`t`t`t$item") }
        [IO.File]::WriteAllText($sub, $t, $enc)
    }

    # 5. Configuration.xml: состав и роль по умолчанию
    $cfg = Join-Path $src 'Configuration.xml'
    $t = [IO.File]::ReadAllText($cfg, [Text.Encoding]::UTF8)
    $t = $t.Replace('<DefaultRoles/>', "<DefaultRoles>`r`n`t`t`t`t<xr:Item xsi:type=`"xr:MDObjectRef`">Role.BIT_ЭмуляторWebKassaОсновнаяРоль</xr:Item>`r`n`t`t`t</DefaultRoles>")
    $add = ''
    if ($t -notmatch '<Role>BIT_ЭмуляторWebKassaОсновнаяРоль</Role>') { $t = $t.Replace("<Subsystem>$($types[$k].Subsystem)</Subsystem>", "<Subsystem>$($types[$k].Subsystem)</Subsystem>`r`n`t`t`t<Role>BIT_ЭмуляторWebKassaОсновнаяРоль</Role>") }
    foreach ($m in 'BIT_ЭмуляторWebKassaКлиентСервер', 'BIT_ЭмуляторWebKassaВызовСервера', 'BIT_ЭмуляторWebKassaНастройка') {
        if ($t -notmatch "<CommonModule>$m</CommonModule>") { $add += "`t`t`t<CommonModule>$m</CommonModule>`r`n" }
    }
    if ($t -notmatch '<DataProcessor>BIT_ЭмуляторWebKassa</DataProcessor>') { $add += "`t`t`t<DataProcessor>BIT_ЭмуляторWebKassa</DataProcessor>`r`n" }
    if ($t -notmatch '<InformationRegister>BIT_ЭмуляторWebKassaСостояние</InformationRegister>') { $add += "`t`t`t<InformationRegister>BIT_ЭмуляторWebKassaСостояние</InformationRegister>`r`n" }
    if ($add) { $t = [regex]::Replace($t, '(\s*)</ChildObjects>', "`r`n$($add.TrimEnd())`$1</ChildObjects>") }
    [IO.File]::WriteAllText($cfg, $t, $enc)
    Write-Host "OK $k"
}
