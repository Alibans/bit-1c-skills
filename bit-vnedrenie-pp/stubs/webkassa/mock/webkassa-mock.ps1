# HTTP-заглушка сервиса Webkassa на localhost — для тестовых баз и моделей, где нельзя ставить расширение-эмулятор
# (или нужно посмотреть «сырые» запросы драйвера). Отвечает типовому драйверу Webkassa любой программы
# (Розница 2.3/3.0, УНФ, УТ, Бухгалтерия) на /api/v2/Authorize, Check, MoneyOperation, XReport, ZReport;
# на остальные методы — нейтральный положительный ответ. Чеки никуда не отправляются.
#
# Запуск:   powershell -ExecutionPolicy Bypass -File webkassa-mock.ps1 [-Port 8586] [-LogPath <файл>]
# В базе:   «Настройки интеграции Webkassa» → Адрес сервиса = http://localhost:8586
# Остановить: Ctrl+C. Все запросы и ответы пишутся в лог (по умолчанию webkassa-mock.log рядом со скриптом).
# Данные кассы и организации — явно фиктивные. Только для тестов: в рабочей базе не использовать.
param(
	[int]$Port = 8586,
	[string]$LogPath = (Join-Path $PSScriptRoot 'webkassa-mock.log')
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$state = @{ Shift = 1; CheckNumber = 1000; Order = 0; Sell = 0.0; ReturnSell = 0.0; Put = 0.0; Take = 0.0; Docs = 0 }
$cashbox = @{
	UniqueNumber       = 'SWKEMU000001'
	RegistrationNumber = 'EMU0000001'
	IdentityNumber     = 100000000
	Address            = 'Тестовая касса (заглушка Webkassa)'
	Ofd                = @{ Host = 'localhost'; Name = 'ОФД (заглушка, чеки никуда не отправляются)'; Code = 0 }
}

function Write-MockLog([string]$Text) {
	$line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $Text
	Add-Content -Path $LogPath -Value $line -Encoding UTF8
	Write-Host $line
}
function Get-Now() { (Get-Date).ToString('dd.MM.yyyy HH:mm:ss') }
function Get-Operations([double]$Sum) {
	@{ Count = [int]($Sum -gt 0); PaymentsByTypesApiModel = @(@{ Type = 0; Sum = $Sum }); Discount = 0; Markup = 0; Taken = $Sum; VAT = 0 }
}
function Get-Report([int]$Type) {
	@{ Data = @{
		TaxPayerName = 'Организация (заглушка)'; TaxPayerIN = '000000000000'; TaxPayerVATSeria = '00000'; TaxPayerVATNumber = '0000000'
		CashboxIN = $cashbox.IdentityNumber; CashboxRN = $cashbox.RegistrationNumber; CashboxSN = $cashbox.UniqueNumber
		ReportOn = (Get-Now); ReportNumber = $state.Shift; CashierCode = 'mock'; ShiftNumber = $state.Shift
		StartOn = (Get-Date).ToString('dd.MM.yyyy 00:00:00'); CloseOn = $(if ($Type -eq 2) { Get-Now } else { $null })
		StartNonNullable = @{ Sell = 0; Buy = 0; ReturnSell = 0; ReturnBuy = 0 }
		Sell = (Get-Operations $state.Sell); Buy = (Get-Operations 0); ReturnSell = (Get-Operations $state.ReturnSell); ReturnBuy = (Get-Operations 0)
		PutMoneySum = $state.Put; TakeMoneySum = $state.Take; SumInCashbox = ($state.Sell - $state.ReturnSell + $state.Put - $state.Take)
		EndNonNullable = @{ Sell = $state.Sell; Buy = 0; ReturnSell = $state.ReturnSell; ReturnBuy = 0 }
		DocumentCount = $state.Docs } }
}
function Get-Answer([string]$Path, [string]$Body) {
	$req = $null
	try { if ($Body) { $req = $Body | ConvertFrom-Json } } catch { $req = $null }
	if ($req -and $req.CashboxUniqueNumber) { $cashbox.UniqueNumber = [string]$req.CashboxUniqueNumber }
	switch -Regex ($Path) {
		'/Authorize$' { return @{ Data = @{ Token = 'mock-token-' + [guid]::NewGuid().ToString('N') } } }
		'/Check$' {
			$state.CheckNumber++; $state.Order++; $state.Docs++
			$sum = 0.0
			try { foreach ($p in $req.Payments) { $sum += [double]$p.Sum } } catch { $sum = 0.0 }
			if ($req -and $req.OperationType -eq 3) { $state.ReturnSell += $sum } else { $state.Sell += $sum }
			return @{ Data = @{ CheckNumber = [string]$state.CheckNumber; OfflineMode = $false; CashboxOfflineMode = $false
				Cashbox = $cashbox; ShiftNumber = $state.Shift; CheckOrderNumber = $state.Order; DateTime = (Get-Now)
				EmployeeName = 'Кассир (заглушка)'; TicketUrl = ('http://localhost:' + $Port + '/ticket/' + $state.CheckNumber)
				TicketPrintUrl = ('http://localhost:' + $Port + '/ticket/' + $state.CheckNumber) } }
		}
		'/MoneyOperation$' {
			$state.Docs++
			$sum = 0.0
			try { $sum = [double]$req.Sum } catch { $sum = 0.0 }
			if ($req -and $req.OperationType -eq 1) { $state.Take += $sum } else { $state.Put += $sum }
			return @{ Data = @{ OperationType = $(if ($req) { $req.OperationType } else { 0 }); Sum = $sum; DateTime = (Get-Now)
				Cashbox = $cashbox; ShiftNumber = $state.Shift; OfflineMode = $false } }
		}
		'/XReport$' { return (Get-Report 1) }
		'/ZReport$' {
			$r = Get-Report 2
			$state.Shift++; $state.Order = 0; $state.Sell = 0; $state.ReturnSell = 0; $state.Put = 0; $state.Take = 0; $state.Docs = 0
			return $r
		}
		default { return @{ Data = @{ Cashbox = $cashbox; ShiftNumber = $state.Shift; OfflineMode = $false } } }
	}
}

$listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $Port)
$listener.Start()
Write-MockLog "Заглушка Webkassa запущена: http://localhost:$Port (лог: $LogPath)"
try {
	while ($true) {
		$client = $listener.AcceptTcpClient()
		try {
			$stream = $client.GetStream(); $stream.ReadTimeout = 10000
			$buf = New-Object byte[] 65536; $ms = New-Object System.IO.MemoryStream
			$headerEnd = -1; $contentLength = 0
			while ($true) {
				$n = $stream.Read($buf, 0, $buf.Length); if ($n -le 0) { break }
				$ms.Write($buf, 0, $n)
				$bytes = $ms.ToArray(); $text = [System.Text.Encoding]::UTF8.GetString($bytes)
				if ($headerEnd -lt 0) {
					$idx = $text.IndexOf("`r`n`r`n")
					if ($idx -ge 0) {
						$headerEnd = [System.Text.Encoding]::UTF8.GetByteCount($text.Substring(0, $idx + 4))
						$m = [regex]::Match($text.Substring(0, $idx), '(?im)^Content-Length:\s*(\d+)')
						if ($m.Success) { $contentLength = [int]$m.Groups[1].Value }
					}
				}
				if ($headerEnd -ge 0 -and $bytes.Length -ge $headerEnd + $contentLength) { break }
			}
			$all = $ms.ToArray(); $text = [System.Text.Encoding]::UTF8.GetString($all)
			$firstLine = ($text -split "`r`n")[0]; $path = ($firstLine -split ' ')[1]
			$body = ''
			if ($headerEnd -ge 0 -and $all.Length -gt $headerEnd) { $body = [System.Text.Encoding]::UTF8.GetString($all, $headerEnd, $all.Length - $headerEnd) }
			$json = (Get-Answer $path $body) | ConvertTo-Json -Depth 8 -Compress
			$payload = [System.Text.Encoding]::UTF8.GetBytes($json)
			$head = "HTTP/1.1 200 OK`r`nContent-Type: application/json; charset=utf-8`r`nContent-Length: $($payload.Length)`r`nConnection: close`r`n`r`n"
			$hb = [System.Text.Encoding]::ASCII.GetBytes($head)
			$stream.Write($hb, 0, $hb.Length); $stream.Write($payload, 0, $payload.Length); $stream.Flush()
			Write-MockLog ("REQ " + $firstLine + " body=" + ($body -replace '\s+', ' ') + "`n    RESP " + $json)
		} catch { Write-MockLog ("ERROR " + $_.Exception.Message) }
		finally { $client.Close() }
	}
} finally { $listener.Stop() }
