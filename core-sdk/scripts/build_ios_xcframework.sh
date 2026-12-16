#!/usr/bin/env bash
set -euo pipefail

# ============================================================================
# ChuniPort Core SDK — iOS XCFramework Build Script
#
# Builds static libraries (`libchuni_core.a`) for:
#   - aarch64-apple-ios       (iOS physical devices, arm64)
#   - aarch64-apple-ios-sim   (iOS Simulator on Apple Silicon, arm64)
# and packages them with `ffi_contract.h` + `module.modulemap` into
# `ChuniCore.xcframework` using `xcodebuild -create-xcframework`.
#
# Usage (on macOS with Xcode & Rust installed):
#   ./scripts/build_ios_xcframework.sh [OUTPUT_DIR]
# ============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SDK_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
OUT_DIR="${1:-${SDK_ROOT}/dist/ios}"
HEADER_SRC="${SDK_ROOT}/../contracts/ffi_contract.h"

if [[ ! -f "${HEADER_SRC}" ]]; then
  # Fallback if shipped alongside dist/contracts/ffi_contract.h
  if [[ -f "${SDK_ROOT}/contracts/ffi_contract.h" ]]; then
    HEADER_SRC="${SDK_ROOT}/contracts/ffi_contract.h"
  elif [[ -f "${SCRIPT_DIR}/../contracts/ffi_contract.h" ]]; then
    HEADER_SRC="${SCRIPT_DIR}/../contracts/ffi_contract.h"
  else
    echo "ERROR: Could not locate ffi_contract.h" >&2
    exit 1
  fi
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: Building iOS XCFramework requires macOS with Xcode installed." >&2
  exit 1
fi

command -v cargo >/dev/null 2>&1 || { echo "ERROR: cargo not found in PATH" >&2; exit 1; }
command -v rustup >/dev/null 2>&1 || { echo "ERROR: rustup not found in PATH" >&2; exit 1; }
command -v xcodebuild >/dev/null 2>&1 || { echo "ERROR: xcodebuild not found in PATH" >&2; exit 1; }

IOS_DEVICE_TARGET="aarch64-apple-ios"
IOS_SIM_TARGET="aarch64-apple-ios-sim"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-13.0}"
# CRITICAL (per specs/vfs_ffi_arch.md): Root Cargo.toml sets [profile.release] strip = "symbols".
# Override strip=none for iOS staticlib archives (.a) so ld64 retains all 17 C-ABI symbols.
# Note for Xcode Runner target: pass `-force_load <path>/libchuni_core.a` in OTHER_LDFLAGS so
# DEAD_CODE_STRIPPING does not remove symbols looked up via Dart `DynamicLibrary.process()`.
export CARGO_PROFILE_RELEASE_STRIP=none

echo "==> Ensuring Rust iOS targets are installed..."
rustup target add "${IOS_DEVICE_TARGET}" "${IOS_SIM_TARGET}"

echo "==> Building chuni-ffi staticlib for ${IOS_DEVICE_TARGET} (release)..."
cargo rustc --manifest-path "${SDK_ROOT}/Cargo.toml" -p chuni-ffi --lib --crate-type staticlib --release --target "${IOS_DEVICE_TARGET}"

echo "==> Building chuni-ffi staticlib for ${IOS_SIM_TARGET} (release)..."
cargo rustc --manifest-path "${SDK_ROOT}/Cargo.toml" -p chuni-ffi --lib --crate-type staticlib --release --target "${IOS_SIM_TARGET}"

TARGET_BASE="${CARGO_TARGET_DIR:-${SDK_ROOT}/target}"
DEVICE_LIB="${TARGET_BASE}/${IOS_DEVICE_TARGET}/release/libchuni_core.a"
SIM_LIB="${TARGET_BASE}/${IOS_SIM_TARGET}/release/libchuni_core.a"

if [[ ! -f "${DEVICE_LIB}" ]]; then
  echo "ERROR: Missing device staticlib: ${DEVICE_LIB}" >&2
  exit 1
fi
if [[ ! -f "${SIM_LIB}" ]]; then
  echo "ERROR: Missing simulator staticlib: ${SIM_LIB}" >&2
  exit 1
fi

echo "==> Verifying 10-group C-ABI symbols in ${DEVICE_LIB}..."
REQUIRED_SYMBOLS=(
  _chuni_last_error
  _chuni_string_free
  _chuni_buffer_free
  _chuni_vfs_mount
  _chuni_vfs_unmount
  _chuni_vfs_version_info
  _chuni_catalog_query
  _chuni_chart_load
  _chuni_session_create
  _chuni_session_step
  _chuni_session_result
  _chuni_session_destroy
  _chuni_media_decode_image
  _chuni_media_transcode_audio_to_path
  _chuni_net_load_segatools
  _chuni_net_request
  _chuni_pack_import_or_upgrade
)
NM_OUT="$(nm -gU "${DEVICE_LIB}")"
for sym in "${REQUIRED_SYMBOLS[@]}"; do
  if ! grep -q " ${sym}$" <<< "${NM_OUT}"; then
    echo "ERROR: Missing required C-ABI symbol: ${sym}" >&2
    exit 1
  fi
done
echo "    All ${#REQUIRED_SYMBOLS[@]} C-ABI symbols verified."

STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGING_DIR}"' EXIT

HEADERS_DIR="${STAGING_DIR}/Headers"
mkdir -p "${HEADERS_DIR}"
cp "${HEADER_SRC}" "${HEADERS_DIR}/ffi_contract.h"

cat > "${HEADERS_DIR}/module.modulemap" <<'EOF'
module ChuniCore {
    header "ffi_contract.h"
    export *
}
EOF

mkdir -p "${OUT_DIR}"
XCFRAMEWORK_OUT="${OUT_DIR}/ChuniCore.xcframework"
XCFRAMEWORK_TMP="${OUT_DIR}/ChuniCore.xcframework.tmp"
rm -rf "${XCFRAMEWORK_TMP}"

echo "==> Packaging ${XCFRAMEWORK_OUT}..."
xcodebuild -create-xcframework \
  -library "${DEVICE_LIB}" -headers "${HEADERS_DIR}" \
  -library "${SIM_LIB}" -headers "${HEADERS_DIR}" \
  -output "${XCFRAMEWORK_TMP}"

rm -rf "${XCFRAMEWORK_OUT}"
mv "${XCFRAMEWORK_TMP}" "${XCFRAMEWORK_OUT}"

echo "==> Successfully built ${XCFRAMEWORK_OUT}"
