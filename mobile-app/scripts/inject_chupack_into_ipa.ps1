<#
.SYNOPSIS
  Injects a local `.chupack` archive into an unsigned ChuniMate iOS `.ipa`
  under `Payload/Runner.app/BundledPack/<PackFileName>` using streaming ZIP64
  (ZIP_STORED) while preserving all Mach-O Unix executable permissions & symlinks.

.DESCRIPTION
  ChuniMate iOS automatically discovers and imports any `.chupack` located in
  `Payload/Runner.app/BundledPack/*.chupack` on first launch (as well as any
  `.chupack` placed in iPhone `Files -> On My iPhone -> ChuniMate`).
  No copyrighted game assets ever touch GitHub: this script runs 100% locally.

.EXAMPLE
  .\scripts\inject_chupack_into_ipa.ps1 `
    -BaseIpa "E:\ChuniPort\RELEASE\ChuniMate-iOS-arm64.ipa" `
    -Chupack "E:\ChuniPort\RELEASE\ChuniMate-Starter-6Songs.chupack" `
    -OutIpa  "E:\ChuniPort\RELEASE\ChuniMate-iOS-arm64-6Songs-Test.ipa"

.EXAMPLE
  .\scripts\inject_chupack_into_ipa.ps1 `
    -BaseIpa "E:\ChuniPort\RELEASE\ChuniMate-iOS-arm64.ipa" `
    -Chupack "E:\ChuniPort\RELEASE\ChuniMate-Authentic-FullLibrary.chupack" `
    -OutIpa  "E:\ChuniPort\RELEASE\ChuniMate-iOS-arm64-FullLibrary.ipa"
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$BaseIpa,

  [Parameter(Mandatory = $true)]
  [string]$Chupack,

  [Parameter(Mandatory = $true)]
  [string]$OutIpa
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $BaseIpa -PathType Leaf)) {
  throw "Base IPA not found: $BaseIpa"
}
if (-not (Test-Path -LiteralPath $Chupack -PathType Leaf)) {
  throw "Chupack file not found: $Chupack"
}

$baseIpaFull = (Resolve-Path -LiteralPath $BaseIpa).Path
$chupackFull = (Resolve-Path -LiteralPath $Chupack).Path
$outDir = Split-Path -Parent $OutIpa
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
  New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}
$outIpaFull = [System.IO.Path]::GetFullPath($OutIpa)

$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) {
  $pythonCmd = Get-Command python3 -ErrorAction SilentlyContinue
}
if (-not $pythonCmd) {
  throw "Python 3 is required for lossless Unix-permission-preserving ZIP64 IPA injection."
}

$pyScript = @'
import os
import shutil
import sys
import zipfile

base_ipa, chupack_path, out_ipa = sys.argv[1], sys.argv[2], sys.argv[3]
pack_name = os.path.basename(chupack_path)
pack_size = os.path.getsize(chupack_path)
target_entry = f"Payload/Runner.app/BundledPack/{pack_name}"
tmp_out = out_ipa + ".tmp"

CHUNK = 4 * 1024 * 1024  # 4 MiB streaming chunks (ZIP64 safe for >7 GB packs)

if os.path.exists(tmp_out):
    os.remove(tmp_out)

try:
    with zipfile.ZipFile(base_ipa, "r") as zin, zipfile.ZipFile(
        tmp_out, "w", compression=zipfile.ZIP_DEFLATED, allowZip64=True
    ) as zout:
        copied = 0
        for info in zin.infolist():
            norm = info.filename.replace("\\", "/")
            if norm.startswith("Payload/Runner.app/BundledPack/") and norm.lower().endswith(".chupack"):
                continue
            new_info = zipfile.ZipInfo(filename=info.filename, date_time=info.date_time)
            new_info.compress_type = info.compress_type
            new_info.create_system = info.create_system
            new_info.external_attr = info.external_attr
            new_info.internal_attr = info.internal_attr
            new_info.flag_bits = info.flag_bits & ~0x08  # clear data-descriptor bit
            if info.is_dir():
                zout.writestr(new_info, b"")
            else:
                with zin.open(info, "r") as src, zout.open(new_info, "w", force_zip64=True) as dst:
                    shutil.copyfileobj(src, dst, length=CHUNK)
            copied += 1

        # Add BundledPack directory marker and stream-store the .chupack with ZIP64
        dir_info = zipfile.ZipInfo("Payload/Runner.app/BundledPack/")
        dir_info.create_system = 3  # Unix
        dir_info.external_attr = (0o40755 << 16)
        zout.writestr(dir_info, b"")

        pack_info = zipfile.ZipInfo(target_entry)
        pack_info.compress_type = zipfile.ZIP_STORED
        pack_info.create_system = 3  # Unix
        pack_info.external_attr = (0o100644 << 16)
        pack_info.file_size = pack_size

        with open(chupack_path, "rb") as fsrc, zout.open(pack_info, "w", force_zip64=True) as fdst:
            shutil.copyfileobj(fsrc, fdst, length=CHUNK)

    os.replace(tmp_out, out_ipa)
    print(f"OK: copied={copied} base entries, injected={target_entry} ({pack_size:,} bytes)")
finally:
    if os.path.exists(tmp_out):
        try:
            os.remove(tmp_out)
        except OSError:
            pass
'@

$tmpPy = Join-Path (Split-Path -Parent $outIpaFull) ".chunimate_inject_ipa_$PID.py"
try {
  [System.IO.File]::WriteAllText($tmpPy, $pyScript, (New-Object System.Text.UTF8Encoding($false)))
  & $pythonCmd.Source $tmpPy $baseIpaFull $chupackFull $outIpaFull
  if ($LASTEXITCODE -ne 0) {
    throw "IPA injection failed with exit code $LASTEXITCODE"
  }
} finally {
  if (Test-Path -LiteralPath $tmpPy) { Remove-Item -LiteralPath $tmpPy -Force }
}

$outInfo = Get-Item -LiteralPath $outIpaFull
$sha256 = (Get-FileHash -LiteralPath $outIpaFull -Algorithm SHA256).Hash
Write-Host ("Output IPA : {0}" -f $outInfo.FullName)
Write-Host ("Size       : {0:N0} bytes ({1:N2} MB)" -f $outInfo.Length, ($outInfo.Length / 1MB))
Write-Host ("SHA-256    : {0}" -f $sha256)
