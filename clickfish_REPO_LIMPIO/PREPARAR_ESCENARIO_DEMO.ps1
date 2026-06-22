# PREPARAR_ESCENARIO_DEMO.ps1
# Genera un escenario de demostracion ClickFish en el Escritorio.
# No cifra nada. No toca archivos reales no registrados.
# Crea 60 archivos de demo repartidos en carpetas visibles y registra prepared_demo_files.json.

$ErrorActionPreference = "Stop"

$DemoFileCount = 60
if ($DemoFileCount -lt 40) { $DemoFileCount = 40 }
if ($DemoFileCount -gt 80) { $DemoFileCount = 80 }

$demoDir = Join-Path $env:TEMP "ClickFishDemo"
$manifestPath = Join-Path $demoDir "prepared_demo_files.json"
$desktop = [Environment]::GetFolderPath("Desktop")

if (-not (Test-Path -LiteralPath $demoDir)) {
    New-Item -ItemType Directory -Path $demoDir -Force | Out-Null
}

function Write-TextUtf8 {
    param(
        [string]$Path,
        [string]$Text
    )
    $dir = [System.IO.Path]::GetDirectoryName($Path)
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Text, [System.Text.Encoding]::UTF8)
}

function Get-Sha256Safe {
    param([string]$Path)
    try {
        if (Test-Path -LiteralPath $Path) {
            return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
        }
    } catch {}
    return ""
}

function ConvertTo-XmlEscaped {
    param([string]$Text)
    if ($null -eq $Text) { return "" }
    return [System.Security.SecurityElement]::Escape($Text)
}

function Ensure-Folder {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Read-PreparedManifest {
    if (-not (Test-Path -LiteralPath $manifestPath)) { return @() }
    try {
        $raw = Get-Content -LiteralPath $manifestPath -Raw
        if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
        $data = $raw | ConvertFrom-Json
        if ($null -eq $data) { return @() }
        return @($data)
    } catch {
        return @()
    }
}

function Test-PreparedPath {
    param(
        [array]$Manifest,
        [string]$Path
    )
    foreach ($entry in $Manifest) {
        foreach ($p in @($entry.path)) {
            if ([string]$p -eq $Path -and $entry.created_by_clickfish -eq $true) {
                return $true
            }
        }
    }
    return $false
}

function Get-SafeDestinationPath {
    param(
        [string]$TargetPath,
        [array]$ExistingManifest
    )

    if (-not (Test-Path -LiteralPath $TargetPath)) {
        return $TargetPath
    }

    if (Test-PreparedPath -Manifest $ExistingManifest -Path $TargetPath) {
        return $TargetPath
    }

    $dir = [System.IO.Path]::GetDirectoryName($TargetPath)
    $base = [System.IO.Path]::GetFileNameWithoutExtension($TargetPath)
    $ext = [System.IO.Path]::GetExtension($TargetPath)

    $i = 1
    do {
        if ($i -eq 1) {
            $candidate = Join-Path $dir ("{0}_DEMO{1}" -f $base, $ext)
        } else {
            $candidate = Join-Path $dir ("{0}_DEMO_{1}{2}" -f $base, $i, $ext)
        }
        $i++
    } while ((Test-Path -LiteralPath $candidate) -and -not (Test-PreparedPath -Manifest $ExistingManifest -Path $candidate))

    return $candidate
}

function New-TextFile {
    param([string]$Path, [string[]]$Lines)
    Write-TextUtf8 -Path $Path -Text ($Lines -join "`r`n")
}

function New-MinimalDocx {
    param([string]$Path, [string[]]$Paragraphs)

    $tmp = Join-Path $demoDir ("docx_" + [guid]::NewGuid().ToString())
    Ensure-Folder $tmp
    Ensure-Folder (Join-Path $tmp "_rels")
    Ensure-Folder (Join-Path $tmp "word")

    $contentTypes = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>
'@

    $rels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
'@

    $body = ""
    foreach ($p in $Paragraphs) {
        $safe = ConvertTo-XmlEscaped $p
        $body += "<w:p><w:r><w:t>$safe</w:t></w:r></w:p>`n"
    }

    $document = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    $body
    <w:sectPr/>
  </w:body>
</w:document>
"@

    Write-TextUtf8 -Path (Join-Path $tmp "[Content_Types].xml") -Text $contentTypes
    Write-TextUtf8 -Path (Join-Path $tmp "_rels\.rels") -Text $rels
    Write-TextUtf8 -Path (Join-Path $tmp "word\document.xml") -Text $document

    $zip = "$Path.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }

    Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $zip -Force
    Move-Item -LiteralPath $zip -Destination $Path -Force
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

function Convert-ToExcelColumn {
    param([int]$Index)
    $name = ""
    while ($Index -gt 0) {
        $mod = ($Index - 1) % 26
        $name = [char](65 + $mod) + $name
        $Index = [math]::Floor(($Index - $mod) / 26)
    }
    return $name
}

function New-MinimalXlsx {
    param([string]$Path, [array]$Rows)

    $tmp = Join-Path $demoDir ("xlsx_" + [guid]::NewGuid().ToString())
    Ensure-Folder $tmp
    Ensure-Folder (Join-Path $tmp "_rels")
    Ensure-Folder (Join-Path $tmp "xl")
    Ensure-Folder (Join-Path $tmp "xl\_rels")
    Ensure-Folder (Join-Path $tmp "xl\worksheets")

    $contentTypes = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
</Types>
'@

    $rels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>
'@

    $workbook = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"
          xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="Datos" sheetId="1" r:id="rId1"/>
  </sheets>
</workbook>
'@

    $workbookRels = @'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
</Relationships>
'@

    $sheetData = ""
    for ($r = 0; $r -lt $Rows.Count; $r++) {
        $rowNum = $r + 1
        $cells = ""
        for ($c = 0; $c -lt $Rows[$r].Count; $c++) {
            $col = Convert-ToExcelColumn ($c + 1)
            $cellRef = "$col$rowNum"
            $val = ConvertTo-XmlEscaped ([string]$Rows[$r][$c])
            $cells += "<c r=""$cellRef"" t=""inlineStr""><is><t>$val</t></is></c>"
        }
        $sheetData += "<row r=""$rowNum"">$cells</row>`n"
    }

    $sheet = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    $sheetData
  </sheetData>
</worksheet>
"@

    Write-TextUtf8 -Path (Join-Path $tmp "[Content_Types].xml") -Text $contentTypes
    Write-TextUtf8 -Path (Join-Path $tmp "_rels\.rels") -Text $rels
    Write-TextUtf8 -Path (Join-Path $tmp "xl\workbook.xml") -Text $workbook
    Write-TextUtf8 -Path (Join-Path $tmp "xl\_rels\workbook.xml.rels") -Text $workbookRels
    Write-TextUtf8 -Path (Join-Path $tmp "xl\worksheets\sheet1.xml") -Text $sheet

    $zip = "$Path.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }

    Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $zip -Force
    Move-Item -LiteralPath $zip -Destination $Path -Force
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

function New-MinimalPdf {
    param([string]$Path, [string[]]$Lines)

    $text = ($Lines -join " | ")
    $text = $text.Replace("\", "\\").Replace("(", "\(").Replace(")", "\)")
    $stream = "BT /F1 12 Tf 50 760 Td ($text) Tj ET"

    $objects = @()
    $objects += "1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj"
    $objects += "2 0 obj << /Type /Pages /Kids [3 0 R] /Count 1 >> endobj"
    $objects += "3 0 obj << /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >> endobj"
    $objects += "4 0 obj << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> endobj"
    $objects += "5 0 obj << /Length $($stream.Length) >> stream`n$stream`nendstream endobj"

    $pdf = "%PDF-1.4`n"
    $offsets = @(0)

    foreach ($obj in $objects) {
        $offsets += ([System.Text.Encoding]::ASCII.GetByteCount($pdf))
        $pdf += "$obj`n"
    }

    $xrefOffset = [System.Text.Encoding]::ASCII.GetByteCount($pdf)
    $pdf += "xref`n0 6`n"
    $pdf += "0000000000 65535 f `n"

    for ($i = 1; $i -lt $offsets.Count; $i++) {
        $pdf += ("{0:0000000000} 00000 n `n" -f $offsets[$i])
    }

    $pdf += "trailer << /Size 6 /Root 1 0 R >>`n"
    $pdf += "startxref`n$xrefOffset`n%%EOF"

    [System.IO.File]::WriteAllText($Path, $pdf, [System.Text.Encoding]::ASCII)
}

function New-DemoZip {
    param([string]$Path)
    $tmp = Join-Path $demoDir ("zip_" + [guid]::NewGuid().ToString())
    Ensure-Folder $tmp

    Write-TextUtf8 -Path (Join-Path $tmp "IMG_2026_001.txt") -Text "Registro de imagen corporativa evento anual 2026."
    Write-TextUtf8 -Path (Join-Path $tmp "IMG_2026_002.txt") -Text "Material grafico asociado a reunion interna de proyecto."
    Write-TextUtf8 -Path (Join-Path $tmp "notas_evento.txt") -Text "Resumen de asistentes, horarios y observaciones del evento."

    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    Compress-Archive -Path (Join-Path $tmp "*") -DestinationPath $Path -Force
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

function New-ImagePlaceholder {
    param([string]$Path, [string]$Description)
    # Para la demo basta con que sea archivo no vacio con extension de imagen.
    $content = "CLICKFISH DEMO IMAGE PLACEHOLDER`r`n$Description`r`nFecha: $(Get-Date)"
    [System.IO.File]::WriteAllBytes($Path, [System.Text.Encoding]::UTF8.GetBytes($content))
}

function New-DemoFile {
    param([object]$Definition, [array]$ExistingManifest)

    $folder = if ([string]::IsNullOrWhiteSpace($Definition.Folder)) { $desktop } else { Join-Path $desktop $Definition.Folder }
    Ensure-Folder -Path $folder

    $targetPath = Join-Path $folder $Definition.Name
    $finalPath = Get-SafeDestinationPath -TargetPath $targetPath -ExistingManifest $ExistingManifest

    try {
        switch ($Definition.Type.ToLower()) {
            "docx" { New-MinimalDocx -Path $finalPath -Paragraphs $Definition.Data }
            "xlsx" { New-MinimalXlsx -Path $finalPath -Rows $Definition.Data }
            "pdf"  { New-MinimalPdf -Path $finalPath -Lines $Definition.Data }
            "zip"  { New-DemoZip -Path $finalPath }
            "jpg"  { New-ImagePlaceholder -Path $finalPath -Description ([string]$Definition.Data) }
            "png"  { New-ImagePlaceholder -Path $finalPath -Description ([string]$Definition.Data) }
            default { New-TextFile -Path $finalPath -Lines ([string[]]$Definition.Data) }
        }

        if (-not (Test-Path -LiteralPath $finalPath)) {
            Write-Host ("No se pudo crear: {0}" -f $finalPath)
            return $null
        }

        $item = Get-Item -LiteralPath $finalPath -Force
        $item.Attributes = [System.IO.FileAttributes]::Archive

        Write-Host ("Preparado: {0}" -f $finalPath)

        return [pscustomobject]@{
            path = $finalPath
            name = $item.Name
            extension = $item.Extension
            size = $item.Length
            sha256 = Get-Sha256Safe -Path $finalPath
            created_by_clickfish = $true
            timestamp = (Get-Date).ToString("s")
            scenario_group = $Definition.Group
            is_primary_demo_file = [bool]$Definition.Primary
        }
    } catch {
        Write-Host ("Error creando {0}: {1}" -f $finalPath, $_.Exception.Message)
        return $null
    }
}

$scenarioFolders = @("Clientes", "Facturas", "Proyectos", "RRHH", "Informes", "Fotos_Evento")
foreach ($sub in $scenarioFolders) {
    Ensure-Folder -Path (Join-Path $desktop $sub)
}

$definitions = New-Object System.Collections.ArrayList

[void]$definitions.Add([pscustomobject]@{ Name='Contrato_Cliente.docx'; Type='docx'; Folder=''; Group='Escritorio'; Primary=$true; Data=@('CONTRATO DE PRESTACION DE SERVICIOS','Reunidos la empresa proveedora y la entidad cliente.','Condiciones principales del servicio, plazos y obligaciones.','Duracion inicial: 12 meses con renovacion automatica.') })
[void]$definitions.Add([pscustomobject]@{ Name='Factura_Proveedor_2026.xlsx'; Type='xlsx'; Folder=''; Group='Escritorio'; Primary=$true; Data=@(@('Concepto','Unidades','Precio','Total'),@('Licencias software','12','89,00','1068,00'),@('Soporte tecnico','6','120,00','720,00'),@('Mantenimiento anual','1','950,00','950,00')) })
[void]$definitions.Add([pscustomobject]@{ Name='Informe_Financiero.pdf'; Type='pdf'; Folder=''; Group='Escritorio'; Primary=$true; Data=@('Informe financiero Q2 2026','Ingresos: 128500 EUR','Gastos operativos: 73400 EUR','Margen estimado: 55100 EUR.') })
[void]$definitions.Add([pscustomobject]@{ Name='Presupuesto_Proyecto.xlsx'; Type='xlsx'; Folder=''; Group='Escritorio'; Primary=$true; Data=@(@('Partida','Descripcion','Coste'),@('Infraestructura','Servidores y comunicaciones','4200'),@('Desarrollo','Adaptaciones plataforma','6800'),@('Seguridad','Auditoria y monitorizacion','2500'),@('Formacion','Sesiones internas','900')) })
[void]$definitions.Add([pscustomobject]@{ Name='Credenciales_VPN.txt'; Type='txt'; Folder=''; Group='Escritorio'; Primary=$true; Data=@('VPN CORPORATIVA - ACCESO INTERNO','Gateway: vpn.empresa-interna.local','Usuario: soporte.operaciones','Clave temporal: Q4-Acceso-Operativo-2026','MFA: requerido') })

$groups = @(
    @{ Folder='Clientes'; Prefix='Cliente'; Exts=@('docx','xlsx','pdf','txt','csv'); Group='Clientes' },
    @{ Folder='Facturas'; Prefix='Factura_2026'; Exts=@('xlsx','pdf','csv','txt'); Group='Facturas' },
    @{ Folder='Proyectos'; Prefix='Proyecto'; Exts=@('docx','xlsx','zip','txt'); Group='Proyectos' },
    @{ Folder='RRHH'; Prefix='Nomina'; Exts=@('pdf','xlsx','docx','csv'); Group='RRHH' },
    @{ Folder='Informes'; Prefix='Informe'; Exts=@('pdf','docx','xlsx','txt'); Group='Informes' },
    @{ Folder='Fotos_Evento'; Prefix='IMG_Evento'; Exts=@('jpg','png','txt','zip'); Group='Fotos_Evento' }
)

$i = 1
while ($definitions.Count -lt $DemoFileCount) {
    foreach ($g in $groups) {
        foreach ($ext in $g.Exts) {
            if ($definitions.Count -ge $DemoFileCount) { break }

            $name = "{0}_{1:000}.{2}" -f $g.Prefix, $i, $ext
            $data = @("Documento interno $($g.Group)", "Referencia $i", "Fecha $(Get-Date -Format 'yyyy-MM-dd')")
            if ($ext -eq 'xlsx') {
                $data = @(@('Concepto','Valor','Estado'),@("Referencia $i",'1250','Pendiente'),@('Revision','OK','Validado'))
            }

            [void]$definitions.Add([pscustomobject]@{
                Name=$name
                Type=$ext
                Folder=$g.Folder
                Group=$g.Group
                Primary=$false
                Data=$data
            })
            $i++
        }
    }
}

$existingManifest = Read-PreparedManifest
$manifestEntries = @()

foreach ($definition in $definitions) {
    $entry = New-DemoFile -Definition $definition -ExistingManifest $existingManifest
    if ($null -ne $entry) {
        $manifestEntries += $entry
    }
}

$manifestEntries | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $manifestPath

Write-Host ""
Write-Host ("Preparacion completada. Archivos preparados: {0}" -f $manifestEntries.Count)
Write-Host ("Manifiesto: {0}" -f $manifestPath)
Write-Host "Abra algunos archivos en el Escritorio antes de ejecutar la demo."
