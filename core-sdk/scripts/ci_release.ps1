param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("M1", "M2", "M3", "V2")]
    [string]$Milestone,

    [string]$CoreSdkRoot = "E:/ChuniPort/core-sdk",
    [string]$ContractsDir = "E:/ChuniPort/contracts",
    [string]$DistDir = "E:/ChuniPort/dist",
    [string]$ReleaseDir = "E:/ChuniPort/RELEASE",
    [string]$MetricsFile = ""
)

$ErrorActionPreference = "Stop"

function Write-Log {
    param([string]$Message)
    $ts = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Write-Host "[$ts] [ci_release:$Milestone] $Message"
}

function Ensure-Directory {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Copy-FileAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestPath
    )
    if (-not (Test-Path -LiteralPath $SourcePath)) {
        throw "Source file missing: $SourcePath"
    }
    $destParent = Split-Path -Parent $DestPath
    Ensure-Directory -Path $destParent
    $tmpPath = "$DestPath.tmp"
    Copy-Item -LiteralPath $SourcePath -Destination $tmpPath -Force
    if (-not (Test-Path -LiteralPath $tmpPath)) {
        throw "Failed to write temp file: $tmpPath"
    }
    Move-Item -LiteralPath $tmpPath -Destination $DestPath -Force
    Write-Log "Published atomically: $DestPath"
}

function Write-TextAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$Content,
        [Parameter(Mandatory = $true)][string]$DestPath
    )
    $destParent = Split-Path -Parent $DestPath
    Ensure-Directory -Path $destParent
    $tmpPath = "$DestPath.tmp"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmpPath, $Content, $utf8NoBom)
    Move-Item -LiteralPath $tmpPath -Destination $DestPath -Force
    Write-Log "Wrote JSON atomically: $DestPath"
}

function Get-FileSha256Lower {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# ---------------------------------------------------------------------------
# 1. Unified Compilation Environment
# ---------------------------------------------------------------------------
$env:CARGO_HOME = "E:/ChuniPort/toolchain/cargo"
$env:RUSTUP_HOME = "E:/ChuniPort/toolchain/rustup"
$env:TEMP = "E:/ChuniPort/toolchain/tmp"
$env:TMP = "E:/ChuniPort/toolchain/tmp"
$env:CARGO_TARGET_DIR = "E:/ChuniPort/toolchain/target/release"

Ensure-Directory -Path $env:TEMP
Ensure-Directory -Path $env:CARGO_TARGET_DIR

$toolchainEnvPath = Join-Path $ContractsDir "toolchain_env.json"
if (Test-Path -LiteralPath $toolchainEnvPath) {
    Write-Log "Loading $toolchainEnvPath"
    $tcEnv = Get-Content -LiteralPath $toolchainEnvPath -Raw | ConvertFrom-Json
    if ($tcEnv.ANDROID_NDK_HOME) {
        $env:ANDROID_NDK_HOME = [string]$tcEnv.ANDROID_NDK_HOME
    }
    if ($tcEnv.ANDROID_NDK_ROOT -and -not $env:ANDROID_NDK_HOME) {
        $env:ANDROID_NDK_HOME = [string]$tcEnv.ANDROID_NDK_ROOT
    }
    if ($tcEnv.JAVA_HOME) {
        $env:JAVA_HOME = [string]$tcEnv.JAVA_HOME
    }
    if ($tcEnv.PATH_PREPEND) {
        $prependStr = ($tcEnv.PATH_PREPEND -join ";")
        $env:PATH = "$prependStr;$env:PATH"
    }
    if ($tcEnv.PATH) {
        $env:PATH = "$($tcEnv.PATH);$env:PATH"
    }
} else {
    Write-Log "WARNING: $toolchainEnvPath not found yet; using fallback E:/ChuniPort/toolchain paths."
}

# Ensure Cargo bin & NDK fallback are on PATH
$cargoBin = "E:\ChuniPort\toolchain\cargo\bin"
if ($env:PATH -notlike "*$cargoBin*") {
    $env:PATH = "$cargoBin;$env:PATH"
}
if (-not $env:ANDROID_NDK_HOME) {
    $ndkFallback = "E:/ChuniPort/toolchain/android-ndk-r27c"
    if (Test-Path -LiteralPath $ndkFallback) {
        $env:ANDROID_NDK_HOME = $ndkFallback
    }
}
if (-not $env:ANDROID_NDK_HOME -or -not (Test-Path -LiteralPath $env:ANDROID_NDK_HOME)) {
    throw "ANDROID_NDK_HOME is not configured or missing: '$($env:ANDROID_NDK_HOME)'"
}

Write-Log "CARGO_HOME=$env:CARGO_HOME"
Write-Log "RUSTUP_HOME=$env:RUSTUP_HOME"
Write-Log "CARGO_TARGET_DIR=$env:CARGO_TARGET_DIR"
Write-Log "ANDROID_NDK_HOME=$env:ANDROID_NDK_HOME"

# ---------------------------------------------------------------------------
# 2. Pure Python PE / ELF Export Symbol Verifier
# ---------------------------------------------------------------------------
$pythonVerifierScript = @'
import json
import struct
import sys

EXPECTED_SYMBOLS = [
    # 1. Error & Memory Management
    "chuni_last_error",
    "chuni_string_free",
    "chuni_buffer_free",
    # 2. Layered VFS Mount
    "chuni_vfs_mount",
    "chuni_vfs_unmount",
    # 3. VFS Version & Layer Metadata
    "chuni_vfs_version_info",
    # 4. Catalog Query
    "chuni_catalog_query",
    # 5. Chart Parse & Timeline Compile
    "chuni_chart_load",
    # 6. Real-Time Judgement Session State Machine
    "chuni_session_create",
    "chuni_session_step",
    "chuni_session_result",
    "chuni_session_destroy",
    # 7. Image Decode
    "chuni_media_decode_image",
    # 8. Audio Transcode / Cache Pipeline
    "chuni_media_transcode_audio_to_path",
    # 9. Network Profile & Sync Client
    "chuni_net_load_segatools",
    "chuni_net_request",
    # 10. Cross-Version Incremental Pack Importer / Upgrader
    "chuni_pack_import_or_upgrade",
]


def read_cstr(data: bytes, offset: int) -> str:
    if offset < 0 or offset >= len(data):
        return ""
    end = data.find(b"\x00", offset)
    if end == -1:
        end = len(data)
    return data[offset:end].decode("utf-8", errors="replace")


def parse_pe_exports(path: str) -> set[str]:
    with open(path, "rb") as f:
        data = f.read()

    if len(data) < 0x40 or data[:2] != b"MZ":
        raise ValueError(f"Not a valid PE file (missing MZ): {path}")

    pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
    if pe_offset + 24 > len(data) or data[pe_offset : pe_offset + 4] != b"PE\x00\x00":
        raise ValueError(f"Not a valid PE file (missing PE signature): {path}")

    _, num_sections, _, _, _, opt_hdr_size, _ = struct.unpack_from(
        "<HHIIIHH", data, pe_offset + 4
    )
    opt_off = pe_offset + 24
    magic = struct.unpack_from("<H", data, opt_off)[0]
    if magic == 0x20B:  # PE32+
        data_dir_off = opt_off + 112
    elif magic == 0x10B:  # PE32
        data_dir_off = opt_off + 96
    else:
        raise ValueError(f"Unknown PE optional header magic 0x{magic:x}: {path}")

    export_rva, export_size = struct.unpack_from("<II", data, data_dir_off)
    if export_rva == 0 or export_size == 0:
        return set()

    sec_off = opt_off + opt_hdr_size
    sections = []
    for i in range(num_sections):
        s_off = sec_off + i * 40
        virt_size, virt_addr, raw_size, raw_ptr = struct.unpack_from(
            "<IIII", data, s_off + 8
        )
        sections.append((virt_addr, max(virt_size, raw_size), raw_ptr))

    def rva_to_offset(rva: int) -> int:
        for va, span, rp in sections:
            if va <= rva < va + span:
                return rp + (rva - va)
        raise ValueError(f"RVA 0x{rva:x} not mapped to any section in {path}")

    exp_off = rva_to_offset(export_rva)
    num_names = struct.unpack_from("<I", data, exp_off + 24)[0]
    names_rva = struct.unpack_from("<I", data, exp_off + 32)[0]
    if num_names == 0 or names_rva == 0:
        return set()

    names_off = rva_to_offset(names_rva)
    exports = set()
    for i in range(num_names):
        name_rva = struct.unpack_from("<I", data, names_off + i * 4)[0]
        name = read_cstr(data, rva_to_offset(name_rva))
        if name:
            exports.add(name)
    return exports


def parse_elf_dynsym_exports(path: str) -> set[str]:
    with open(path, "rb") as f:
        data = f.read()

    if len(data) < 64 or data[:4] != b"\x7fELF":
        raise ValueError(f"Not a valid ELF file: {path}")

    ei_class = data[4]
    ei_data = data[5]
    endian = "<" if ei_data == 1 else ">"

    sections = []
    if ei_class == 2:  # ELF64
        e_shoff = struct.unpack_from(f"{endian}Q", data, 40)[0]
        e_shentsize, e_shnum, _ = struct.unpack_from(f"{endian}HHH", data, 58)
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            (
                sh_name,
                sh_type,
                _sh_flags,
                _sh_addr,
                sh_offset,
                sh_size,
                sh_link,
                _sh_info,
                _sh_addralign,
                sh_entsize,
            ) = struct.unpack_from(f"{endian}IIQQQQIIQQ", data, off)
            sections.append((sh_type, sh_offset, sh_size, sh_link, sh_entsize))
        sym_entry_size_default = 24
    elif ei_class == 1:  # ELF32
        e_shoff = struct.unpack_from(f"{endian}I", data, 32)[0]
        e_shentsize, e_shnum, _ = struct.unpack_from(f"{endian}HHH", data, 46)
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            (
                sh_name,
                sh_type,
                _sh_flags,
                _sh_addr,
                sh_offset,
                sh_size,
                sh_link,
                _sh_info,
                _sh_addralign,
                sh_entsize,
            ) = struct.unpack_from(f"{endian}IIIIIIIIII", data, off)
            sections.append((sh_type, sh_offset, sh_size, sh_link, sh_entsize))
        sym_entry_size_default = 16
    else:
        raise ValueError(f"Unsupported ELF class {ei_class}: {path}")

    dynsym_secs = [s for s in sections if s[0] == 11]  # SHT_DYNSYM = 11
    if not dynsym_secs:
        return set()

    exports = set()
    for _, sh_offset, sh_size, sh_link, sh_entsize in dynsym_secs:
        if sh_link >= len(sections):
            continue
        dynstr_offset = sections[sh_link][1]
        entsize = sh_entsize or sym_entry_size_default
        count = sh_size // entsize
        for i in range(count):
            sym_off = sh_offset + i * entsize
            if ei_class == 2:
                st_name, st_info, _st_other, st_shndx, _st_val, _st_sz = (
                    struct.unpack_from(f"{endian}IBBHQQ", data, sym_off)
                )
            else:
                st_name, _st_val, _st_sz, st_info, _st_other, st_shndx = (
                    struct.unpack_from(f"{endian}IIIBBH", data, sym_off)
                )
            bind = st_info >> 4
            # SHN_UNDEF = 0; STB_GLOBAL = 1, STB_WEAK = 2
            if st_name != 0 and st_shndx != 0 and bind in (1, 2):
                name = read_cstr(data, dynstr_offset + st_name)
                if name:
                    exports.add(name)
    return exports


def main() -> int:
    if len(sys.argv) != 3:
        print("Usage: verify_exports.py <pe|elf> <binary_path>", file=sys.stderr)
        return 2

    fmt = sys.argv[1].lower()
    bin_path = sys.argv[2]
    if fmt == "pe":
        exports = parse_pe_exports(bin_path)
    elif fmt == "elf":
        exports = parse_elf_dynsym_exports(bin_path)
    else:
        print(f"Unsupported format: {fmt}", file=sys.stderr)
        return 2

    missing = [s for s in EXPECTED_SYMBOLS if s not in exports]
    present = [s for s in EXPECTED_SYMBOLS if s in exports]
    result = {
        "path": bin_path,
        "format": fmt,
        "verified": len(missing) == 0,
        "expected_count": len(EXPECTED_SYMBOLS),
        "found_count": len(present),
        "total_exported_symbols": len(exports),
        "missing": missing,
    }
    print(json.dumps(result, ensure_ascii=False))
    return 0 if not missing else 1


if __name__ == "__main__":
    sys.exit(main())
'@

$verifierScriptPath = Join-Path $env:TEMP "chuni_verify_exports.py"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($verifierScriptPath, $pythonVerifierScript, $utf8NoBom)

function Invoke-SymbolCheck {
    param(
        [Parameter(Mandatory = $true)][ValidateSet("pe", "elf")][string]$Format,
        [Parameter(Mandatory = $true)][string]$BinaryPath
    )
    $rawOut = & python $verifierScriptPath $Format $BinaryPath 2>&1
    $exitCode = $LASTEXITCODE
    $outStr = ($rawOut | Out-String).Trim()
    if ($exitCode -ne 0) {
        throw "Symbol verification FAILED for $BinaryPath ($Format): $outStr"
    }
    $parsed = $outStr | ConvertFrom-Json
    Write-Log "Symbol check PASSED for $($BinaryPath): $($parsed.found_count)/$($parsed.expected_count) symbols present."
    return $parsed
}

# ---------------------------------------------------------------------------
# 3. Build chuni-ffi Targets & Verify Exports
# ---------------------------------------------------------------------------
Push-Location $CoreSdkRoot
try {
    Write-Log "Building chuni-ffi (Windows x86_64-pc-windows-msvc release)..."
    & cargo build --release -p chuni-ffi --target x86_64-pc-windows-msvc
    if ($LASTEXITCODE -ne 0) { throw "cargo build win-x64 failed with exit code $LASTEXITCODE" }

    $winDllSrc = Join-Path $env:CARGO_TARGET_DIR "x86_64-pc-windows-msvc/release/chuni_core.dll"
    $winDllDst = Join-Path $DistDir "win-x64/chuni_core.dll"
    Copy-FileAtomic -SourcePath $winDllSrc -DestPath $winDllDst
    $winSymCheck = Invoke-SymbolCheck -Format "pe" -BinaryPath $winDllDst

    Write-Log "Building chuni-ffi (Android arm64-v8a release)..."
    & cargo ndk -t arm64-v8a build --release -p chuni-ffi
    if ($LASTEXITCODE -ne 0) { throw "cargo ndk arm64-v8a failed with exit code $LASTEXITCODE" }

    $arm64SoSrc = Join-Path $env:CARGO_TARGET_DIR "aarch64-linux-android/release/libchuni_core.so"
    $arm64SoDst = Join-Path $DistDir "android/arm64-v8a/libchuni_core.so"
    Copy-FileAtomic -SourcePath $arm64SoSrc -DestPath $arm64SoDst
    $arm64SymCheck = Invoke-SymbolCheck -Format "elf" -BinaryPath $arm64SoDst

    Write-Log "Building chuni-ffi (Android x86_64 release)..."
    & cargo ndk -t x86_64 build --release -p chuni-ffi
    if ($LASTEXITCODE -ne 0) { throw "cargo ndk x86_64 failed with exit code $LASTEXITCODE" }

    $x86_64SoSrc = Join-Path $env:CARGO_TARGET_DIR "x86_64-linux-android/release/libchuni_core.so"
    $x86_64SoDst = Join-Path $DistDir "android/x86_64/libchuni_core.so"
    Copy-FileAtomic -SourcePath $x86_64SoSrc -DestPath $x86_64SoDst
    $x86_64SymCheck = Invoke-SymbolCheck -Format "elf" -BinaryPath $x86_64SoDst

    # -----------------------------------------------------------------------
    # 4. Sync iOS script, Dart bindings, C-ABI header
    # -----------------------------------------------------------------------
    $iosSrc = Join-Path $CoreSdkRoot "scripts/build_ios_xcframework.sh"
    $iosDst = Join-Path $DistDir "ios/build_ios_xcframework.sh"
    Copy-FileAtomic -SourcePath $iosSrc -DestPath $iosDst

    $dartSrc = Join-Path $CoreSdkRoot "bindings/dart/chuni_core_bindings.dart"
    $dartDst = Join-Path $DistDir "dart/chuni_core_bindings.dart"
    Copy-FileAtomic -SourcePath $dartSrc -DestPath $dartDst

    $hdrSrc = Join-Path $ContractsDir "ffi_contract.h"
    $hdrDst = Join-Path $DistDir "contracts/ffi_contract.h"
    Copy-FileAtomic -SourcePath $hdrSrc -DestPath $hdrDst

    # -----------------------------------------------------------------------
    # 5. M3 / V2 Extra Deliverables: chuni-packer.exe + smoke test
    # -----------------------------------------------------------------------
    $packerDst = Join-Path $ReleaseDir "chuni-packer.exe"
    $packerHelpOk = $false
    $packerVerifyHelpOk = $false
    if ($Milestone -eq "M3" -or $Milestone -eq "V2") {
        Write-Log "Building chuni-packer (Windows x86_64-pc-windows-msvc release)..."
        & cargo build --release -p chuni-packer --target x86_64-pc-windows-msvc
        if ($LASTEXITCODE -ne 0) { throw "cargo build chuni-packer failed with exit code $LASTEXITCODE" }

        $packerSrc = Join-Path $env:CARGO_TARGET_DIR "x86_64-pc-windows-msvc/release/chuni-packer.exe"
        Copy-FileAtomic -SourcePath $packerSrc -DestPath $packerDst

        Write-Log "Smoke testing chuni-packer.exe --help..."
        $helpOut = & $packerDst --help 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "chuni-packer.exe --help failed (exit $LASTEXITCODE): $helpOut"
        }
        $packerHelpOk = $true

        Write-Log "Smoke testing chuni-packer.exe verify --help..."
        $verifyHelpOut = & $packerDst verify --help 2>&1
        if ($LASTEXITCODE -eq 0) {
            $packerVerifyHelpOk = $true
        } else {
            Write-Log "Note: chuni-packer.exe verify --help returned $LASTEXITCODE"
        }
    }

    # -----------------------------------------------------------------------
    # 6. Collect SHA-256 & Write CORE_STATUS.json
    # -----------------------------------------------------------------------
    $artifactMap = [ordered]@{
        "win-x64/chuni_core.dll" = [ordered]@{
            path       = $winDllDst
            sha256     = (Get-FileSha256Lower $winDllDst)
            size_bytes = (Get-Item -LiteralPath $winDllDst).Length
        }
        "android/arm64-v8a/libchuni_core.so" = [ordered]@{
            path       = $arm64SoDst
            sha256     = (Get-FileSha256Lower $arm64SoDst)
            size_bytes = (Get-Item -LiteralPath $arm64SoDst).Length
        }
        "android/x86_64/libchuni_core.so" = [ordered]@{
            path       = $x86_64SoDst
            sha256     = (Get-FileSha256Lower $x86_64SoDst)
            size_bytes = (Get-Item -LiteralPath $x86_64SoDst).Length
        }
        "ios/build_ios_xcframework.sh" = [ordered]@{
            path       = $iosDst
            sha256     = (Get-FileSha256Lower $iosDst)
            size_bytes = (Get-Item -LiteralPath $iosDst).Length
        }
        "dart/chuni_core_bindings.dart" = [ordered]@{
            path       = $dartDst
            sha256     = (Get-FileSha256Lower $dartDst)
            size_bytes = (Get-Item -LiteralPath $dartDst).Length
        }
        "contracts/ffi_contract.h" = [ordered]@{
            path       = $hdrDst
            sha256     = (Get-FileSha256Lower $hdrDst)
            size_bytes = (Get-Item -LiteralPath $hdrDst).Length
        }
    }

    if (($Milestone -eq "M3" -or $Milestone -eq "V2") -and (Test-Path -LiteralPath $packerDst)) {
        $artifactMap["RELEASE/chuni-packer.exe"] = [ordered]@{
            path       = $packerDst
            sha256     = (Get-FileSha256Lower $packerDst)
            size_bytes = (Get-Item -LiteralPath $packerDst).Length
        }
    }

    if ($Milestone -eq "V2") {
        $batFileName = "$([char]0x4E00)$([char]0x952E)$([char]0x751F)$([char]0x6210)$([char]0x5168)$([char]0x66F2)$([char]0x5E93)$([char]0x6EE1)$([char]0x8840)$([char]0x624B)$([char]0x673A)$([char]0x5305).bat"
        $v2ExtraArtifacts = [ordered]@{
            "ui_atlas_manifest.json"                   = (Join-Path $DistDir "ui_atlas_manifest.json")
            "extracted_ui_kit/arcade_gfx_manifest.json" = (Join-Path $DistDir "extracted_ui_kit/arcade_gfx_manifest.json")
            "extracted_audio_kit/audio_kit_manifest.json" = (Join-Path $DistDir "extracted_audio_kit/audio_kit_manifest.json")
            "RELEASE/ChuniMate-Authentic-40Songs.chupack" = (Join-Path $ReleaseDir "ChuniMate-Authentic-40Songs.chupack")
            "RELEASE/$batFileName"                     = (Join-Path $ReleaseDir $batFileName)
        }
        foreach ($entry in $v2ExtraArtifacts.GetEnumerator()) {
            $itemPath = $entry.Value
            if (-not (Test-Path -LiteralPath $itemPath)) {
                throw "Required V2 deliverable missing: $itemPath"
            }
            $artifactMap[$entry.Key] = [ordered]@{
                path       = $itemPath
                sha256     = (Get-FileSha256Lower $itemPath)
                size_bytes = (Get-Item -LiteralPath $itemPath).Length
            }
        }
    }

    $utcNow = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $coreStatus = [ordered]@{
        milestone           = $Milestone
        timestamp_utc       = $utcNow
        symbol_verification = [ordered]@{
            win_x64         = $winSymCheck
            android_arm64   = $arm64SymCheck
            android_x86_64  = $x86_64SymCheck
        }
        artifacts           = $artifactMap
    }

    $coreStatusPath = Join-Path $DistDir "CORE_STATUS.json"
    Write-TextAtomic -Content ($coreStatus | ConvertTo-Json -Depth 10) -DestPath $coreStatusPath

    # -----------------------------------------------------------------------
    # 7. M3 CORE_READY_V1.json / V2 CORE_READY_V2_AUTHENTIC.json
    # -----------------------------------------------------------------------
    if ($Milestone -eq "M3") {
        $metricsData = $null
        if ($MetricsFile -and (Test-Path -LiteralPath $MetricsFile)) {
            $metricsData = Get-Content -LiteralPath $MetricsFile -Raw | ConvertFrom-Json
        }
        $readyV1 = [ordered]@{
            version             = "1.0.0"
            milestone           = "M3"
            ready               = $true
            timestamp_utc       = $utcNow
            symbol_verification = $coreStatus.symbol_verification
            packer_smoke_test   = [ordered]@{
                binary          = $packerDst
                help_exit_zero  = $packerHelpOk
                verify_help_ok  = $packerVerifyHelpOk
            }
            acceptance_summary  = $metricsData
            artifacts           = $artifactMap
        }
        $readyV1Path = Join-Path $DistDir "CORE_READY_V1.json"
        Write-TextAtomic -Content ($readyV1 | ConvertTo-Json -Depth 10) -DestPath $readyV1Path
    }

    if ($Milestone -eq "V2") {
        $metricsData = $null
        if ($MetricsFile -and (Test-Path -LiteralPath $MetricsFile)) {
            $metricsData = Get-Content -LiteralPath $MetricsFile -Raw | ConvertFrom-Json
        }
        $readyV2 = [ordered]@{
            version             = "2.0.0"
            milestone           = "V2"
            ready               = $true
            timestamp_utc       = $utcNow
            symbol_verification = $coreStatus.symbol_verification
            packer_smoke_test   = [ordered]@{
                binary          = $packerDst
                help_exit_zero  = $packerHelpOk
                verify_help_ok  = $packerVerifyHelpOk
            }
            acceptance_summary  = $metricsData
            artifacts           = $artifactMap
        }
        $readyV2Path = Join-Path $DistDir "CORE_READY_V2_AUTHENTIC.json"
        Write-TextAtomic -Content ($readyV2 | ConvertTo-Json -Depth 10) -DestPath $readyV2Path
    }

    Write-Log "Milestone $Milestone release completed successfully."
}
finally {
    Pop-Location
}
