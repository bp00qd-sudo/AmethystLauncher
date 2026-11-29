#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
source "${ROOT_DIR}/VERSION_PINS.env"

OUT_DIR="${1:-${SCRIPT_DIR}/dist}"
mkdir -p "${OUT_DIR}"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
SIDECAR_COMMIT="${SIDECAR_COMMIT:-$(git -C "${ROOT_DIR}" rev-parse --short=12 HEAD 2>/dev/null || echo dev)}"

echo "=== Building metal4-sidecar ==="
echo "SDK_PATH=${SDK_PATH}"
echo "AIR_BASE_COMMIT=${AIR_BASE_COMMIT} SIDECAR_COMMIT=${SIDECAR_COMMIT} MOLTENVK=${MOLTENVK_VERSION} ABI=${AME_SIDECAR_ABI_VERSION}"

# 1. Compile Metal 4 compute shader (.metallib)
xcrun -sdk iphoneos metal -std=metal4.0 -O2 -mios-version-min=26.0 \
    -c "${SCRIPT_DIR}/shaders/m0_marker.metal" \
    -o "${OUT_DIR}/m0_marker.air"
xcrun -sdk iphoneos metallib "${OUT_DIR}/m0_marker.air" -o "${OUT_DIR}/m0_marker.metallib"
rm -f "${OUT_DIR}/m0_marker.air"

PACK_DIR="${SCRIPT_DIR}/packs/amethyst.sun-shadow"
PACK_NAME="amethyst.sun-shadow.metal4pack"
PACK_TMP="$(mktemp -d)"
trap 'rm -rf -- "$PACK_TMP"' EXIT
xcrun -sdk iphoneos metal -std=metal4.0 -O2 -fno-fast-math -mios-version-min=26.0 \
    -c "${PACK_DIR}/lighting.metal" -o "${PACK_TMP}/lighting.air"
xcrun -sdk iphoneos metallib "${PACK_TMP}/lighting.air" -o "${PACK_TMP}/lighting.metallib"
cp "${PACK_DIR}/pipeline.json" "${PACK_DIR}/lighting.metal" "${PACK_TMP}/"
# Normalize ZIP entry timestamps, mode and order so the pack has a stable content hash.
python3 - "$PACK_TMP" "${OUT_DIR}/${PACK_NAME}" <<'PY'
import pathlib
import sys
import zipfile

source, output = map(pathlib.Path, sys.argv[1:])
with zipfile.ZipFile(output, "w") as archive:
    for name in ("pipeline.json", "lighting.metal", "lighting.metallib"):
        member = zipfile.ZipInfo(name)
        member.create_system = 3
        member.external_attr = 0o100644 << 16
        archive.writestr(member, (source / name).read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
PY

# 2. Build libamethyst_vulkan_shim.dylib (minos 14.0, ZERO MTL4 symbols)
clang++ -dynamiclib -arch arm64 -isysroot "${SDK_PATH}" \
    -miphoneos-version-min=14.0 \
    -x objective-c++ -std=gnu++17 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter \
    -fvisibility=hidden -fvisibility-inlines-hidden \
    -I"${SCRIPT_DIR}/include" \
    -Wl,-install_name,@rpath/libamethyst_vulkan_shim.dylib \
    -Wl,-exported_symbols_list,"${SCRIPT_DIR}/exports/vulkan_shim.exports" \
    -framework Foundation -framework Metal \
    "${SCRIPT_DIR}/src/vulkan_shim.mm" \
    -o "${OUT_DIR}/libamethyst_vulkan_shim.dylib"

# 3. Build libamethyst_metal4_rt.dylib (minos 26.0, Metal 4 + MetalFX)
clang++ -dynamiclib -arch arm64 -isysroot "${SDK_PATH}" \
    -miphoneos-version-min=26.0 \
    -x objective-c++ -std=gnu++17 -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter \
    -fvisibility=hidden -fvisibility-inlines-hidden \
    -DAME_AIR_COMMIT_STR="\"${AIR_BASE_COMMIT}\"" \
    -DAME_SIDECAR_COMMIT_STR="\"${SIDECAR_COMMIT}\"" \
    -DAME_MVK_VERSION_STR="\"${MOLTENVK_VERSION}\"" \
    -I"${SCRIPT_DIR}/include" \
    -Wl,-install_name,@rpath/libamethyst_metal4_rt.dylib \
    -Wl,-exported_symbols_list,"${SCRIPT_DIR}/exports/metal4_rt.exports" \
    -framework Foundation -framework Metal -framework MetalFX -framework QuartzCore \
    "${SCRIPT_DIR}/src/m0_sidecar.mm" \
    -o "${OUT_DIR}/libamethyst_metal4_rt.dylib"

# 4. Verify Mach-O minos and exported symbol whitelists
echo "=== Verifying Mach-O build versions ==="
vtool -show-build "${OUT_DIR}/libamethyst_vulkan_shim.dylib"
vtool -show-build "${OUT_DIR}/libamethyst_metal4_rt.dylib"

echo "=== Verifying exported symbol whitelists ==="
nm -gU "${OUT_DIR}/libamethyst_vulkan_shim.dylib"
nm -gU "${OUT_DIR}/libamethyst_metal4_rt.dylib"

if nm -u "${OUT_DIR}/libamethyst_vulkan_shim.dylib" | grep -q "MTL4"; then
    echo "ERROR: libamethyst_vulkan_shim.dylib leaked MTL4 symbol!" >&2
    exit 1
fi

# 5. Emit reproducible provenance manifest
SHIM_SHA256="$(shasum -a 256 "${OUT_DIR}/libamethyst_vulkan_shim.dylib" | awk '{print $1}')"
RT_SHA256="$(shasum -a 256 "${OUT_DIR}/libamethyst_metal4_rt.dylib" | awk '{print $1}')"
LIB_SHA256="$(shasum -a 256 "${OUT_DIR}/m0_marker.metallib" | awk '{print $1}')"
PACK_SHA256="$(shasum -a 256 "${OUT_DIR}/${PACK_NAME}" | awk '{print $1}')"

cat > "${OUT_DIR}/sidecar_manifest.json" <<EOF
{
  "abi_version": ${AME_SIDECAR_ABI_VERSION},
  "sidecar_commit": "${SIDECAR_COMMIT}",
  "air_base_commit": "${AIR_BASE_COMMIT}",
  "moltenvk_version": "${MOLTENVK_VERSION}",
  "artifacts": {
    "libamethyst_vulkan_shim.dylib": "${SHIM_SHA256}",
    "libamethyst_metal4_rt.dylib": "${RT_SHA256}",
    "m0_marker.metallib": "${LIB_SHA256}",
    "${PACK_NAME}": "${PACK_SHA256}"
  }
}
EOF

echo "=== sidecar_manifest.json ==="
cat "${OUT_DIR}/sidecar_manifest.json"
