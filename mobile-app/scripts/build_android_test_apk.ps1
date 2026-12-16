<#
.SYNOPSIS
    Build & verify all 3 signed Android APKs into E:\ChuniPort\RELEASE\:
      1. ChuniMate-Android-arm64-v8a-release.apk (lean arm64-v8a Release APK)
      2. ChuniMate-Android-universal-release.apk (lean arm64-v8a + x86_64 Release APK)
      3. ChuniMate-Android-universal-with-charts-test.apk (signed universal APK with
         E:\ChuniPort\RELEASE\ChuniMate-Starter-6Songs.chupack bundled for first-boot auto-extraction)

    Preserves lean pubspec.yaml cleanly via try/finally restoration and pins ALL
    caches & temp directories strictly to E:\ChuniPort\toolchain\ (zero C: writes).
    (Windows PowerShell 5.1 compatible)
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = "",
    [string]$DistDir = "E:\ChuniPort\dist",
    [string]$ReleaseDir = "E:\ChuniPort\RELEASE",
    [string]$StarterPackPath = "E:\ChuniPort\RELEASE\ChuniMate-Starter-6Songs.chupack",
    [switch]$SkipLeanApks,
    [switch]$SkipSyncNative
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}

# Pin all toolchain caches & temp paths to E:\ChuniPort\toolchain\ (ZERO C: writes)
$ToolchainRoot = "E:\ChuniPort\toolchain"
$env:JAVA_HOME = "$ToolchainRoot\jdk17"
$env:ANDROID_SDK_ROOT = "$ToolchainRoot\android-sdk"
$env:ANDROID_HOME = "$ToolchainRoot\android-sdk"
$env:ANDROID_USER_HOME = "$ToolchainRoot\android-sdk\.android"
$env:ANDROID_NDK_HOME = "$ToolchainRoot\android-sdk\ndk\27.0.12077973"
$env:GRADLE_USER_HOME = "$ToolchainRoot\gradle"
$env:PUB_CACHE = "$ToolchainRoot\pub-cache"
$env:TEMP = "$ToolchainRoot\tmp"
$env:TMP = "$ToolchainRoot\tmp"

if (-not (Test-Path -LiteralPath $env:TEMP)) {
    New-Item -ItemType Directory -Path $env:TEMP -Force | Out-Null
}
if (-not (Test-Path -LiteralPath $ReleaseDir)) {
    New-Item -ItemType Directory -Path $ReleaseDir -Force | Out-Null
}

$FlutterBin = "E:\flutter\bin\flutter.bat"
$ApkSigner = "$ToolchainRoot\android-sdk\build-tools\35.0.0\apksigner.bat"
$BuiltApk = Join-Path $ProjectRoot "build\app\outputs\flutter-apk\app-release.apk"

function Verify-AndReportApk {
    param(
        [Parameter(Mandatory = $true)][string]$ApkPath,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if (-not (Test-Path -LiteralPath $ApkPath)) {
        throw "Expected APK not found: $ApkPath"
    }
    if (Test-Path -LiteralPath $ApkSigner) {
        & $ApkSigner verify --print-certs $ApkPath
        if ($LASTEXITCODE -ne 0) {
            throw "apksigner verify failed for $Label ($ApkPath)"
        }
    } else {
        throw "apksigner not found at $ApkSigner"
    }
    $info = Get-Item -LiteralPath $ApkPath
    $hash = (Get-FileHash -LiteralPath $ApkPath -Algorithm SHA256).Hash
    $sizeMb = [Math]::Round($info.Length / 1MB, 2)
    Write-Host ("  [OK] {0}: {1} ({2} bytes / {3} MB, SHA256={4})" -f $Label, $ApkPath, $info.Length, $sizeMb, $hash)
}

if (-not $SkipSyncNative) {
    Write-Host "=== Step 1: Sync Latest Native Libraries from $DistDir ==="
    & (Join-Path $PSScriptRoot "sync_native_libs.ps1") -DistDir $DistDir -ProjectRoot $ProjectRoot
    if ($LASTEXITCODE -ne 0) { throw "sync_native_libs.ps1 failed with exit code $LASTEXITCODE" }
}

Push-Location $ProjectRoot
try {
    if (-not $SkipLeanApks) {
        Write-Host ""
        Write-Host "=== Step 2a: Build Lean arm64-v8a Release APK ==="
        & $FlutterBin build apk --release --target-platform android-arm64
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk arm64 failed ($LASTEXITCODE)" }
        $arm64Dest = Join-Path $ReleaseDir "ChuniMate-Android-arm64-v8a-release.apk"
        Copy-Item -LiteralPath $BuiltApk -Destination $arm64Dest -Force
        Verify-AndReportApk -ApkPath $arm64Dest -Label "arm64-v8a Lean Release APK"

        Write-Host ""
        Write-Host "=== Step 2b: Build Lean Universal Release APK (arm64-v8a + x86_64) ==="
        & $FlutterBin build apk --release --target-platform android-arm64,android-x64
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk universal failed ($LASTEXITCODE)" }
        $univDest = Join-Path $ReleaseDir "ChuniMate-Android-universal-release.apk"
        Copy-Item -LiteralPath $BuiltApk -Destination $univDest -Force
        Verify-AndReportApk -ApkPath $univDest -Label "Universal Lean Release APK"
    }

    Write-Host ""
    Write-Host "=== Step 3: Build Bundled-Charts Universal Test APK (6 Playable Songs) ==="
    if (-not (Test-Path -LiteralPath $StarterPackPath)) {
        throw "Starter pack not found at $StarterPackPath"
    }

    $pubspecPath = Join-Path $ProjectRoot "pubspec.yaml"
    $originalPubspecBytes = [System.IO.File]::ReadAllBytes($pubspecPath)
    $stageDir = Join-Path $ProjectRoot "assets\starter_pack"
    $stageFile = Join-Path $stageDir "ChuniMate-Starter-6Songs.chupack"
    $assetsRoot = Join-Path $ProjectRoot "assets"
    $assetsExistedBefore = Test-Path -LiteralPath $assetsRoot

    try {
        if (-not (Test-Path -LiteralPath $stageDir)) {
            New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
        }
        Copy-Item -LiteralPath $StarterPackPath -Destination $stageFile -Force

        $pubspecText = [System.Text.Encoding]::UTF8.GetString($originalPubspecBytes)
        if ($pubspecText -notmatch "assets/starter_pack/ChuniMate-Starter-6Songs\.chupack") {
            $trimmed = $pubspecText.TrimEnd("`r", "`n")
            $patched = $trimmed + "`r`n  assets:`r`n    - assets/starter_pack/ChuniMate-Starter-6Songs.chupack`r`n"
            [System.IO.File]::WriteAllText($pubspecPath, $patched, (New-Object System.Text.UTF8Encoding($false)))
        }

        & $FlutterBin build apk --release --target-platform android-arm64,android-x64
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk universal-with-charts-test failed ($LASTEXITCODE)" }

        $testApkDest = Join-Path $ReleaseDir "ChuniMate-Android-universal-with-charts-test.apk"
        Copy-Item -LiteralPath $BuiltApk -Destination $testApkDest -Force
        Verify-AndReportApk -ApkPath $testApkDest -Label "Universal With-Charts Test APK"
    } finally {
        # Always restore lean pubspec.yaml and clean up temporary staged starter pack
        [System.IO.File]::WriteAllBytes($pubspecPath, $originalPubspecBytes)
        if (Test-Path -LiteralPath $stageDir) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force
        }
        if (-not $assetsExistedBefore -and (Test-Path -LiteralPath $assetsRoot)) {
            $remaining = @(Get-ChildItem -LiteralPath $assetsRoot -Force)
            if ($remaining.Count -eq 0) {
                Remove-Item -LiteralPath $assetsRoot -Force
            }
        }
    }
} finally {
    Pop-Location
}

Write-Host ""
Write-Host "=== All 3 Signed Android APKs Built & Verified Successfully ==="
exit 0
