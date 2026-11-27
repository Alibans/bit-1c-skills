# Авторизация на its.1c.ru через login.1c.ru (CAS) и скачивание страниц.
# Использование:
#   . .\its-session.ps1
#   $s = New-ItsSession            # CookieContainer с авторизацией
#   $html = Get-ItsPage $s '/db/bsp317doc'
# Учетные данные: %USERPROFILE%\.claude\.secrets\its.json  {"login": "...", "password": "..."}
# Учетные данные никуда не выводятся.

[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
$script:ItsUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36'

function Invoke-ItsRaw {
    param([Net.CookieContainer]$Cookies, [string]$Url, [string]$Method = 'GET', [string]$Body)
    $req = [Net.HttpWebRequest]::Create($Url)
    $req.CookieContainer = $Cookies
    $req.AllowAutoRedirect = $false
    $req.Method = $Method
    $req.UserAgent = $script:ItsUserAgent
    $req.Timeout = 90000
    if ($Body) {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
        $req.ContentType = 'application/x-www-form-urlencoded'
        $req.ContentLength = $bytes.Length
        $st = $req.GetRequestStream(); $st.Write($bytes, 0, $bytes.Length); $st.Close()
    }
    try { $resp = $req.GetResponse() } catch [Net.WebException] { $resp = $_.Exception.Response; if (-not $resp) { throw } }
    $ms = New-Object IO.MemoryStream
    $resp.GetResponseStream().CopyTo($ms)
    $result = [pscustomobject]@{
        Status = [int]$resp.StatusCode; Url = $Url; Location = $resp.Headers['Location']
        ContentType = [string]$resp.ContentType; Bytes = $ms.ToArray()
    }
    $resp.Close()
    return $result
}

function ConvertFrom-ItsBytes($r) {
    $enc = if ($r.ContentType -match 'utf-8') { [Text.Encoding]::UTF8 } else { [Text.Encoding]::GetEncoding(1251) }
    $b = $enc.GetString($r.Bytes)
    return [regex]::Replace($b, '&#(\d+);', { param($m) [string][char][int]$m.Groups[1].Value })
}

# GET с ручным проходом по редиректам (до 10 переходов).
function Invoke-ItsGet {
    param([Net.CookieContainer]$Cookies, [string]$Url)
    for ($i = 0; $i -lt 10; $i++) {
        $r = Invoke-ItsRaw -Cookies $Cookies -Url $Url
        if ($r.Status -ge 300 -and $r.Status -lt 400 -and $r.Location) {
            $Url = ([Uri]::new([Uri]$Url, $r.Location)).AbsoluteUri
            continue
        }
        return $r
    }
    return $r
}

function New-ItsSession {
    param([string]$SecretsFile = (Join-Path $env:USERPROFILE '.claude\.secrets\its.json'))

    if (-not (Test-Path $SecretsFile)) { throw "Нет файла с учетными данными: $SecretsFile" }
    $cred = [IO.File]::ReadAllText($SecretsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    if (-not $cred.login -or -not $cred.password) { throw "В $SecretsFile должны быть поля login и password" }

    $cookies = New-Object Net.CookieContainer
    # Сначала открываем страницу входа ИТС: без его сессии its.1c.ru отклонит билет CAS (auth?error=1).
    $null = Invoke-ItsGet -Cookies $cookies -Url 'https://its.1c.ru/'
    $null = Invoke-ItsGet -Cookies $cookies -Url 'https://its.1c.ru/user/auth?backurl=%2Fdb%2Fv8std'
    $service = 'https://its.1c.ru/login/?action=aftercheck&provider=login'
    $loginUrl = 'https://login.1c.ru/login?service=' + [Uri]::EscapeDataString($service)

    $page = ConvertFrom-ItsBytes (Invoke-ItsGet -Cookies $cookies -Url $loginUrl)
    $execution = [regex]::Match($page, 'name="execution"\s+value="([^"]+)"').Groups[1].Value
    if (-not $execution) { throw 'Не найден параметр execution на странице входа login.1c.ru' }

    $fields = [ordered]@{
        inviteCode = ''; inviteType = ''; username = $cred.login; password = $cred.password
        rememberMe = 'on'; execution = $execution; _eventId = 'submit'; geolocation = ''; submit = 'Войти'
    }
    $body = ($fields.GetEnumerator() | ForEach-Object { [Uri]::EscapeDataString($_.Key) + '=' + [Uri]::EscapeDataString([string]$_.Value) }) -join '&'
    # Форму отправляем на адрес с параметром service, иначе CAS не выдаст билет для its.1c.ru.
    $post = Invoke-ItsRaw -Cookies $cookies -Url $loginUrl -Method 'POST' -Body $body
    if (-not $post.Location -or $post.Location -notmatch 'ticket=') { throw 'Вход не выполнен: login.1c.ru не принял логин или пароль.' }

    $after = ConvertFrom-ItsBytes (Invoke-ItsGet -Cookies $cookies -Url ([Uri]::new([Uri]$loginUrl, $post.Location)).AbsoluteUri)
    if ($after -match 'auth\?error=') { throw 'Вход на login.1c.ru выполнен, но its.1c.ru отклонил авторизацию (auth?error).' }
    return $cookies
}

# Скачивание страницы ИТС. Возвращает $null, если доступ запрещен (403) или страница не найдена.
function Get-ItsPage {
    param([Parameter(Mandatory)][Net.CookieContainer]$Session, [Parameter(Mandatory)][string]$Url)
    if ($Url -notmatch '^https?:') { $Url = 'https://its.1c.ru' + $Url }
    for ($i = 0; $i -lt 3; $i++) {
        try {
            $r = Invoke-ItsGet -Cookies $Session -Url $Url
            if ($r.Status -eq 200) { return ConvertFrom-ItsBytes $r }
            if ($r.Status -in 403, 404) { return $null }
        } catch { }
        Start-Sleep -Seconds 3
    }
    return $null
}
