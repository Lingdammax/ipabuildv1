<#
.SYNOPSIS
    Build & package all ChuniMate V2 Release deliverables into E:\ChuniPort\RELEASE\:
      1. ChuniMate-Windows-x64/ (self-contained Release bundle with V2 chuni_core.dll)
      2. ChuniMate-Android-arm64-v8a-release.apk (signed Release APK with arm64-v8a V2 .so)
      3. ChuniMate-Android-universal-release.apk (signed fat Release APK with arm64-v8a + x86_64 V2 .so)
      4. ChuniMate-iOS-Project/ (clean synced Flutter + Xcode project ready for macOS archive)
    All caches & temp directories are pinned strictly to E:\ChuniPort\toolchain\ (zero C: writes).
    (Windows PowerShell 5.1 compatible)
#>
[CmdletBinding()]
param(
    [string]$ProjectRoot = "",
    [string]$DistDir = "E:\ChuniPort\dist",
    [string]$ReleaseDir = "E:\ChuniPort\RELEASE",
    [switch]$SkipWindows,
    [switch]$SkipAndroid,
    [switch]$SkipIos
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    $ProjectRoot = Split-Path -Parent $PSScriptRoot
}

# Pin all toolchain caches & temp paths to E:\ChuniPort\toolchain\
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

Write-Host "=== Step 1: Sync Latest Native Libraries from $DistDir ==="
& (Join-Path $PSScriptRoot "sync_native_libs.ps1") -DistDir $DistDir -ProjectRoot $ProjectRoot
if ($LASTEXITCODE -ne 0) { throw "sync_native_libs.ps1 failed with exit code $LASTEXITCODE" }

Push-Location $ProjectRoot
try {
    if (-not $SkipWindows) {
        Write-Host ""
        Write-Host "=== Step 2: Build & Package ChuniMate-Windows-x64 ==="
        & $FlutterBin build windows --release
        if ($LASTEXITCODE -ne 0) { throw "flutter build windows --release failed ($LASTEXITCODE)" }

        $winBuildDir = Join-Path $ProjectRoot "build\windows\x64\runner\Release"
        $winDestDir = Join-Path $ReleaseDir "ChuniMate-Windows-x64"
        if (Test-Path -LiteralPath $winDestDir) {
            Remove-Item -LiteralPath $winDestDir -Recurse -Force
        }
        Copy-Item -LiteralPath $winBuildDir -Destination $winDestDir -Recurse -Force

        # Guarantee V2 chuni_core.dll sits beside chuniport_mobile.exe
        $v2Dll = Join-Path $ProjectRoot "windows\native\chuni_core.dll"
        if (Test-Path -LiteralPath $v2Dll) {
            Copy-Item -LiteralPath $v2Dll -Destination (Join-Path $winDestDir "chuni_core.dll") -Force
        }
        $outDll = Join-Path $winDestDir "chuni_core.dll"
        $dllHash = (Get-FileHash -LiteralPath $outDll -Algorithm SHA256).Hash
        Write-Host "  [OK] Windows bundle: $winDestDir (chuni_core.dll SHA256=$dllHash)"
    }

    if (-not $SkipAndroid) {
        Write-Host ""
        Write-Host "=== Step 3: Build & Package Android arm64-v8a + Universal Release APKs ==="
        # 3a. arm64-v8a APK
        & $FlutterBin build apk --release --target-platform android-arm64
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk --release --target-platform android-arm64 failed ($LASTEXITCODE)" }
        $builtApk = Join-Path $ProjectRoot "build\app\outputs\flutter-apk\app-release.apk"
        $arm64Dest = Join-Path $ReleaseDir "ChuniMate-Android-arm64-v8a-release.apk"
        Copy-Item -LiteralPath $builtApk -Destination $arm64Dest -Force
        if (Test-Path -LiteralPath $ApkSigner) {
            & $ApkSigner verify --print-certs $arm64Dest
            if ($LASTEXITCODE -ne 0) { throw "apksigner verify failed for arm64 APK" }
        }
        $arm64Info = Get-Item -LiteralPath $arm64Dest
        $arm64Hash = (Get-FileHash -LiteralPath $arm64Dest -Algorithm SHA256).Hash
        Write-Host ("  [OK] arm64-v8a APK: {0} ({1} bytes, SHA256={2})" -f $arm64Dest, $arm64Info.Length, $arm64Hash)

        # 3b. Universal fat APK (arm64-v8a + x86_64)
        & $FlutterBin build apk --release --target-platform android-arm64,android-x64
        if ($LASTEXITCODE -ne 0) { throw "flutter build apk --release universal failed ($LASTEXITCODE)" }
        $univDest = Join-Path $ReleaseDir "ChuniMate-Android-universal-release.apk"
        Copy-Item -LiteralPath $builtApk -Destination $univDest -Force
        if (Test-Path -LiteralPath $ApkSigner) {
            & $ApkSigner verify --print-certs $univDest
            if ($LASTEXITCODE -ne 0) { throw "apksigner verify failed for universal APK" }
        }
        $univInfo = Get-Item -LiteralPath $univDest
        $univHash = (Get-FileHash -LiteralPath $univDest -Algorithm SHA256).Hash
        Write-Host ("  [OK] Universal APK: {0} ({1} bytes, SHA256={2})" -f $univDest, $univInfo.Length, $univHash)
    }

    if (-not $SkipIos) {
        Write-Host ""
        Write-Host "=== Step 4: Sync ChuniMate-iOS-Project Bundle ==="
        $iosDest = Join-Path $ReleaseDir "ChuniMate-iOS-Project"
        if (Test-Path -LiteralPath $iosDest) {
            Remove-Item -LiteralPath $iosDest -Recurse -Force
        }
        New-Item -ItemType Directory -Path $iosDest -Force | Out-Null

        foreach ($relItem in @("ios", "lib", "shaders", "pubspec.yaml", "pubspec.lock", "analysis_options.yaml")) {
            $srcPath = Join-Path $ProjectRoot $relItem
            if (Test-Path -LiteralPath $srcPath) {
                Copy-Item -LiteralPath $srcPath -Destination (Join-Path $iosDest $relItem) -Recurse -Force
            }
        }
        $iosBuildScript = Join-Path $DistDir "ios\build_ios_xcframework.sh"
        if (Test-Path -LiteralPath $iosBuildScript) {
            $iosScriptsDir = Join-Path $iosDest "ios\scripts"
            if (-not (Test-Path -LiteralPath $iosScriptsDir)) {
                New-Item -ItemType Directory -Path $iosScriptsDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $iosBuildScript -Destination (Join-Path $iosScriptsDir "build_ios_xcframework.sh") -Force
        }
        $iosFileCount = @(Get-ChildItem -LiteralPath $iosDest -Recurse -File).Count
        Write-Host ("  [OK] iOS Project synced: {0} ({1} files)" -f $iosDest, $iosFileCount)
    }
} finally {
    Pop-Location
}

Write-Host ""
Write-Host "=== ChuniMate Release Packaging Complete ==="
exit 0
