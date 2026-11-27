# Markdown -> .docx на фирменном бланке «Первый БИТ» (без Word, без node).
# Поддерживается: "# " заголовок документа, "## " раздел, "### " подраздел, абзацы,
# "- " маркированный список, "1. " нумерованный (номер пишется как есть),
# "![подпись](путь.png)" картинка во всю ширину текста с рамкой и подписью,
# таблицы "| a | b |" (первая строка - шапка, строка "|---|" пропускается), **жирный** внутри строки.
# Пути картинок - относительно файла markdown.
# Пример: powershell -NoProfile -File md-to-docx.ps1 -Markdown "инструкция.md" -Output "Результат\Инструкция.docx"
param(
    [Parameter(Mandatory)] [string]$Markdown,
    [Parameter(Mandatory)] [string]$Output,
    [string]$Template = '',
    [string]$Accent = 'E2006E'
)
$ErrorActionPreference = 'Stop'
if (-not $Template) { $Template = Join-Path $PSScriptRoot '..\..\client-docs\assets\бланк Первый БИТ.docx' }
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Drawing

$MdPath  = (Resolve-Path -LiteralPath $Markdown).Path
$MdDir   = Split-Path $MdPath -Parent
$TextWidthEmu = [long](16.5 * 360000)   # A4, поля 3 + 1,5 см
$MaxHeightEmu = [long](20 * 360000)

function ConvertTo-XmlText([string]$s) { [Security.SecurityElement]::Escape($s) }

function New-Runs([string]$Text, [int]$Size = 22, [string]$Color, [switch]$Bold, [switch]$Italic) {
    # **жирный** внутри строки
    $parts = [regex]::Split($Text, '(\*\*[^*]+\*\*)')
    $x = ''
    foreach ($p in $parts) {
        if ($p -eq '') { continue }
        $b = $Bold.IsPresent
        if ($p -match '^\*\*(.+)\*\*$') { $p = $Matches[1]; $b = $true }
        $x += '<w:r><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Calibri"/>' +
              $(if ($b) { '<w:b/><w:bCs/>' } else { '' }) +
              $(if ($Italic) { '<w:i/><w:iCs/>' } else { '' }) +
              $(if ($Color) { '<w:color w:val="' + $Color + '"/>' } else { '' }) +
              '<w:sz w:val="' + $Size + '"/><w:szCs w:val="' + $Size + '"/></w:rPr><w:t xml:space="preserve">' +
              (ConvertTo-XmlText $p) + '</w:t></w:r>'
    }
    $x
}
function New-Para([string]$Text, [int]$Before = 0, [int]$After = 120, [int]$Size = 22, [string]$Color, [switch]$Bold, [switch]$Italic, [switch]$KeepNext, [string]$Ind, [string]$Jc) {
    '<w:p><w:pPr>' + $(if ($KeepNext) { '<w:keepNext/>' } else { '' }) +
    '<w:spacing w:before="' + $Before + '" w:after="' + $After + '" w:line="264" w:lineRule="auto"/>' +
    $(if ($Ind) { $Ind } else { '' }) + $(if ($Jc) { '<w:jc w:val="' + $Jc + '"/>' } else { '' }) +
    '</w:pPr>' + (New-Runs $Text -Size $Size -Color $Color -Bold:$Bold -Italic:$Italic) + '</w:p>'
}

$script:imgN = 0
$script:media = @()
function New-Image([string]$RelPath, [string]$Caption) {
    $full = if ([IO.Path]::IsPathRooted($RelPath)) { $RelPath } else { Join-Path $MdDir $RelPath }
    if (-not (Test-Path -LiteralPath $full)) { throw "Нет картинки: $full" }
    $script:imgN++
    $n = $script:imgN
    $img = [Drawing.Image]::FromFile($full)
    try { $w = $img.Width; $h = $img.Height } finally { $img.Dispose() }
    $cx = $TextWidthEmu; $cy = [long]($cx * $h / $w)
    if ($cy -gt $MaxHeightEmu) { $cy = $MaxHeightEmu; $cx = [long]($cy * $w / $h) }
    $rid = "rIdShot$n"; $name = "shot$n.png"
    $script:media += @{ rid = $rid; name = $name; src = $full }
    $x = '<w:p><w:pPr><w:keepNext/><w:spacing w:before="120" w:after="60"/><w:jc w:val="center"/></w:pPr><w:r><w:drawing>' +
         '<wp:inline distT="0" distB="0" distL="0" distR="0" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">' +
         '<wp:extent cx="' + $cx + '" cy="' + $cy + '"/><wp:effectExtent l="0" t="0" r="0" b="0"/><wp:docPr id="' + (1000 + $n) + '" name="Рисунок ' + $n + '"/>' +
         '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>' +
         '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main"><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">' +
         '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:nvPicPr><pic:cNvPr id="' + (1000 + $n) + '" name="' + $name + '"/><pic:cNvPicPr/></pic:nvPicPr>' +
         '<pic:blipFill><a:blip r:embed="' + $rid + '"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>' +
         '<pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="' + $cx + '" cy="' + $cy + '"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom>' +
         '<a:ln w="6350"><a:solidFill><a:srgbClr val="BFBFBF"/></a:solidFill></a:ln></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>'
    if ($Caption) { $x += New-Para ("Рисунок $n. " + $Caption) -After 200 -Size 18 -Color '595959' -Italic -Jc 'center' }
    $x
}

function New-Table($Rows) {
    $cols = ($Rows | ForEach-Object { $_.Count } | Measure-Object -Maximum).Maximum
    $total = 9354
    # Ширина колонки - по самому длинному тексту в ней (не меньше 700 и не больше 6000), затем к общей ширине
    $need = @(for ($i = 0; $i -lt $cols; $i++) {
        $len = ($Rows | ForEach-Object { if ($i -lt $_.Count) { ([string]$_[$i]).Length } else { 0 } } | Measure-Object -Maximum).Maximum
        [Math]::Min(6000, [Math]::Max(700, 60 * $len))
    })
    $sumNeed = ($need | Measure-Object -Sum).Sum
    $widths = @($need | ForEach-Object { [int][Math]::Floor($_ * $total / $sumNeed) })
    $bc = 'D9D9D9'
    $x = '<w:tbl><w:tblPr><w:tblW w:w="' + $total + '" w:type="dxa"/><w:tblBorders><w:top w:val="single" w:sz="4" w:color="' + $bc + '"/><w:left w:val="nil"/><w:bottom w:val="single" w:sz="4" w:color="' + $bc + '"/><w:right w:val="nil"/><w:insideH w:val="single" w:sz="4" w:color="' + $bc + '"/><w:insideV w:val="nil"/></w:tblBorders><w:tblLayout w:type="fixed"/><w:tblLook w:val="0000"/></w:tblPr><w:tblGrid>'
    for ($i = 0; $i -lt $cols; $i++) { $x += '<w:gridCol w:w="' + $widths[$i] + '"/>' }
    $x += '</w:tblGrid>'
    $first = $true
    foreach ($r in $Rows) {
        $x += '<w:tr><w:trPr><w:cantSplit/>' + $(if ($first) { '<w:tblHeader/>' } else { '' }) + '</w:trPr>'
        for ($i = 0; $i -lt $cols; $i++) {
            $t = if ($i -lt $r.Count) { $r[$i] } else { '' }
            $x += '<w:tc><w:tcPr><w:tcW w:w="' + $widths[$i] + '" w:type="dxa"/>' + $(if ($first) { '<w:shd w:val="clear" w:color="auto" w:fill="' + $Accent + '"/>' } else { '' }) +
                  '<w:tcMar><w:top w:w="60" w:type="dxa"/><w:left w:w="90" w:type="dxa"/><w:bottom w:w="60" w:type="dxa"/><w:right w:w="90" w:type="dxa"/></w:tcMar></w:tcPr>' +
                  '<w:p><w:pPr><w:spacing w:before="0" w:after="0" w:line="240" w:lineRule="auto"/></w:pPr>' +
                  $(if ($first) { New-Runs $t -Size 18 -Color 'FFFFFF' -Bold } else { New-Runs $t -Size 18 }) + '</w:p></w:tc>'
        }
        $x += '</w:tr>'; $first = $false
    }
    $x + '</w:tbl>' + (New-Para '' -After 60)
}

# ---- разбор markdown
$lines = [IO.File]::ReadAllLines($MdPath, [Text.Encoding]::UTF8)
$body = New-Object Text.StringBuilder
$para = @(); $table = @()
function Close-Para { if ($script:para.Count) { [void]$body.Append((New-Para (($script:para) -join ' '))); $script:para = @() } }
function Close-Table { if ($script:table.Count) { [void]$body.Append((New-Table $script:table)); $script:table = @() } }
foreach ($raw in $lines) {
    $l = $raw.TrimEnd()
    if ($l -match '^\s*\|') {
        Close-Para
        if ($l -match '^\s*\|[\s:\-|]+\|\s*$') { continue }
        $cells = $l.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
        $script:table += , @($cells); continue
    } else { Close-Table }
    if ($l -eq '') { Close-Para; continue }
    if ($l -match '^# (.+)$')   { Close-Para; [void]$body.Append((New-Para $Matches[1] -After 200 -Size 36 -Color $Accent -Bold)); continue }
    if ($l -match '^## (.+)$')  { Close-Para; [void]$body.Append((New-Para $Matches[1] -Before 240 -After 120 -Size 26 -Color $Accent -Bold -KeepNext)); continue }
    if ($l -match '^### (.+)$') { Close-Para; [void]$body.Append((New-Para $Matches[1] -Before 160 -After 80 -Size 23 -Bold -KeepNext)); continue }
    if ($l -match '^!\[(.*)\]\((.+)\)$') { Close-Para; [void]$body.Append((New-Image $Matches[2] $Matches[1])); continue }
    if ($l -match '^\s*[-*] (.+)$') { Close-Para; [void]$body.Append((New-Para ([char]0x2022 + "`t" + $Matches[1]) -After 60 -Ind '<w:tabs><w:tab w:val="left" w:pos="357"/></w:tabs><w:ind w:left="357" w:hanging="357"/>')); continue }
    if ($l -match '^\s*(\d+)\. (.+)$') { Close-Para; [void]$body.Append((New-Para ($Matches[1] + ".`t" + $Matches[2]) -After 60 -Ind '<w:tabs><w:tab w:val="left" w:pos="357"/></w:tabs><w:ind w:left="357" w:hanging="357"/>')); continue }
    $script:para += $l.Trim()
}
Close-Para; Close-Table

# ---- сборка
$Tmp = Join-Path $env:TEMP ('md2docx-' + [guid]::NewGuid().ToString('N'))
[IO.Compression.ZipFile]::ExtractToDirectory((Resolve-Path -LiteralPath $Template).Path, $Tmp)
try {
    $docPath = Join-Path $Tmp 'word\document.xml'
    $xml = [IO.File]::ReadAllText($docPath)
    $b0 = $xml.IndexOf('<w:body>') + '<w:body>'.Length
    $s0 = $xml.LastIndexOf('<w:sectPr')
    $xml = $xml.Substring(0, $b0) + $body.ToString() + $xml.Substring($s0)
    [IO.File]::WriteAllText($docPath, $xml, (New-Object Text.UTF8Encoding($false)))
    if ($script:media.Count) {
        $relPath = Join-Path $Tmp 'word\_rels\document.xml.rels'
        $rels = [IO.File]::ReadAllText($relPath)
        $add = ''
        foreach ($m in $script:media) {
            Copy-Item -LiteralPath $m.src (Join-Path $Tmp ('word\media\' + $m.name))
            $add += '<Relationship Id="' + $m.rid + '" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="media/' + $m.name + '"/>'
        }
        $rels = $rels.Replace('</Relationships>', $add + '</Relationships>')
        [IO.File]::WriteAllText($relPath, $rels, (New-Object Text.UTF8Encoding($false)))
    }
    $outFull = [IO.Path]::GetFullPath($Output)
    New-Item -ItemType Directory -Force (Split-Path $outFull -Parent) | Out-Null
    if (Test-Path -LiteralPath $outFull) { Remove-Item -LiteralPath $outFull -Force }
    # имена в zip - с прямой косой чертой, [Content_Types].xml первым (иначе Word не откроет)
    $zip = [IO.Compression.ZipFile]::Open($outFull, 'Create')
    try {
        $files = Get-ChildItem -Recurse -File $Tmp | Sort-Object { if ($_.Name -eq '[Content_Types].xml') { 0 } else { 1 } }, FullName
        foreach ($f in $files) {
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $f.FullName.Substring($Tmp.Length + 1).Replace('\', '/'))
        }
    } finally { $zip.Dispose() }
    [xml]$check = $xml
    Write-Output "Собран: $outFull (картинок: $($script:media.Count))"
} finally { Remove-Item -Recurse -Force $Tmp }
