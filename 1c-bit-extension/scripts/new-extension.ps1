# Создаёт исходники нового расширения Первого БИТа из заготовки assets\skeleton:
# блок «Первый БИТ: <название>» внутри типового раздела -Section, команды «Личный кабинет»
# и «Возможности расширения», форма справки, страница «Возможности расширения», основная роль.
# Все внутренние имена получают имя расширения, поэтому разные расширения БИТ ставятся в одну базу.
#
# Запуск: powershell.exe -NoProfile -ExecutionPolicy Bypass -File new-extension.ps1 `
#           -Name БИТ_КонтрольЦен -Synonym "БИТ: Контроль цен" -OutDir C:\...\src\БИТ_КонтрольЦен [-Version 1.0.0.1] [-ManualRole] `
#           -Section Продажа
param(
	[Parameter(Mandatory = $true)][string]$Name,
	[Parameter(Mandatory = $true)][string]$Synonym,
	[Parameter(Mandatory = $true)][string]$OutDir,
	[string]$Version = '1.0.0.1',
	# Типовой раздел Бухгалтерии для Казахстана, в котором появится блок решения
	[Parameter(Mandatory = $true)][string]$Section,
	# Роль выдаёт администратор (зарплата, кадры, деньги, ключи сервисов); без ключа БСП выдаёт её всем сама
	[switch]$ManualRole
)
$ErrorActionPreference = 'Stop'
if ($Name -notmatch '^БИТ_[А-ЯЁа-яёA-Za-z0-9]+$') { throw "Имя должно быть вида БИТ_<Имя> без пробелов и подчёркиваний после префикса: $Name" }
if ($Synonym -notmatch '^БИТ: \S') { throw "Синоним должен начинаться с «БИТ: »: $Synonym" }
if ($Version -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Версия вида 1.0.0.1: $Version" }
if ((Test-Path $OutDir) -and (Get-ChildItem $OutDir -Force | Select-Object -First 1)) { throw "Каталог не пуст: $OutDir" }

# Идентификаторы типовых разделов (БК для Казахстана 3.0.75.1)
$sectionIds = @{
	'Руководителю' = '5bd6da01-cd6b-48c0-8560-fc0031c87d81'
	'Операции' = 'bdba7935-fbd1-4ce4-bf24-d1d89319f937'
	'БанкИКасса' = '7e6b332f-601c-4327-ba1f-a0e2f392268f'
	'Покупка' = 'a45fa9b1-d323-4544-8b8d-fabd4d13ccd0'
	'Продажа' = '3bd4e323-b428-4221-b66d-b7f7ea416753'
	'НоменклатураИСклад' = '92efeb13-3d51-4677-93b7-9e5cd1654a02'
	'ОсновныеСредстваИНМА' = 'ce7007dd-1710-40f4-9221-3fda73a55de6'
	'Производство' = '8a95ffab-e421-42a3-9588-64dd81c22f60'
	'Зарплата' = '26058ca9-876b-43cf-b8cf-c1c65170f071'
	'КадровыйУчет' = '100ba737-76d2-42fd-88a2-234eea26788f'
	'Отчеты' = 'd266f328-6272-4e49-b9a8-bf87921289b8'
	'Предприятие' = '1b836e16-eb74-4774-8793-c6becb0f1fb7'
	'Администрирование' = '12085f39-9df8-40f8-9246-0d86757791f9'
	'Помощь' = '24936aa1-40f4-405f-ad8d-ae0caa3fbdf6'
}
if (-not $sectionIds.ContainsKey($Section)) { throw "Нет такого типового раздела: $Section. Есть: $(($sectionIds.Keys | Sort-Object) -join ', ')" }

$short = $Name.Substring(4)
$role = if ($ManualRole) { "БИТ_ОсновнаяРоль$short" } else { "${Name}_ОбщиеПрава" }
$skeleton = Join-Path (Split-Path $PSScriptRoot) 'assets\skeleton'
$map = [ordered]@{ '__ИМЯ__' = $Name; '__КОРОТКОЕ__' = $short; '__РОЛЬ__' = $role; '__СИНОНИМ__' = $Synonym; '__ВЕРСИЯ__' = $Version; '__НАЗВАНИЕ__' = $Synonym.Substring(5); '__РАЗДЕЛ_ИД__' = $sectionIds[$Section]; '__РАЗДЕЛ__' = $Section }
function Expand([string]$s) { foreach ($k in $map.Keys) { $s = $s.Replace($k, $map[$k]) }; $s }

New-Item -ItemType Directory -Force $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path
$guidRe = [regex]'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
$newIds = @{}
foreach ($f in Get-ChildItem $skeleton -Recurse -File) {
	$rel = Expand ($f.FullName.Substring($skeleton.Length + 1))
	$target = Join-Path $OutDir $rel
	New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
	$bytes = [IO.File]::ReadAllBytes($f.FullName)
	$bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
	$text = [Text.Encoding]::UTF8.GetString($bytes); if ($bom) { $text = $text.Substring(1) }
	$text = Expand $text
	if ($f.Extension -eq '.xml') {
		# Ссылки на объекты типовой конфигурации (ExtendedConfigurationObject) и классы платформы (xr:ClassId) сохраняются, остальные идентификаторы — новые
		$parts = [regex]::Split($text, '(<ExtendedConfigurationObject>[^<]*</ExtendedConfigurationObject>|<xr:ClassId>[^<]*</xr:ClassId>)')
		for ($i = 0; $i -lt $parts.Count; $i += 2) {
			$parts[$i] = $guidRe.Replace($parts[$i], {
				param($m)
				$k = $m.Value.ToLower()
				if (-not $newIds.ContainsKey($k)) { $newIds[$k] = [guid]::NewGuid().ToString() }
				$newIds[$k]
			})
		}
		$text = -join $parts
	}
	[IO.File]::WriteAllText($target, $text, [Text.UTF8Encoding]::new($bom))
}
"[OK] $Name ($Synonym, $Version) -> $OutDir"
"     роль: $role; блок в разделе ${Section}: ${Name}_ПервыйБИТ; новых идентификаторов: $($newIds.Count)"
