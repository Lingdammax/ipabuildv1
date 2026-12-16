<#
.SYNOPSIS
    Scan E:\ChuniPort\dist\ and synchronize the latest native chuni_core libraries
    into Windows, Android jniLibs, and iOS Frameworks, then emit a SHA-256 hash manifest.
    (Windows PowerShell 5.1 compatible)
#>
[CmdletBinding()]
param(
    [string]$DistDir = "E:\ChuniPort\dist",
    [string]$ProjectRoot = "",
    [string]$ManifestOut = "",
    [switch]$Strict
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}

Write-Host "[ChuniMate] Native Library Sync"
Write-Host "  DistDir     : $DistDir"
Write-Host "  ProjectRoot : $ProjectRoot"

$AllDistFiles = @()
if (Test-Path -LiteralPath $DistDir) {
    $AllDistFiles = @(Get-ChildItem -LiteralPath $DistDir -Recurse -File -ErrorAction SilentlyContinue)
} else {
    Write-Warning "[ChuniMate] DistDir does not exist yet: $DistDir"
}

function Find-LatestArtifact {
    param(
        [object[]]$Files,
        [string]$FileName,
        [string]$IncludePathRegex = "",
        [string]$ExcludePathRegex = ""
    )

    $matched = @($Files | Where-Object { $_.Name -ieq $FileName -and $_.Length -gt 0 })
    if (-not [string]::IsNullOrWhiteSpace($IncludePathRegex)) {
        $matched = @($matched | Where-Object { $_.FullName -imatch $IncludePathRegex })
    }
    if (-not [string]::IsNullOrWhiteSpace($ExcludePathRegex)) {
        $matched = @($matched | Where-Object { $_.FullName -inotmatch $ExcludePathRegex })
    }
    if ($matched.Count -eq 0) {
        return $null
    }
    return ($matched | Sort-Object -Property LastWriteTimeUtc -Descending | Select-Object -First 1)
}

$Targets = @(
    [PSCustomObject]@{
        TargetName       = "windows-x64"
        FileName         = "chuni_core.dll"
        IncludePathRegex = ""
        ExcludePathRegex = "(?i)(x86\\|win32)"
        DestPath         = Join-Path $ProjectRoot "windows\native\chuni_core.dll"
    },
    [PSCustomObject]@{
        TargetName       = "android-arm64-v8a"
        FileName         = "libchuni_core.so"
        IncludePathRegex = "(?i)(arm64-v8a|aarch64)"
        ExcludePathRegex = ""
        DestPath         = Join-Path $ProjectRoot "android\app\src\main\jniLibs\arm64-v8a\libchuni_core.so"
    },
    [PSCustomObject]@{
        TargetName       = "android-x86_64"
        FileName         = "libchuni_core.so"
        IncludePathRegex = "(?i)(x86_64|amd64)"
        ExcludePathRegex = ""
        DestPath         = Join-Path $ProjectRoot "android\app\src\main\jniLibs\x86_64\libchuni_core.so"
    },
    [PSCustomObject]@{
        TargetName       = "ios-arm64"
        FileName         = "libchuni_core.a"
        IncludePathRegex = ""
        ExcludePathRegex = "(?i)simulator"
        DestPath         = Join-Path $ProjectRoot "ios\Frameworks\libchuni_core.a"
    }
)

$ManifestRows = @()
$SyncedCount = 0
$UpToDateCount = 0
$MissingCount = 0

foreach ($t in $Targets) {
    $src = Find-LatestArtifact `
        -Files $AllDistFiles `
        -FileName $t.FileName `
        -IncludePathRegex $t.IncludePathRegex `
        -ExcludePathRegex $t.ExcludePathRegex

    if ($null -ne $src) {
        $destDir = Split-Path -Parent $t.DestPath
        if (-not (Test-Path -LiteralPath $destDir)) {
            New-Item -ItemType Directory -Path $destDir -Force | Out-Null
        }
        $srcHash = (Get-FileHash -LiteralPath $src.FullName -Algorithm SHA256).Hash
        $existingHash = ""
        if (Test-Path -LiteralPath $t.DestPath) {
            $existingHash = (Get-FileHash -LiteralPath $t.DestPath -Algorithm SHA256).Hash
        }
        if ($existingHash -ieq $srcHash) {
            $statusLabel = "UP_TO_DATE"
            $UpToDateCount++
        } else {
            Copy-Item -LiteralPath $src.FullName -Destination $t.DestPath -Force
            $statusLabel = "SYNCED"
            $SyncedCount++
        }
        $item = Get-Item -LiteralPath $t.DestPath
        $ManifestRows += [PSCustomObject]@{
            Target      = $t.TargetName
            Status      = $statusLabel
            SizeBytes   = $item.Length
            SHA256      = $srcHash
            Source      = $src.FullName
            Destination = $t.DestPath
            UpdatedUtc  = $item.LastWriteTimeUtc.ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    } elseif (Test-Path -LiteralPath $t.DestPath) {
        $hash = (Get-FileHash -LiteralPath $t.DestPath -Algorithm SHA256).Hash
        $item = Get-Item -LiteralPath $t.DestPath
        $ManifestRows += [PSCustomObject]@{
            Target      = $t.TargetName
            Status      = "EXISTING"
            SizeBytes   = $item.Length
            SHA256      = $hash
            Source      = "(not in dist; kept existing)"
            Destination = $t.DestPath
            UpdatedUtc  = $item.LastWriteTimeUtc.ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    } else {
        $MissingCount++
        $ManifestRows += [PSCustomObject]@{
            Target      = $t.TargetName
            Status      = "MISSING"
            SizeBytes   = 0
            SHA256      = "-"
            Source      = "-"
            Destination = $t.DestPath
            UpdatedUtc  = "-"
        }
    }
}

# Optional: audit V2 Authentic markers, extracted asset kits, and .chupack packages
$ReleaseDir = Join-Path (Split-Path -Parent $DistDir) "RELEASE"
$CoreV2Path = Join-Path $DistDir "CORE_READY_V2_AUTHENTIC.json"
$CoreV1Path = Join-Path $DistDir "CORE_READY_V1.json"
$UiKitDir = Join-Path $DistDir "extracted_ui_kit"
$AudioKitDir = Join-Path $DistDir "extracted_audio_kit"

Write-Host ""
Write-Host "=== ChuniMate Dist & Authentic Asset Audit ==="
Write-Host ("  CORE_READY_V2_AUTHENTIC.json : {0}" -f ($(if (Test-Path -LiteralPath $CoreV2Path) { "PRESENT" } else { "NOT YET PRESENT" })))
Write-Host ("  CORE_READY_V1.json           : {0}" -f ($(if (Test-Path -LiteralPath $CoreV1Path) { "PRESENT" } else { "MISSING" })))
Write-Host ("  extracted_ui_kit             : {0}" -f ($(if (Test-Path -LiteralPath $UiKitDir) { "PRESENT (" + @(Get-ChildItem -LiteralPath $UiKitDir -Recurse -File -ErrorAction SilentlyContinue).Count + " files)" } else { "NOT YET PRESENT" })))
Write-Host ("  extracted_audio_kit          : {0}" -f ($(if (Test-Path -LiteralPath $AudioKitDir) { "PRESENT (" + @(Get-ChildItem -LiteralPath $AudioKitDir -Recurse -File -ErrorAction SilentlyContinue).Count + " files)" } else { "NOT YET PRESENT" })))

$Chupacks = @()
foreach ($scanDir in @($DistDir, $ReleaseDir)) {
    if (Test-Path -LiteralPath $scanDir) {
        $Chupacks += @(Get-ChildItem -LiteralPath $scanDir -Filter "*.chupack" -File -ErrorAction SilentlyContinue)
    }
}
if ($Chupacks.Count -eq 0) {
    Write-Host "  .chupack archives            : NONE FOUND (watching for ChuniMate-Authentic-40Songs.chupack)"
} else {
    foreach ($cp in $Chupacks) {
        $cpHash = (Get-FileHash -LiteralPath $cp.FullName -Algorithm SHA256).Hash
        Write-Host ("  .chupack                     : {0} ({1} bytes, SHA256={2})" -f $cp.FullName, $cp.Length, $cpHash)
    }
}

# Optional: sync ChuniCore.xcframework directory if present under DistDir
if (Test-Path -LiteralPath $DistDir) {
    $xcfw = Get-ChildItem -LiteralPath $DistDir -Recurse -Directory -Filter "ChuniCore.xcframework" -ErrorAction SilentlyContinue |
        Sort-Object -Property LastWriteTimeUtc -Descending |
        Select-Object -First 1
    if ($null -ne $xcfw) {
        $xcfwDest = Join-Path $ProjectRoot "ios\Frameworks\ChuniCore.xcframework"
        $xcfwParent = Split-Path -Parent $xcfwDest
        if (-not (Test-Path -LiteralPath $xcfwParent)) {
            New-Item -ItemType Directory -Path $xcfwParent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $xcfwDest) {
            Remove-Item -LiteralPath $xcfwDest -Recurse -Force
        }
        Copy-Item -LiteralPath $xcfw.FullName -Destination $xcfwDest -Recurse -Force
        $SyncedCount++
        $ManifestRows += [PSCustomObject]@{
            Target      = "ios-xcframework"
            Status      = "SYNCED"
            SizeBytes   = 0
            SHA256      = "(directory)"
            Source      = $xcfw.FullName
            Destination = $xcfwDest
            UpdatedUtc  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    }
}

Write-Host ""
Write-Host "=== ChuniMate Native Library Hash Manifest ==="
$ManifestRows | Format-Table -Property Target, Status, SizeBytes, SHA256 -AutoSize | Out-String | Write-Host

foreach ($row in $ManifestRows) {
    if ($row.Status -eq "SYNCED") {
        Write-Host ("  [OK] {0}: {1} -> {2}" -f $row.Target, $row.Source, $row.Destination)
    }
}

if (-not [string]::IsNullOrWhiteSpace($ManifestOut)) {
    $manifestDir = Split-Path -Parent $ManifestOut
    if (-not [string]::IsNullOrWhiteSpace($manifestDir) -and (-not (Test-Path -LiteralPath $manifestDir))) {
        New-Item -ItemType Directory -Path $manifestDir -Force | Out-Null
    }
    $json = $ManifestRows | ConvertTo-Json -Depth 4
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($ManifestOut, $json + "`n", $utf8NoBom)
    Write-Host "[ChuniMate] Hash manifest written to: $ManifestOut"
}

Write-Host ("[ChuniMate] Summary: synced={0}, up_to_date={1}, missing={2}" -f $SyncedCount, $UpToDateCount, $MissingCount)

if ($Strict.IsPresent -and $MissingCount -gt 0) {
    Write-Error "[ChuniMate] Strict mode failed: $MissingCount native library target(s) missing."
    exit 1
}

exit 0
